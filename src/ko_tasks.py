"""KOReader jobs, sharing the local PaperBridge transaction lock with native PDF sync."""
import hashlib, re, stat, time
import bridge_core as b
import books

MODES = {'ko_send','ko_ls','ko_catalog','ko_copy','ko_ink'}
UUID = re.compile(r'(?:[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}|[A-Fa-f0-9]{32})')
def scan():
    root=b.INBOX.parent/'KOReader'
    if not root.exists() or root.is_symlink() or not root.is_dir() or root.parent.is_symlink():
        return {}
    files={}
    for path in root.iterdir():
        if path.name.startswith('.') or path.suffix.lower() not in books.SUFFIXES:
            continue
        try:
            info=path.lstat()
            if stat.S_ISREG(info.st_mode):
                files[path]=str(b.signature(info))
        except FileNotFoundError:
            continue
    return files

def pending(db):
    files=scan()
    if not files:return []
    db.execute('CREATE TABLE IF NOT EXISTS gui_books(name TEXT PRIMARY KEY, signature TEXT, outcome TEXT)')
    done=dict(db.execute('SELECT name, signature FROM gui_books'))
    return [(p,files[p]) for p in sorted(files,key=lambda q:q.name.casefold()) if done.get(p.name)!=files[p]]

def report(reply,emit,entry):
    name=entry['title']
    st=entry['status']
    if st=='sent':
        reply['sent']+=1
        emit('BOOK_SENT',name+'  已复制到 KOReader。')
    elif st=='same':
        reply['unchanged']+=1
        emit('BOOK_SAME',name+'  已有相同副本。')
    elif st=='conflict':
        reply['skipped']+=1
        emit('BOOK_CONFLICT',name+'  已有不同内容的同名文件，未覆盖。请改名后再发。')
    else:
        reply['failed']+=1
        reason=entry.get('error') or entry.get('reason','')
        reason=reason if re.fullmatch(r'[a-zA-Z0-9_]{1,48}',reason) else 'KO_IO'
        hint={'space':'Mac 临时空间不足或文档过大','missing':'未找到本地原件，请先在平板打开并下载文档','archive':'原生导出格式异常，PDF 可尝试带上手写批注','format':'无法识别原件格式','incomplete':'原件导出不完整','INK_MISSING':'未找到此 PDF，试着刷新书库','INK_EXPORT':'平板未能导出 PDF','KO_SPACE':'平板空间不足','KO_NAME':'文件名过长或含特殊字符','KO_FILE':'文件为空、被修改或不可读'}.get(reason,'请稍后重试')
        emit('BOOK_FAILED',name+'  '+hint+' · '+reason)

def send_batch(db,addr,pw,reply,emit):
    jobs=pending(db)
    if not jobs:return
    time.sleep(1.3)
    fresh=scan()
    try:
        for p,sig in jobs[:12]:
            if fresh.get(p)!=sig:continue
            try:
                status=books.send(addr,pw,p)
                reply.update(login=True,connected=True)
            except FileNotFoundError:continue
            except b.Stop as e:
                if str(e) not in ('KO_NAME','KO_FILE'):raise
                status='failed'
                report(reply,emit,dict(title=p.name,status=status,error=str(e)))
            else:
                report(reply,emit,dict(title=p.name,status=status))
            with db:
                db.execute('INSERT OR REPLACE INTO gui_books VALUES (?,?,?)',(p.name,sig,status))
    finally:
        reply['bookWaiting']=len(pending(db))

def task(db,mode,addr,pw,req,reply,emit):
    if mode=='ko_send':
        send_batch(db,addr,pw,reply,emit)
        return
    if mode=='ko_ls':
        rows=books.listing(addr,pw)
        reply['items']=[dict(id=hashlib.sha256(e['title'].encode()).hexdigest(),title=e['title'],dir=False,size=e['size']) for e in rows]
    elif mode=='ko_catalog':
        import shelf
        rows=shelf.catalog(addr,pw)
        reply['items']=[dict(id=e['id'],title=e['title'],dir=False) for e in rows]
    else:
        ids=req.get('ids')
        if not isinstance(ids,list) or not 1<=len(ids)<=100 or not all(isinstance(i,str) and UUID.fullmatch(i) for i in ids):
            raise b.Stop('BAD_SELECTION')
        ids=list(dict.fromkeys(ids))
        if mode=='ko_ink':
            import ink as source
        else:
            import shelf as source
        for r in source.copy_selected(addr,pw,ids):
            report(reply,emit,r)
            if r.get('status') not in ('sent','same'):
                reply['retryIDs'].append(r['id'])
    reply.update(login=True,connected=True)
