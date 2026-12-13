"""PaperBridge. stdin carries a single request, stdout optional progress lines and one final JSON reply."""
import contextlib, fcntl, hashlib, ipaddress, json, os, re, sqlite3, subprocess, sys, time
from pathlib import Path
sys.dont_write_bytecode=True
if getattr(sys, 'frozen', False):
    if len(sys.argv) != 1:
        from askpass_main import respond
        sys.exit(respond())
else:
    sys.path.insert(0,str(Path(__file__).resolve().parent))
import bridge_core as b
import handoff, return_pdf, ko_tasks, discovery, progress, unicodedata
Stop=b.Stop
OUTBOX=b.INBOX.parent/'Annotated'
SAFE_ID=re.compile(r'^[0-9a-fA-F-]{32,36}$')

def folder(p):
    if p.is_symlink() or p.parent.is_symlink():
        raise Stop('UNSAFE_FOLDER')
    p.mkdir(mode=0o700,parents=True,exist_ok=True)

def emit(code, msg='', reason=None):
    if code not in ('SSH_LOGIN_OK','SENDING','PULL_START','PULL_SKIPPED','ALREADY_SENT'):
        # Leave presentation to the UI so recorded events can switch languages.
        entry = {'code':code, 'text':str(msg)[:350]}
        if reason is not None and re.fullmatch(r'[A-Za-z0-9_]{1,48}', reason):
            entry['reason'] = reason
        reply['events'].append(entry)
        reply['events']=reply['events'][-32:]

def list_items(c, ident=''):
    items=c.docs(ident)
    results=[]
    for uid,(title,kind,fmt) in items.items():
        if uid in c.deleted_ids or not SAFE_ID.fullmatch(uid):continue
        isdir='collection' in kind or kind=='folder'
        if not isdir and (fmt not in ('pdf','application/pdf','','none') or kind not in ('documenttype','document','pdf','')):continue
        results.append({'id':uid,'title':c.display_names.get(uid,title),'dir':isdir})
    return sorted(results,key=lambda i:(not i['dir'],i['title'].casefold()))

def queue(db):
    files=b.scan(b.INBOX)
    if not files:return [],[]
    # Cache content outcomes only for unchanged files, for this Mac.
    db.execute("""CREATE TABLE IF NOT EXISTS gui_files(
           name TEXT PRIMARY KEY, signature TEXT NOT NULL, status TEXT NOT NULL)""")
    history={n:(sig,st) for n,sig,st in db.execute("SELECT * FROM gui_files")}
    ready=[];held=[]
    for p,sig in files.items():
        mark=history.get(p.name)
        if mark and mark[0]==str(sig):
            if mark[1]=='pending': held.append(p.name)
            if mark[1] in ('known','sent','pending','skip'):continue
        ready.append((p,sig))
    return ready,held

def selection(req):
    if 'names' not in req:
        return None
    names = req['names']
    if (req['mode'] not in ('send', 'ko_send') or not isinstance(names, list)
            or not 1 <= len(names) <= 100
            or not all(isinstance(n, str) and n and not n.startswith('.')
                        and n.isprintable() and Path(n).name == n for n in names)):
        raise Stop('BAD_SELECTION')
    keys = {unicodedata.normalize('NFC', n) for n in names}
    if len(keys) != len(names):
        raise Stop('BAD_SELECTION')
    return keys


def deliver(c,db,mode,req,names=None):
    if mode=='sleep':
        # This separate, opt-in test is never copied to the normal inbox.
        import tempfile
        with tempfile.TemporaryDirectory(prefix='paperbridge-') as d:
            ts=time.strftime('%m%d-%H%M%S')
            name='PaperBridge-Sleep-'+ts
            text='\n\n      PaperBridge   /   Wi-Fi reception test\n\n      '+name+'\n\n      If this page arrived, your tablet accepted a wireless PDF.\n\n      You can delete it at any time.\n'
            page=subprocess.run(['/usr/sbin/cupsfilter','-i','text/plain','-m','application/pdf','-'],input=text.encode('ascii'),stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=20)
            if page.returncode or not page.stdout.startswith(b'%PDF-'):raise Stop('PDF_BUILD_FAILED')
            path=Path(d)/(name+'.pdf');path.write_bytes(page.stdout)
            # Never add the disposable probe to the live queue or auto-return list.
            with contextlib.closing(b.ledger(':memory:')) as scratch:
                status=b.sync_one(c,scratch,path)
            if status!='sent':raise Stop('SLEEP_UNCERTAIN')
            reply['sent']=1
            return
    files,held=queue(db)
    waiting=len(files)
    if names is not None:
        files=[job for job in files if unicodedata.normalize('NFC',job[0].name) in names]
    if mode=='retry':
        filename=req.get('file','')
        if filename not in held:raise Stop('NOT_PENDING')
        f=b.INBOX/filename
        files=[(f,b.signature(f.lstat()))]
    if not files:
        reply.update(waiting=waiting,held=held)
        return
    time.sleep(2.2)
    latest=b.scan(b.INBOX)
    for index,(path,sig) in enumerate(files,1):
        if latest.get(path)!=sig:continue
        progress.begin(path.name,index,len(files))
        try:
            status=b.sync_one(c,db,path,mode=='retry')
        except FileNotFoundError:
            continue
        if status=='sent':reply['sent']+=1
        if status=='skip':reply['skipped']+=1
        with db:
            db.execute('INSERT OR REPLACE INTO gui_files VALUES(?,?,?)',(path.name,str(sig),status))
        if status=='pending':
            break
    outstanding,held=queue(db)
    reply.update(waiting=len(outstanding),held=held)

