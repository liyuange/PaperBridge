"""Verified reMarkable 2 SSH tunnel and write-once PDF transport for PaperBridge."""
import progress
import fcntl
import hashlib
import sqlite3
import stat
import threading
import unicodedata
import contextlib
import http.client
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import select
import socket
import subprocess as sp
import sys
import tempfile
import time

USB = '10.11.99.1'

INBOX = Path.home() / 'reMarkable' / 'Inbox'
STATE = Path.home() / 'Library' / 'Application Support' / 'rM2-PDF-Sync'
LIMIT = 100_000_000

class Stop(Exception):
    pass

def pin_file():
    return STATE / 'tablet_known_hosts'

def host_options():
    """Use the isolated USB pin when available, otherwise keep legacy pairing."""
    pin = pin_file()
    if pin.is_symlink():
        raise Stop('HOST_KEY')
    if not pin.exists():
        return []
    return ['-o', 'UserKnownHostsFile="~/Library/Application Support/rM2-PDF-Sync/tablet_known_hosts"',
            '-o', 'GlobalKnownHostsFile=/dev/null']

def event(code, message=''):
    pass

def ssh_messages(stream,errors):
    # OpenSSH may try TCP_NODELAY on its private Unix-domain socket.
    # Never echo arbitrary SSH diagnostics.
    for line in stream:
        if line.strip() != b'setsockopt TCP_NODELAY: Operation not supported on socket':
            # Discard arbitrary SSH diagnostics. Only report categorized errors.
            msg=line.lower()
            if b'host key verification failed' in msg or b'host identification has changed' in msg or b'no matching host key' in msg:
                errors.append('HOST_KEY')
            elif b'operation not permitted' in msg or b'connect to host' in msg and b'permission denied' in msg:
                errors.append('LAN_ACCESS')
            elif b'permission denied' in msg or b'authentication failed' in msg:
                errors.append('AUTH')
            elif b'connection refused' in msg:
                errors.append('REFUSED')
            elif b'no route to host' in msg or b'timed out' in msg or b'network is unreachable' in msg:
                errors.append('OFFLINE')

class NativeHTTP(http.client.HTTPConnection):
    def __init__(self, unix_path, timeout):
        super().__init__(USB, timeout=timeout)
        self.unix_path = unix_path
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.unix_path)

