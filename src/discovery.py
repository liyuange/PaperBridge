"""Pair one physically attached tablet. Rediscover only its own .local name."""
import base64
import hashlib
import io
import ipaddress
from pathlib import Path
import re
import subprocess
import tempfile

import bridge_core as b
import handoff

NETWORKS = tuple(map(ipaddress.IPv4Network, ('192.168.0.0/16', '10.0.0.0/8', '172.16.0.0/12')))


def wifi(value):
    if not isinstance(value, str):
        raise b.Stop('WIFI_IP_INVALID')
    try:
        addr = ipaddress.IPv4Address(value)
    except ValueError:
        raise b.Stop('WIFI_IP_INVALID') from None
    if str(addr) != value or value.startswith('10.11.99.') or not any(addr in n for n in NETWORKS):
        raise b.Stop('WIFI_IP_INVALID')
    return value


def local_name(value):
    if not isinstance(value, str) or not re.fullmatch(r'[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?', value):
        raise b.Stop('NOT_FOUND')
    return value.lower()


def run(args, timeout=5, env=None):
    try:
        return subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, env=env, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise b.Stop('SSH_TIMEOUT') from None


def resolve(name):
    # One mDNS lookup. No address-range probes or password attempts at other hosts.
    result = run(['/usr/bin/dscacheutil', '-q', 'host', '-a', 'name', local_name(name) + '.local'])
    addresses = set()
    for addr in re.findall(rb'^\s*ip_address:\s*([0-9.]+)\s*$', result.stdout, re.M):
        try:
            addresses.add(wifi(addr.decode('ascii')))
        except b.Stop:
            continue
    if result.returncode or len(addresses) != 1:
        raise b.Stop('NOT_FOUND')
    return addresses.pop()


def plugged():
    usb = run(['/usr/sbin/ioreg', '-p', 'IOUSB', '-w0', '-l'])
    if usb.returncode:
        raise b.Stop('USB_CHECK')
    return b'"usb vendor name" = "remarkable"' in usb.stdout.lower()


def direct_link():
    if not plugged():
        raise b.Stop('USB_MISSING')
    route = run(['/sbin/route', '-n', 'get', b.USB])
    match = re.search(rb'^\s*interface:\s*(en[0-9]+)\s*$', route.stdout, re.M)
    if route.returncode or not match or b'GATEWAY' in route.stdout:
        raise b.Stop('USB_LINK')
    interface = match[1].decode('ascii')
    cfg = run(['/sbin/ifconfig', interface])
    if cfg.returncode or not re.search(rb'\binet 10\.11\.99\.[2-6] ', cfg.stdout):
        raise b.Stop('USB_LINK')
    return interface


def read_key(line):
    cols = line.split()
    if len(cols) < 3 or cols[0] != b.USB.encode() or cols[1] not in (
        b'ssh-ed25519', b'ecdsa-sha2-nistp256', b'ecdsa-sha2-nistp384', b'ecdsa-sha2-nistp521', b'ssh-rsa'
    ):
        raise b.Stop('HOST_KEY')
    try:
        raw = base64.b64decode(cols[2], validate=True)
    except ValueError:
        raise b.Stop('HOST_KEY') from None
    if not raw.startswith(len(cols[1]).to_bytes(4, 'big') + cols[1]) or len(raw) < 40:
        raise b.Stop('HOST_KEY')
    return 'SHA256:' + base64.b64encode(hashlib.sha256(raw).digest()).rstrip(b'=').decode('ascii')


def check_existing(line):
    pin = b.pin_file()
    if pin.is_symlink() or (pin.exists() and pin.read_bytes().strip() != line):
        raise b.Stop('HOST_KEY')
    # Respect prior Terminal pairing, including hashed known_hosts records.
    existing = Path.home() / '.ssh' / 'known_hosts'
    if not existing.exists():
        return
    result = run(['/usr/bin/ssh-keygen', '-F', b.USB, '-f', str(existing)])
    entries = [r.split() for r in result.stdout.splitlines() if r and not r.startswith(b'#')]
    if (result.returncode not in (0, 1) or result.stderr or
            any(row and row[0].startswith(b'@') for row in entries) or
            (entries and not any(row[1:3] == line.split()[1:3] for row in entries))):
        raise b.Stop('HOST_KEY')