def request(req):
    mode=req['mode']
    names=selection(req)
    if mode in ('usb_probe', 'usb_setup'):
        folder(b.STATE)
        discovery.setup(req, reply)
        return
    if mode not in ko_tasks.MODES and mode not in {'discover','pair_wireless','verify','baseline','sleep_read','sleep','status','list','send','retry','pull','fetch','auto_pull','refresh'}:
        raise Stop('BAD_REQUEST')
    if mode == 'pair_wireless' and discovery.plugged():
        raise Stop('UNPLUG')
    addr = discovery.resolve(req.get('deviceName') or 'remarkable') if mode == 'discover' else discovery.wifi(req.get('ip',''))
    for p in (b.STATE,b.INBOX,OUTBOX):folder(p)
    with (b.STATE/'run.lock').open('a') as lock,contextlib.ExitStack() as context:
        try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:raise Stop('ALREADY_RUNNING')
        db=context.enter_context(contextlib.closing(b.ledger(b.STATE/'state.sqlite')))
        ready,held=queue(db)
        reply.update(waiting=len(ready),held=held,bookWaiting=len(ko_tasks.pending(db)))
        if mode=='status':return
        if mode=='send' and (not ready or (names is not None and not any(
                unicodedata.normalize('NFC',p.name) in names for p,_ in ready))):return
        pw=req.pop('password','')
        if not pw:raise Stop('NO_PASSWORD')
        if mode in ko_tasks.MODES:
            ko_tasks.task(db,mode,str(addr),pw,req,reply,emit)
            return
        if mode in ('sleep','sleep_read','baseline'):
            check=subprocess.run(['/usr/sbin/ioreg','-p','IOUSB','-w0','-l'],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=7)
            if check.returncode or b'"usb vendor name" = "remarkable"' in check.stdout.lower():
                raise Stop('USB_CONNECTED')
        with handoff.auth_env(pw) as env:
            conn=b.Connection(str(addr),env)
            try:
                with conn.open() as c:
                    c.check(16)
                    reply['login']=True
                    reply['address']=addr
                    reply['deviceName']=getattr(c, 'device_name', None)
                    if mode=='list':
                        reply['items']=list_items(c,req.get('folder',''))
                        reply['connected']=True
                        return
                    c.docs()
                    reply['connected']=True
                    if mode in ('send','refresh','sleep','retry'):
                        deliver(c,db,mode,req,names)
                    if mode in ('pull','auto_pull','fetch','refresh'):
                        extra=None
                        if mode=='fetch':
                            extra=req.get('ids',[])
                            if not extra or len(extra)>100 or not all(SAFE_ID.fullmatch(i) for i in extra):
                                raise Stop('BAD_SELECTION')
                        result=return_pdf.pull(c,db,OUTBOX,explicit=mode!='auto_pull',notify=emit,extra_ids=extra)
                        reply.update(saved=result.get('saved',0),failed=result.get('failed',0),unchanged=result.get('skipped',0))
            except Stop as e:
                if str(e)=="IMPORT_ADDRESS_ABSENT" and conn.logged_in:
                    reply["login"]=True
                for tag in ('HOST_KEY','LAN_ACCESS','AUTH','OFFLINE'):
                    if tag in conn.errors:raise Stop(tag)
                if not reply['login'] and 'REFUSED' in conn.errors:raise Stop('SSH_REFUSED')
                raise

def invoke(req):
    global reply
    b.event=emit
    progress.enabled=req.get('stream') is True
    reply={'bookWaiting':0,'retryIDs':[],'ok':False,'login':False,'connected':False,'events':[],'sent':0,'saved':0,
           'skipped':0,'waiting':0,'failed':0,'held':[],'items':[],'unchanged':0,'error':''}
    try:
        request(req)
        reply['ok']=True
    except Stop as e:
        reply['error']=str(e) if re.fullmatch(r'[A-Z0-9_]+',str(e)) else 'BRIDGE_ERROR'
    except return_pdf._ExportError:reply['error']='IMPORT_HTTP_UNAVAILABLE'
    except ipaddress.AddressValueError:reply['error']='WIFI_IP_INVALID'
    except (OSError,sqlite3.Error):reply['error']='LOCAL_IO'
    except Exception as e:
        reply['error']='HELPER_'+type(e).__name__
    finally:
        progress.enabled=False
    return reply

if __name__=='__main__':
    os.umask(0o077)
    data=json.load(sys.stdin)
    result=invoke(data)
    print(json.dumps(result,ensure_ascii=True,separators=(',',':')),flush=True)