# Only ask the tablet whether the address belongs to it. Never send a PDF to
# a routed LAN destination if the tablet no longer owns the USB address.
CHECK = r"""
echo RM2_LOGIN_OK
set -- $SSH_CONNECTION
case "$3" in
    ''|'WIFI_IP'|'::ffff:WIFI_IP'|'::FFFF:WIFI_IP') ;;
    *) echo WRONG_PEER; exit 1 ;;
esac
if ! ip -4 addr show wlan0 | grep -Fq 'inet WIFI_IP/'; then
    echo WLAN_IP_MISMATCH
    exit 1
fi
printf 'PB_NAME=%s\n' "$(hostname)"
while read -r action; do
    if [ "$action" = "HTTP_STATUS" ]; then
        if ! ip -4 addr show | grep -q "inet 10[.]11[.]99[.]1/"; then
            echo RM2_MISSING
        elif command -v curl >/dev/null 2>&1; then
            result=$(curl -q --noproxy '*' --connect-timeout 2 --max-time 5 -s -o /dev/null -w '%{http_code}' http://10.11.99.1/)
            case "$?" in
                0) echo "HTTP_$result" ;;
                7) echo LOCAL_CONNECT_FAILED ;;
                *) echo LOCAL_UNCERTAIN ;;
            esac
        else
            echo LOCAL_UNCERTAIN
        fi
        continue
    fi
    [ "$action" = "CHECK" ] || break
    if ip -4 addr show | grep -q "inet 10[.]11[.]99[.]1/"; then
        echo RM2_LOCAL
    else
        echo RM2_MISSING
    fi
done
"""
class Connection:
    def __init__(self, addr, env=None):
        self.addr = addr
        self.env = env
        self.errors = []
        self.logged_in = False

    @contextlib.contextmanager
    def open(self):
        with tempfile.TemporaryDirectory(prefix='rm2-', dir='/tmp') as d:
            self.sock = d + '/http'
            args = ['/usr/bin/ssh','-F','/dev/null','-T','-o','ConnectTimeout=8',
                    '-o','ConnectionAttempts=1','-o','StrictHostKeyChecking=yes',
                    '-o','HostKeyAlias='+USB,'-o','UpdateHostKeys=no',
                    '-o','ForwardAgent=no','-o','ExitOnForwardFailure=yes',
                    '-o','NumberOfPasswordPrompts=1','-o','PreferredAuthentications=password','-o','BatchMode=no','-o','ServerAliveInterval=15',
                    '-o','ServerAliveCountMax=2','-L',self.sock+':'+USB+':80',
                    'root@'+self.addr,CHECK.replace('WIFI_IP',self.addr)]
            args[-2:-2] = host_options()
            p = self.proc = sp.Popen(args, env=self.env, stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.PIPE, bufsize=0)
            reader=threading.Thread(target=ssh_messages,args=(p.stderr,self.errors),daemon=True)
            reader.start()
            try:
                yield self
            finally:
                with contextlib.suppress(OSError):
                    p.stdin.close()
                try:
                    p.wait(timeout=3)
                except sp.TimeoutExpired:
                    p.terminate()
                    try:
                        p.wait(timeout=2)
                    except sp.TimeoutExpired:
                        p.kill()
                        p.wait()
                p.stdout.close()
                reader.join(timeout=2)
                p.stderr.close()

    def check(self, timeout=12):
        try:
            self.proc.stdin.write(b'CHECK\n')
            deadline = time.monotonic()+timeout
            for _ in range(32):
                if not select.select([self.proc.stdout],[],[],max(0,deadline-time.monotonic()))[0]:
                    raise Stop('SSH_TIMEOUT')
                line = self.proc.stdout.readline(512)
                if not line:
                    raise Stop('SSH_DISCONNECTED' if self.logged_in else 'SSH_NO_LOGIN_REPLY')
                answer = line.strip()
                if self.logged_in and re.fullmatch(rb'PB_NAME=[a-zA-Z0-9-]{1,63}', answer):
                    self.device_name = answer[8:].decode('ascii')
                    continue
                if answer == b'RM2_LOGIN_OK':
                    self.logged_in = True
                    event('SSH_LOGIN_OK','')
                    continue
                if answer == b'WRONG_PEER':
                    raise Stop('SSH_ADDRESS_MISMATCH')
                if answer == b'WLAN_IP_MISMATCH':
                    raise Stop('WLAN_IP_MISMATCH')
                if self.logged_in and answer in (b'RM2_LOCAL',b'RM2_MISSING'):
                    break
            else:
                raise Stop('SSH_UNEXPECTED_REPLY')
        except OSError:
            raise Stop('SSH_DISCONNECTED')
        if answer == b'RM2_MISSING':
            raise Stop('IMPORT_ADDRESS_ABSENT')

    def diagnose(self):
        # Only a read-only GET from the authenticated tablet to its own UI.
        # This never sends document names or contents back to the terminal.
        try:
            self.proc.stdin.write(b'HTTP_STATUS\n')
            if not select.select([self.proc.stdout],[],[],8)[0]:
                return 'DIAGNOSTIC_TIMEOUT'
            status = self.proc.stdout.readline(80).strip()
        except OSError:
            return 'SSH_DISCONNECTED'
        if status == b'RM2_MISSING':
            return 'IMPORT_ADDRESS_ABSENT'
        if status == b'LOCAL_CONNECT_FAILED':
            return 'LOCAL_WEB_NOT_REACHABLE'
        if re.fullmatch(rb'HTTP_[1-5][0-9]{2}', status):
            return 'TABLET_' + status.decode('ascii')
        if not status:
            return 'SSH_DISCONNECTED'
        return 'LOCAL_WEB_UNKNOWN'

    def call(self, method, path, data=None, content_type=None):
        self.check()
        hdr = {'Connection':'close','Accept':'*/*','Origin':'http://'+USB,
               'Referer':'http://'+USB+'/'}
        if content_type:
            hdr['Content-Type'] = content_type
        client = NativeHTTP(self.sock, 180 if data else 15)
        try:
            body=data
            if data and progress.enabled:
                hdr['Content-Length']=str(len(data))
                body=progress.multipart(data)
            client.request(method,path,body=body,headers=hdr)
            response = client.getresponse()
            if data is not None:
                return response.status, b''
            payload = response.read(16*1024*1024+1)
            if len(payload)>16*1024*1024:
                raise Stop('LIST_TOO_LARGE')
            return response.status,payload
        except (OSError,http.client.HTTPException):
            raise Stop('IMPORT_HTTP_UNAVAILABLE')
        finally:
            client.close()

    def docs(self, folder=""):
        if folder and not re.fullmatch(r"[0-9a-fA-F-]{32,36}",folder):
            raise Stop("BAD_FOLDER")
        code,raw = self.call("GET","/documents/"+folder)
        if code!=200:
            raise Stop('LIST_HTTP_'+str(code))
        try:
            listing=json.loads(raw)
        except (ValueError,UnicodeError):
            raise Stop('LIST_FORMAT_UNKNOWN')
        if not isinstance(listing,list):
            raise Stop('LIST_FORMAT_UNKNOWN')
        entries={}
        self.display_names={}
        self.deleted_ids=set()
        for item in listing:
            if not isinstance(item,dict):
                raise Stop('LIST_FORMAT_UNKNOWN')
            fields={key.lower():v for key,v in item.items()}
            name=fields.get('visiblename') or fields.get('vissiblename')
            ident=fields.get('id')
            if not isinstance(name,str) or not isinstance(ident,str) or not ident:
                raise Stop('LIST_FORMAT_UNKNOWN')
            if fields.get("deleted") or str(fields.get("parent","")).casefold()=="trash":
                self.deleted_ids.add(ident)
            self.display_names[ident]=safe_name(name)
            entries[ident]=(normal(name),str(fields.get('type','')).lower(),
                            str(fields.get('filetype','')).lower())
        return entries

