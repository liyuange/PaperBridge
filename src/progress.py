"""Optional, rate-limited JSON lines on the app's private engine pipe."""
import contextlib
import json
import os
import threading
import time

enabled = False
_item = ('', 1, 1)
_last = None
_next = 0


def begin(name, index, count, stage='prepare'):
    global _item, _last
    _item = (name, index, count)
    _last = None
    report(stage)


def report(stage, done=0, total=0):
    global _last, _next
    if not enabled:
        return
    now = time.monotonic()
    if _last == stage and now < _next and (not total or done < total):
        return
    name, index, count = _item
    print(json.dumps(dict(stage=stage, name=name, index=index, count=count,
                          done=done, total=total or 0)), flush=True)
    _last, _next = stage, now + 0.12


def multipart(body):
    # HTTPConnection iterates once per sendall. Count bytes after each write.
    view = memoryview(body)
    for pos in range(0, len(body), 128 * 1024):
        chunk = view[pos:pos + 128 * 1024]
        yield chunk
        report('upload', pos + len(chunk), len(body))


@contextlib.contextmanager
def ssh_input(src, size):
    """Sample how much stdin OpenSSH read, without copying or moving its fd."""
    if not enabled:
        yield
        return
    stop = threading.Event()
    fd = src.fileno()

    def sample():
        while not stop.wait(0.15):
            offset = os.lseek(fd, 0, os.SEEK_CUR)
            report('verify' if offset >= size else 'upload', offset, size)
            if offset >= size:
                break

    report('upload', 0, size)
    worker = threading.Thread(target=sample, daemon=True)
    worker.start()
    try:
        yield
    finally:
        stop.set()
        worker.join()
