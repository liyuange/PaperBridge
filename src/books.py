"""PaperBridge's KOReader transport. No USB web service or xochitl writes."""
import progress
import hashlib
import io
import ipaddress
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
import unicodedata

import bridge_core as b
import handoff


EXTENSIONS = frozenset('epub txt mobi pdf djvu fb2 html htm doc rtf chm cbz cbt md azw docx cbr jpg jpeg png'.split())
SUFFIXES = frozenset('.' + ext for ext in EXTENSIONS)
_FOLDERS = ('My files', 'Annotated')
_NETWORKS = tuple(map(ipaddress.IPv4Network, ('192.168.0.0/16', '10.0.0.0/8', '172.16.0.0/12')))
_HEADER = b'PAPERBRIDGE_KO_READY\n'
_SSH_FAILURES = ('HOST_KEY', 'LAN_ACCESS', 'AUTH', 'OFFLINE')
_PRELUDE = r"""
set -eu
export LC_ALL=C
umask 077
pb_fail(){ printf 'PBKO_ERROR:%s\n' "$1" >&2; exit 73; }
set -- ${SSH_CONNECTION:-}
case "${3:-}" in
    ''|'WIFI_IP'|'::ffff:WIFI_IP'|'::FFFF:WIFI_IP') ;;
    *) pb_fail SSH_ADDRESS_MISMATCH ;;
esac
set --
ip -4 addr show wlan0 | grep -Fq 'inet WIFI_IP/' || pb_fail WLAN_IP_MISMATCH
[ ! -L /home/root/books ] && cd -P /home/root/books &&
    [ "$(pwd -P)" = /home/root/books ] || pb_fail KO_DIR
printf 'PAPERBRIDGE_KO_READY\n'
"""

# The name arrives as encoded bytes, never as shell syntax. All paths are
# relative to the verified working directory, including the unpublished file.
_PUBLISH = r"""
if [ -n "$4" ]; then
    if [ ! -e "$4" ] && [ ! -L "$4" ]; then mkdir -m 700 "$4" || pb_fail KO_DIR; fi
    [ ! -L "$4" ] && cd -P "$4" &&
        [ "$(pwd -P)" = "/home/root/books/$4" ] || pb_fail KO_DIR
fi
printf -v title '%b' "$1"
dest="./$title"
expected="$2"
size="$3"
existing(){
    [ ! -L "$dest" ] && [ -f "$dest" ] || { printf 'conflict'; exit 0; }
    hash=$(sha256sum <"$dest") || pb_fail KO_IO
    if [ "${hash%% *}" = "$expected" ]; then printf 'same'; else printf 'conflict'; fi
    exit 0
}
if [ -L "$dest" ] || [ -e "$dest" ]; then existing; fi
free=$(df -k . | awk 'END {print $4}')
case "$free" in ''|*[!0-9]*) pb_fail KO_IO ;; esac
[ "$free" -ge "$(( (size + 1023) / 1024 + 32768 ))" ] || pb_fail KO_SPACE
stage=$(mktemp -d ./.paperbridge-XXXXXX) || pb_fail KO_IO
tmp="$stage/$title"
trap 'rm -f "$tmp"; rmdir "$stage"' EXIT
trap 'exit 1' HUP INT TERM
cat >"$tmp" || pb_fail KO_IO
hash=$(sha256sum <"$tmp") || pb_fail KO_IO
[ "${hash%% *}" = "$expected" ] || pb_fail KO_IO
# Use the fixed target directory, not a possibly raced user pathname. The
# source already has the intended basename. Plain ln cannot replace a file.
if ln "$tmp" . 2>/dev/null; then
    printf 'sent'
elif [ -L "$dest" ] || [ -e "$dest" ]; then
    existing
else
    pb_fail KO_IO
fi
"""

_LIST = r"""
for sub in '' 'My files' 'Annotated'; do
    if [ -n "$sub" ]; then
        [ ! -L "$sub" ] && [ -d "$sub" ] || continue
    fi
    (
        if [ -n "$sub" ]; then
            cd -P "$sub" && [ "$(pwd -P)" = "/home/root/books/$sub" ] || pb_fail KO_DIR
            sub="$sub/"
        fi
        for f in ./*; do
            [ ! -L "$f" ] && [ -f "$f" ] || continue
            bytes=$(stat -c %s "$f") || continue
            printf '%s\0%s\0' "$sub${f#./}" "$bytes"
        done
    )
done
"""


def valid_name(name):
    if not isinstance(name, str):
        return False
    name = unicodedata.normalize('NFC', name)
    return (name.isprintable() and not name.startswith('.') and '/' not in name and
            '\\' not in name and len(name.encode('utf-8')) <= 240 and
            Path(name).suffix.lower() in SUFFIXES and bool(Path(name).stem.strip()))