def normal(title):
    return unicodedata.normalize('NFC', title.strip().casefold())

def title_key(title):
    name=normal(title)
    return name[:-4].rstrip() if name.endswith('.pdf') else name

def safe_name(s):
    return ''.join(x if x.isprintable() else '?' for x in s)

def ledger(path):
    db=sqlite3.connect(str(path),timeout=3)
    with db:
        db.execute("""CREATE TABLE IF NOT EXISTS deliveries(
            digest TEXT PRIMARY KEY, title TEXT NOT NULL,
            outcome TEXT NOT NULL CHECK(outcome IN ('pending','done')),
            remote_id TEXT, changed TEXT DEFAULT CURRENT_TIMESTAMP)""")
    return db

def candidates(folder):
    if folder.is_symlink() or not folder.is_dir():
        raise Stop('INBOX_NOT_DIRECTORY')
    with os.scandir(folder) as scan:
        files=[Path(f.path) for f in scan if not f.name.startswith('.')
               and f.name.casefold().endswith('.pdf') and f.is_file(follow_symlinks=False)]
    return sorted(files,key=lambda p: normal(p.name))

def signature(s):
    return (s.st_dev,s.st_ino,s.st_size,s.st_mtime_ns,s.st_ctime_ns)

def read_pdf(path):
    if path.name.startswith('.') or path.suffix.lower()!='.pdf' or path.is_symlink():
        return None
    file_name=unicodedata.normalize('NFC',path.stem.strip())+'.pdf'
    if (not path.stem.strip() or len(file_name.encode('utf-8','replace'))>240
        or not file_name.isprintable() or '/' in file_name or '\\' in file_name):
        event('SKIP_NAME','')
        return None
    fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    with os.fdopen(fd,'rb') as file:
        meta=os.fstat(fd)
        if not stat.S_ISREG(meta.st_mode) or meta.st_size==0 or meta.st_size>LIMIT:
            event('SKIP_SIZE',safe_name(path.name))
            return None
        data=file.read(LIMIT+1)
        if signature(meta)!=signature(os.fstat(fd)) or len(data)!=meta.st_size:
            return None
    if b'%PDF-' not in data[:1024] or b'%%EOF' not in data[-4096:]:
        event('SKIP_INCOMPLETE',safe_name(path.name))
        return None
    return file_name, data

def sync_one(conn,db,path,retry=False):
    payload=read_pdf(path)
    if not payload:
        return 'skip'
    name,pdf=payload
    digest=hashlib.sha256(pdf).hexdigest()
    title=title_key(name)
    old=db.execute('SELECT outcome FROM deliveries WHERE digest=?',(digest,)).fetchone()
    if old and old[0]=='done':
        event('ALREADY_SENT',name)
        return 'known'
    if old and not retry:
        event('REVIEW',name)
        return 'pending'
    if db.execute('SELECT 1 FROM deliveries WHERE title=? AND digest!=?',(title,digest)).fetchone():
        event('SKIP_VERSION',name)
        return 'skip'
    boundary='rm2'+secrets.token_hex(16)
    quoted=name.replace('"',r'\"')
    prefix=('--'+boundary+'\r\nContent-Disposition: form-data; name="file"; filename="'
            +quoted+'"\r\nContent-Type: application/pdf\r\n\r\n').encode('utf-8')
    body=prefix+pdf+('\r\n--'+boundary+'--\r\n').encode('ascii')
    del payload,pdf
    # Listing the root selects it for the subsequent native upload.
    before=conn.docs()
    if any(title_key(row[0])==title for row in before.values()):
        event('SKIP_TITLE',name)
        return 'skip'
    # Commit before sending. A lost response or interrupt must not cause a
    # second POST after restart, even if the tablet moved the document.
    with db:
        db.execute('INSERT OR REPLACE INTO deliveries(digest,title,outcome) VALUES(?,?,?)',
                   (digest,title,'pending'))
    event('SENDING',name)
    try:
        code,_=conn.call('POST','/upload',body,'multipart/form-data; boundary='+boundary)
        if code not in (200,201):
            event('UPLOAD_HTTP_'+str(code),name)
    except (Stop,OSError,http.client.HTTPException):
        event('RECHECK','')
    progress.report('verify')
    for delay in (0.5,1,2,3,4):
        time.sleep(delay)
        try:
            after=conn.docs()
        except (Stop,OSError,http.client.HTTPException):
            break
        new=[uid for uid,row in after.items() if uid not in before
             and title_key(row[0])==title and 'collection' not in row[1].lower()
             and row[2].lower() in ('','none','pdf','application/pdf')]
        if len(new)==1:
            with db:
                db.execute("UPDATE deliveries SET outcome='done',remote_id=?,changed=CURRENT_TIMESTAMP WHERE digest=?",
                           (new[0],digest))
            event('IMPORTED',name)
            return 'sent'
    event('REVIEW',name)
    return 'pending'

def scan(folder):
    files={}
    for file in candidates(folder):
        try:
            meta=file.lstat()
            if stat.S_ISREG(meta.st_mode):
                files[file]=signature(meta)
        except FileNotFoundError:
            continue
    return files