def usb_args(interface, path):
    return ['/usr/bin/ssh', '-F', '/dev/null', '-T', '-4', '-B', interface,
            '-o', 'ConnectTimeout=5', '-o', 'ConnectionAttempts=1', '-o', 'ClearAllForwardings=yes',
            '-o', 'ForwardAgent=no', '-o', 'UpdateHostKeys=no', '-o', 'IdentityAgent=none',
            '-o', 'GlobalKnownHostsFile=/dev/null', '-o', 'HashKnownHosts=no',
            '-o', 'UserKnownHostsFile=' + str(path)]


def observe(interface, path):
    # The unauthenticated USB handshake writes only a throwaway public key.
    # Never give this process an askpass helper, agent, password or private key.
    args = usb_args(interface, path) + [
        '-o', 'StrictHostKeyChecking=accept-new', '-o', 'BatchMode=yes',
        '-o', 'PreferredAuthentications=none', '-o', 'PubkeyAuthentication=no',
        'root@' + b.USB, 'true']
    result = run(args, 9, {'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'})
    if not path.is_file():
        raise b.Stop('LAN_ACCESS' if b'Operation not permitted' in result.stderr else 'USB_LINK')
    line = path.read_bytes().strip()
    if len(line.splitlines()) != 1 or len(line.split()) != 3:
        raise b.Stop('HOST_KEY')
    fingerprint = read_key(line)
    check_existing(line)
    return line, fingerprint


CHECK_TABLET = r"""
set -eu
case "$(cat /sys/devices/soc0/machine)" in
    "reMarkable 2"|"reMarkable 2.0") ;;
    *) exit 71 ;;
esac
set -- $SSH_CONNECTION
case "$3" in 10.11.99.1|::ffff:10.11.99.1|::FFFF:10.11.99.1) ;; *) exit 71 ;; esac
address=$(ip -4 addr show wlan0 | awk '/inet / {split($2, a, "/"); print a[1]; exit}')
[ -n "$address" ] || exit 72
printf 'PB_WIFI=%s\nPB_NAME=%s\n' "$address" "$(hostname)"
"""
ENABLE = """
rm-ssh-over-wlan on >/dev/null 2>&1 || exit 73
"""


def setup(req, reply):
    interface = direct_link()
    with tempfile.TemporaryDirectory(dir='/tmp', prefix='pb-usb-') as tmp:
        path = Path(tmp) / 'candidate'
        line, fingerprint = observe(interface, path)
        reply['fingerprint'] = fingerprint
        if req['mode'] == 'usb_probe':
            return
        if req.get('fingerprint') != fingerprint or req.get('trust') is not True:
            raise b.Stop('HOST_KEY')
        if not req.get('password'):
            raise b.Stop('NO_PASSWORD')
        command = CHECK_TABLET + (ENABLE if req.get('enable') is True else '')
        args = usb_args(interface, path) + [
            '-o', 'StrictHostKeyChecking=yes', '-o', 'PreferredAuthentications=password',
            '-o', 'NumberOfPasswordPrompts=1', 'root@' + b.USB, command]
        with handoff.auth_env(req['password']) as env:
            result = run(args, 20, env)
        if result.returncode:
            errors = []
            b.ssh_messages(io.BytesIO(result.stderr), errors)
            if errors:
                raise b.Stop(errors[0])
            raise b.Stop({71: 'WRONG_MODEL', 72: 'NO_WIFI', 73: 'WLAN_ENABLE'}.get(result.returncode, 'USB_LINK'))
        address = re.search(rb'^PB_WIFI=([0-9.]+)$', result.stdout, re.M)
        if not address:
            raise b.Stop('NO_WIFI')
        reply['address'] = wifi(address[1].decode('ascii'))
        host = re.search(rb'^PB_NAME=([a-zA-Z0-9-]{1,63})$', result.stdout, re.M)
        if host:
            reply['deviceName'] = local_name(host[1].decode('ascii'))
        check_existing(line)
        if not b.pin_file().exists():
            # An exclusive create protects a concurrent first pairing.
            with b.pin_file().open('xb') as output:
                output.write(line + b'\n')
