"""Noninteractive response for a single verified reMarkable SSH password prompt."""
import os
import re
import select
import stat
import sys


def main():
    if len(sys.argv) != 2 or os.environ.get('SSH_ASKPASS_PROMPT'):
        return 1
    if not re.fullmatch(r"root@(?:[0-9]{1,3}\.){3}[0-9]{1,3}'s password:", sys.argv[1].strip()):
        return 1
    directory = os.environ.pop('PAPERBRIDGE_IPC', '')
    token = os.environ.pop('PAPERBRIDGE_TICKET', '')
    if not re.fullmatch(r'/tmp/pb-[a-z0-9_]+', directory) or not re.fullmatch('[0-9a-f]{64}', token):
        return 1
    d = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        meta = os.fstat(d)
        if meta.st_uid != os.getuid() or meta.st_mode & 0o077:
            return 1
        flags = os.O_NONBLOCK | os.O_NOFOLLOW
        rd = os.open('reply', os.O_RDONLY | flags, dir_fd=d)
        try:
            wr = os.open('request', os.O_WRONLY | flags, dir_fd=d)
            try:
                for fd in (rd, wr):
                    meta = os.fstat(fd)
                    if (not stat.S_ISFIFO(meta.st_mode) or meta.st_uid != os.getuid()
                            or meta.st_mode & 0o077):
                        return 1
                os.write(wr, token.encode('ascii'))
            finally:
                os.close(wr)
            if not select.select([rd], [], [], 4.0)[0]:
                return 1
            payload = os.read(rd, 512)
            if len(payload) < 2 or not payload.endswith(b'\n'):
                return 1
            return 0 if os.write(1, payload) == len(payload) else 1
        finally:
            os.close(rd)
    finally:
        os.close(d)


def respond():
    try:
        return main()
    except (OSError, ValueError):
        return 1
