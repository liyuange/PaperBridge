"""Single-use SSH_ASKPASS bridge. The password travels in a kernel pipe only."""
from contextlib import contextmanager
import hmac
import os
from pathlib import Path
import secrets
import select
import stat
import sys
import tempfile
import threading
import time


def _serve(directory, request, token, password, stopped):
    expiry = time.monotonic() + 60
    try:
        while not stopped.is_set() and time.monotonic() < expiry:
            if not select.select([request], [], [], 0.10)[0]:
                continue
            if not hmac.compare_digest(os.read(request, 128), token):
                return
            # The helper opened the reply endpoint before submitting its ticket.
            reply = os.open(directory/'reply', os.O_WRONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
            try:
                meta = os.fstat(reply)
                if not stat.S_ISFIFO(meta.st_mode) or meta.st_uid != os.getuid():
                    return
                # Remove the names before any secret bytes enter the pipe.
                (directory/'request').unlink()
                (directory/'reply').unlink()
                os.write(reply, password)
            finally:
                os.close(reply)
            return
    except (OSError, ValueError):
        # Fail closed; do not print exceptions containing authentication data.
        return


@contextmanager
def auth_env(password):
    """Supply env=... to ssh while this context is active. One password prompt."""
    if not isinstance(password, str) or not password or any(c in password for c in '\x00\r\n'):
        raise ValueError('Invalid password format')
    payload = bytearray(password, 'utf-8')
    if len(payload) > 510:
        raise ValueError('Password too long')
    payload.append(10)
    helper = Path(sys.executable) if getattr(sys, 'frozen', False) else Path(__file__).resolve().with_name('askpass')
    if not helper.is_file() or not os.access(helper, os.X_OK):
        raise RuntimeError('Missing SSH_ASKPASS helper')
    with tempfile.TemporaryDirectory(prefix='pb-', dir='/tmp') as name:
        directory = Path(name)
        for part in ('request', 'reply'):
            os.mkfifo(directory/part, 0o600)
        # This ticket authorizes a single local request. It is random, unrelated
        # to the password, and invalid as soon as the helper consumes it.
        ticket = secrets.token_hex(32)
        env = dict(os.environ, SSH_ASKPASS=str(helper), SSH_ASKPASS_REQUIRE='force',
                   DISPLAY=':0', PAPERBRIDGE_IPC=name, PAPERBRIDGE_TICKET=ticket,
                   LC_ALL='C')
        env.pop('SSH_ASKPASS_PROMPT', None)
        request = os.open(directory/'request', os.O_RDWR | os.O_NONBLOCK | os.O_NOFOLLOW)
        stopped = threading.Event()
        worker = threading.Thread(target=_serve, daemon=True,
                                  args=(directory, request, ticket.encode('ascii'), payload, stopped))
        try:
            worker.start()
            yield env
        finally:
            stopped.set()
            if worker.ident is not None:
                worker.join()
            os.close(request)
            payload[:] = b'\x00' * len(payload)
            env.pop('PAPERBRIDGE_TICKET', None)
            env.pop('PAPERBRIDGE_IPC', None)