def _command(addr, script):
    try:
        ip = ipaddress.IPv4Address(str(addr))
    except ValueError:
        raise b.Stop('WIFI_IP_INVALID') from None
    if not any(ip in net for net in _NETWORKS) or str(ip).startswith('10.11.99.'):
        raise b.Stop('WIFI_IP_INVALID')
    prelude = _PRELUDE.replace('WIFI_IP', str(ip))
    args = ['/usr/bin/ssh', '-F', '/dev/null', '-T']
    for option in ('StrictHostKeyChecking=yes', 'HostKeyAlias=' + b.USB,
                   'UpdateHostKeys=no', 'ClearAllForwardings=yes', 'ForwardAgent=no',
                   'ConnectTimeout=8', 'ConnectionAttempts=1', 'ServerAliveInterval=15',
                   'ServerAliveCountMax=2', 'PreferredAuthentications=password',
                   'NumberOfPasswordPrompts=1', 'BatchMode=no'):
        args.extend(['-o', option])
    return args + b.host_options() + ['root@' + str(ip), 'bash -c ' + shlex.quote(prelude + '\n' + script)]


def _remote(addr, password, script, input=None, timeout=180):
    """Execute an internal script via one pinned SSH login. No UI strings here."""
    args = _command(addr, script)
    if not password:
        raise b.Stop('NO_PASSWORD')
    if isinstance(input, bytes):
        source = {'input': input}
    else:
        source = {'stdin': input if input is not None else subprocess.DEVNULL}
    try:
        with handoff.auth_env(password) as env:
            result = subprocess.run(args, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    timeout=timeout, **source)
    except subprocess.TimeoutExpired:
        raise b.Stop('SSH_TIMEOUT') from None
    except (ValueError, RuntimeError):
        raise b.Stop('NO_PASSWORD') from None
    except OSError:
        raise b.Stop('LOCAL_IO') from None
    if result.returncode == 255:
        errors = []
        b.ssh_messages(io.BytesIO(result.stderr), errors)
        for tag in _SSH_FAILURES:
            if tag in errors:
                raise b.Stop(tag)
        raise b.Stop('SSH_REFUSED' if 'REFUSED' in errors else 'SSH_DISCONNECTED')
    if result.returncode == 73:
        m = re.search(rb'^PBKO_ERROR:(SSH_ADDRESS_MISMATCH|WLAN_IP_MISMATCH|'
                      rb'(?:KO|SHELF)_[A-Z0-9_]{1,40})$', result.stderr, re.M)
        if m:
            raise b.Stop(m[1].decode('ascii'))
    _, header, data = result.stdout.partition(_HEADER)
    if result.returncode or not header:
        raise b.Stop('KO_IO')
    return data


def send(addr, password, path: Path, subdir=''):
    """Publish a verified regular file, returning sent, same, or conflict."""
    path = Path(path)
    if subdir != '' and subdir not in _FOLDERS:
        raise b.Stop('KO_DIR')
    if not valid_name(path.name):
        raise b.Stop('KO_NAME')
    name = unicodedata.normalize('NFC', path.name)
    # Even quotes, backticks, leading dashes and spaces are just data.
    encoded = ''.join('\\x%02x' % ch for ch in name.encode('utf-8'))
    try:
        if path.parent.is_symlink():
            raise b.Stop('KO_FILE')
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, 'rb') as src:
            meta = os.fstat(fd)
            if not stat.S_ISREG(meta.st_mode) or not meta.st_size:
                raise b.Stop('KO_FILE')
            digest = hashlib.sha256()
            for block in iter(lambda: src.read(1024 * 1024), b''):
                digest.update(block)
            if src.tell() != meta.st_size or b.signature(meta) != b.signature(os.fstat(fd)):
                raise b.Stop('KO_FILE')
            src.seek(0)
            params = shlex.join([encoded, digest.hexdigest(), str(meta.st_size), subdir])
            # OpenSSH reads the same fd we just hashed. The tablet checks the
            # hash again before publication, even if the source changed in flight.
            with progress.ssh_input(src, meta.st_size):
                answer = _remote(addr, password, 'set -- ' + params + '\n' + _PUBLISH,
                             input=src, timeout=120 + meta.st_size // (128 * 1024))
    except OSError:
        raise b.Stop('KO_FILE') from None
    if answer not in (b'sent', b'same', b'conflict'):
        raise b.Stop('KO_IO')
    return answer.decode('ascii')


def listing(addr, password):
    """List supported regular files in books and two allowlisted subfolders."""
    raw = _remote(addr, password, _LIST)
    if not raw:
        return []
    fields = raw.split(b'\0')
    if len(fields) % 2 != 1 or fields[-1]:
        raise b.Stop('KO_IO')
    rows = []
    for i in range(0, len(fields) - 1, 2):
        try:
            name = fields[i].decode('utf-8')
        except UnicodeError:
            continue
        folder, _, basename = name.rpartition('/')
        if (name.startswith('/') or (folder and folder not in _FOLDERS) or
                not valid_name(basename)):
            continue
        size = fields[i + 1]
        if not (0 < len(size) <= 20 and size.isdigit()):
            raise b.Stop('KO_IO')
        rows.append({'title': name, 'size': int(size)})
    return sorted(rows, key=lambda row: row['title'].casefold())
