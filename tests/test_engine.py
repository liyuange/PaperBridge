"""Offline PaperBridge integration suite. No device, account or real SSH needed.

From the source folder: /usr/bin/python3 -I -B tests/test_engine.py
"""
import contextlib
from email.parser import BytesParser
from email import policy
import json
import io
import runpy
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'src'))
with patch.dict(os.environ, {'HOME':str(HERE)}):
    import engine as e

TOKEN = 'test-only-fictitious-value!'
PROOF = object()
FAKE_IP = '192.168.12.34'


def pdf(text):
    return b'%PDF-1.4\n% Offline fixture: ' + text.encode('utf-8') + b'\n%%EOF\n'


class Fixture(e.b.Connection):
    """Simulate the SSH transport; keep the real document parsing code."""
    def __init__(self):
        super().__init__(FAKE_IP)
        self.rows = {}
        self.originals = {}
        self.posts = []
        self.opens = 0
        self.downloads = []
        self.failure = None

    def add(self, name, content, fmt='pdf', kind='DocumentType', parent=''):
        uid = str(uuid.uuid4())
        self.rows[uid] = dict(ID=uid, VisibleName=name, fileType=fmt, Type=kind,
                              Parent=parent, Version=1)
        self.originals[uid] = content
        return uid

    @contextlib.contextmanager
    def open(self):
        self.opens += 1
        self.errors = []
        if self.failure in ('OFFLINE', 'AUTH', 'HOST_KEY'):
            self.errors.append(self.failure)
            raise e.Stop('SSH_NO_LOGIN_REPLY')
        yield self

    def check(self, timeout=12):
        if self.failure == 'OFFLINE':
            raise e.Stop('SSH_DISCONNECTED')

    def call(self, method, path, data=None, content_type=None):
        if self.failure == 'NO_WEB':
            raise e.Stop('IMPORT_HTTP_UNAVAILABLE')
        if method == 'GET' and path.startswith('/documents/'):
            parent = path[len('/documents/'):]
            return 200, json.dumps([r for r in self.rows.values() if r['Parent']==parent]).encode()
        if (method, path) != ('POST', '/upload'):
            raise AssertionError('Unexpected request')
        msg = BytesParser(policy=policy.default).parsebytes(
            b'Content-Type: '+content_type.encode()+b'\r\n\r\n'+data)
        parts = list(msg.iter_parts())
        assert len(parts)==1 and parts[0].get_param('name', header='content-disposition')=='file'
        name = parts[0].get_filename()
        content = parts[0].get_payload(decode=True)
        self.posts.append((name,content))
        if self.failure=='NO_RECEIPT':
            raise e.Stop('IMPORT_HTTP_UNAVAILABLE')
        self.add(name[:-4],content)
        return 201,b''

    def export_pdf(self,uid,out):
        self.downloads.append(uid)
        out.write(self.originals[uid])
        return 200


class BackendTests(unittest.TestCase):
    def setUp(self):
        ctx=contextlib.ExitStack()
        self.addCleanup(ctx.close)
        self.home=Path(ctx.enter_context(tempfile.TemporaryDirectory(prefix='engine-test-',dir=str(HERE))))
        ctx.enter_context(patch.dict(os.environ, {'HOME':str(self.home),'TMPDIR':str(self.home)}))
        ctx.enter_context(patch.object(tempfile,'tempdir',str(self.home)))
        self.inbox=self.home/'reMarkable'/'Inbox'
        self.state=self.home/'Library'/'Application Support'/'State'
        self.outbox=self.home/'reMarkable'/'Annotated'
        ctx.enter_context(patch.object(e.b,'INBOX',self.inbox))
        ctx.enter_context(patch.object(e.b,'STATE',self.state))
        ctx.enter_context(patch.object(e,'OUTBOX',self.outbox))
        ctx.enter_context(patch.object(e.b,'event',e.emit))
        ctx.enter_context(patch('socket.socket.connect', side_effect=AssertionError('no network')))
        ctx.enter_context(patch('subprocess.Popen', side_effect=AssertionError('no external programs')))
        ctx.enter_context(patch('time.sleep', return_value=None))
        self.usb=False
        self.tablet=Fixture()
        self.auth_count=0
        self.commands=[]
        @contextlib.contextmanager
        def fake_auth(value):
            self.assertEqual(value,TOKEN)
            self.auth_count += 1
            yield PROOF
        def connection(addr,env):
            self.assertIs(env,PROOF)
            self.assertEqual(addr,FAKE_IP)
            return self.tablet
        ctx.enter_context(patch.object(e.handoff,'auth_env',fake_auth))
        ctx.enter_context(patch.object(e.b,'Connection',connection))
        ctx.enter_context(patch.object(e.subprocess,'run',side_effect=self.fake_run))

    def test_discovery_verifies_before_use_without_upload(self):
        self.tablet.device_name="tablet"
        with patch.object(e.discovery,"resolve",return_value=FAKE_IP):
            self.tablet.failure="HOST_KEY"
            self.assertNotIn("address",self.invoke("discover","HOST_KEY"))
            self.tablet.failure=None
            answer=self.invoke("discover")
            self.assertTrue(answer["login"] and answer["connected"])
            self.assertEqual(answer["address"],FAKE_IP)
            self.assertEqual(answer["deviceName"],"tablet")
            self.assertFalse(self.tablet.posts)

    def fake_run(self,args,**kwargs):
        self.commands.append(args[0])
        if args[0]=='/usr/sbin/ioreg':
            data=b'"USB Vendor Name" = "reMarkable"' if self.usb else b''
        elif args[0]=='/usr/sbin/cupsfilter':
            self.assertIn(b'PaperBridge-Sleep-',kwargs['input'])
            data=pdf('sleep probe')
        else:
            raise AssertionError('Unexpected external program')
        return subprocess.CompletedProcess(args,0,stdout=data)

    def invoke(self,mode,expected='',**kw):
        req={'mode':mode,'ip':FAKE_IP,**kw}
        if mode!='status':
            req.setdefault('password',TOKEN)
        # Exercise the exact one-line JSON protocol used by the macOS app.
        stdin, stdout = io.StringIO(json.dumps(req)), io.StringIO()
        saved_umask = os.umask(0o077)
        try:
            with patch.object(sys, 'stdin', stdin), contextlib.redirect_stdout(stdout), patch.object(sys, 'path', list(sys.path)):
                runpy.run_path(e.__file__, run_name='__main__')
        finally:
            os.umask(saved_umask)
        payload=stdout.getvalue()
        self.assertEqual(len(payload.splitlines()),1)
        self.assertNotIn(TOKEN,payload)
        self.assertNotIn(str(self.home),payload)
        reply=json.loads(payload)
        self.assertEqual(reply['error'],expected,reply)
        self.assertEqual(reply['ok'],not expected,reply)
        return reply

    def write(self,name='论文.pdf',body='paper'):
        self.inbox.mkdir(parents=True,exist_ok=True)
        path=self.inbox/name
        path.write_bytes(pdf(body))
        return path

    def test_finder_batch_only_selected_files(self):
        self.write('not selected.pdf', 'queued')
        self.write('cafe\u0301.pdf', 'selected')
        answer=self.invoke('send',names=['café.pdf'])
        self.assertEqual((answer['sent'],answer['waiting']),(1,1))
        self.assertEqual(self.tablet.posts,[('café.pdf',pdf('selected'))])
        self.assertEqual(self.invoke('send',names=['café.pdf'])['waiting'],1)
        self.assertEqual(self.invoke('send',names=['gone.pdf'])['sent'],0)
        self.assertEqual(self.tablet.opens,1)
        self.assertEqual(self.invoke('send')['sent'],1)

    def test_finder_selection_never_falls_back_to_all(self):
        self.write()
        for mode in ('send','ko_send','refresh'):
            for names in (None,[],[''],['a.pdf','a.pdf'],['../b.pdf'],['a.pdf',1],'a.pdf'):
                self.invoke(mode,'BAD_SELECTION',names=names)
        self.assertEqual(self.tablet.opens,0)

    def test_finder_books_filter_precedes_batch_limit(self):
        folder=self.inbox.parent/'KOReader'
        folder.mkdir(parents=True)
        for i in range(22):
            (folder/('%02d.epub' % i)).write_bytes(b'abc')
        with patch.object(e.ko_tasks.books,'send',return_value='sent') as send:
            answer=self.invoke('ko_send',names=['20.epub','21.epub'])
            self.assertEqual([c.args[2].name for c in send.call_args_list],['20.epub','21.epub'])
            self.assertEqual((answer['sent'],answer['bookWaiting']),(2,20))

    def test_stream_private_progress_and_final_reply(self):
        self.write('文档.pdf')
        stream=io.StringIO()
        req=dict(mode='send',ip=FAKE_IP,password=TOKEN,stream=True)
        with contextlib.redirect_stdout(stream):
            print(json.dumps(e.invoke(req)))
        events=[json.loads(line) for line in stream.getvalue().splitlines()]
        self.assertTrue(events[-1]['ok'])
        self.assertEqual(events[-1]['sent'],1)
        self.assertEqual([i['stage'] for i in events[:-1]],['prepare','verify'])
        self.assertEqual(events[0]['name'],'文档.pdf')
        self.assertNotIn(TOKEN,stream.getvalue())
        self.assertNotIn(str(self.home),stream.getvalue())
        self.assertFalse(e.progress.enabled)

    def test_book_queue_does_not_leak_to_native(self):
        books=self.inbox.parent/'KOReader'
        books.mkdir(parents=True)
        for name in ['Hidden.bin','.pending.epub','本地论文.PDF','book.Epub']:
            (books/name).write_bytes(b'abc')
        (books/'alias.pdf').symlink_to(books/'本地论文.PDF')
        self.write('Native.pdf')
        status=self.invoke('status')
        self.assertEqual((status['bookWaiting'],status['waiting']),(2,1))
        with patch.object(e.ko_tasks.books,'send',side_effect=e.Stop('OFFLINE')):
            self.assertEqual(self.invoke('ko_send','OFFLINE')['bookWaiting'],2)
        with patch.object(e.ko_tasks.books,'send',side_effect=['sent','same']) as send:
            status=self.invoke('ko_send')
            self.assertEqual(status['bookWaiting'],0)
            self.assertEqual(status['sent'],1)
            self.assertEqual(status['unchanged'],1)
            self.assertTrue(status['connected'])
            self.assertEqual(self.invoke('ko_send')['sent'],0)
            self.assertEqual(send.call_count,2)
            self.assertEqual(self.tablet.opens,0)
            self.assertEqual(self.invoke('status')['waiting'],1)
        self.assertEqual(self.invoke('send')['sent'],1)
        self.assertEqual(self.tablet.posts[0][0],'Native.pdf')

    def test_books_listing_and_conflict(self):
        books=self.inbox.parent/'KOReader'
        books.mkdir(parents=True)
        (books/'b.txt').write_bytes(b'a')
        with patch.object(e.ko_tasks.books,'send',return_value='conflict'):
            r=self.invoke('ko_send')
            self.assertEqual((r['skipped'],r['bookWaiting']),(1,0))
            self.assertEqual(r['events'][0]['code'],'BOOK_CONFLICT')
        with patch.object(e.ko_tasks.books,'listing',return_value=[dict(title='b.txt',size=55)]):
            row=self.invoke('ko_ls')['items'][0]
            self.assertEqual((row['title'],row['size'],row['dir']),('b.txt',55,False))
        self.assertEqual(self.tablet.opens,0)

    def test_native_shelf_and_copy_selection(self):
        import ink,shelf
        uid=self.tablet.add('试读',pdf('local'))
        with patch.object(shelf,'catalog',return_value=[dict(title='试读.pdf',id=uid)]):
            self.assertEqual(self.invoke('ko_catalog')['items'][0]['id'],uid)
        for mode,source in [('ko_copy',shelf),('ko_ink',ink)]:
            self.invoke(mode,'BAD_SELECTION',ids=['../bad'])
            self.invoke(mode,'BAD_SELECTION',ids=[])
            with patch.object(source,'copy_selected',return_value=[dict(id=uid,status='sent',title='试读.pdf')]) as send:
                r=self.invoke(mode,ids=[uid,uid])
                self.assertEqual(r['sent'],1)
                send.assert_called_once_with(FAKE_IP,TOKEN,[uid])
            with patch.object(source,'copy_selected',return_value=[dict(id=uid,status='failed',title='试读.pdf',reason='missing')]):
                self.assertEqual(self.invoke(mode,ids=[uid])['retryIDs'],[uid])
        self.assertFalse(self.tablet.posts)
        self.assertFalse(list(self.outbox.iterdir()))

    def test_activity_is_language_neutral(self):
        self.write('论文  已确认.pdf')
        result=self.invoke('send')
        self.assertIn({'code':'IMPORTED','text':'论文  已确认.pdf'},result['events'])
        self.assertTrue(all('reason' not in note for note in result['events']))

    def test_no_default_device(self):
        for data in ({}, {'ip': ''}):
            reply=e.invoke({'mode':'verify', **data})
            self.assertEqual(reply['error'],'WIFI_IP_INVALID')
        self.assertEqual(self.auth_count,0)
        self.assertEqual(self.tablet.opens,0)

    def test_do_not_offer_deleted_documents(self):
        gone=self.tablet.add('Removed',pdf('gone'))
        self.tablet.rows[gone]['Deleted']=True
        kept=self.tablet.add('Kept',pdf('kept'))
        self.assertEqual([r['id'] for r in self.invoke('list')['items']],[kept])

    def test_verify_status_and_wrong_password(self):
        self.assertEqual(self.invoke('status')['waiting'],0)
        self.assertEqual(self.auth_count,0)
        reply=self.invoke('verify')
        self.assertTrue(reply['login'] and reply['connected'])
        self.assertEqual(self.auth_count,1)
        self.assertEqual(self.tablet.posts,[])
        self.invoke('verify','NO_PASSWORD',password='')
        self.invoke('verify','WIFI_IP_INVALID',ip='10.11.99.1')
        self.invoke('verify','WIFI_IP_INVALID',ip='203.0.113.8')
        self.assertEqual(self.auth_count,1)
        for problem in ('HOST_KEY','AUTH','OFFLINE'):
            self.tablet.failure=problem
            reply=self.invoke('verify',problem)
            self.assertFalse(reply['login'] or reply['connected'])
        self.tablet.failure='NO_WEB'
        reply=self.invoke('verify','IMPORT_HTTP_UNAVAILABLE')
        self.assertTrue(reply['login'])
        self.assertFalse(reply['connected'])

    def test_send_status_duplicates_and_changed_title(self):
        first=self.write()
        self.write('.unpublished.pdf','hidden')
        (self.inbox/'linked.pdf').symlink_to(first)
        self.assertEqual(self.invoke('status')['waiting'],1)
        self.assertEqual(self.auth_count,0)
        reply=self.invoke('send')
        self.assertEqual((reply['sent'],reply['waiting'],reply['held']),(1,0,[]))
        self.assertEqual(self.tablet.posts,[(first.name,first.read_bytes())])
        self.assertEqual(self.invoke('status')['waiting'],0)
        self.assertEqual(self.invoke('send')['sent'],0)
        self.assertEqual(self.tablet.opens,1)
        self.write('renamed.pdf')
        self.assertEqual(self.invoke('send')['sent'],0)
        self.write(body='changed')
        self.assertEqual(self.invoke('send')['skipped'],1)
        self.assertEqual(len(self.tablet.posts),1)

    def test_offline_queue_recovers_on_next_request(self):
        self.write()
        self.tablet.failure='OFFLINE'
        self.assertEqual(self.invoke('send','OFFLINE')['waiting'],1)
        self.assertEqual(self.invoke('status')['waiting'],1)
        self.assertFalse(self.tablet.posts)
        self.tablet.failure=None
        self.assertEqual(self.invoke('send')['sent'],1)
        self.assertEqual(self.invoke('status')['waiting'],0)
        self.assertEqual(len(self.tablet.posts),1)

    def test_lost_receipt_requires_selected_retry(self):
        first=self.write()
        self.tablet.failure='NO_RECEIPT'
        self.assertEqual(self.invoke('send')['held'],[first.name])
        self.assertEqual(self.invoke('status')['held'],[first.name])
        self.tablet.failure=None
        self.assertEqual(self.invoke('send')['sent'],0)
        self.invoke('retry','NOT_PENDING',file='unrelated.pdf')
        self.assertEqual(len(self.tablet.posts),1)
        reply=self.invoke('retry',file=first.name)
        self.assertEqual((reply['sent'],reply['held']),(1,[]))
        self.assertEqual(len(self.tablet.posts),2)

    def test_list_and_fetch_one_only(self):
        folder=self.tablet.add('Folder',b'','','CollectionType')
        other=self.tablet.add('Other',pdf('other'))
        selected=self.tablet.add('Notes',pdf('selected'),parent=folder)
        self.tablet.add('Untouched',b'notebook','notebook')
        root=self.invoke('list')['items']
        self.assertEqual([i['id'] for i in root],[folder,other])
        self.assertEqual(self.invoke('list',folder=folder)['items'][0]['id'],selected)
        self.invoke('fetch','BAD_SELECTION',ids=['../unsafe'])
        self.assertEqual(self.invoke('fetch',ids=[selected])['saved'],1)
        self.assertEqual(self.tablet.downloads,[selected])
        files=list(self.outbox.glob('*.pdf'))
        self.assertEqual([p.read_bytes() for p in files],[pdf('selected')])
        repeated=self.invoke('fetch',ids=[selected])
        self.assertEqual((repeated['saved'],repeated['unchanged']),(0,1))
        self.assertEqual(list(self.outbox.glob('*.pdf')),files)
        self.assertFalse(self.tablet.posts)

    def test_pull_after_send_does_not_replace_original(self):
        source=self.write()
        self.assertEqual(self.invoke('send')['sent'],1)
        uid=next(iter(self.tablet.rows))
        self.tablet.add('Other',pdf('other'))
        self.tablet.originals[uid]=pdf('annotated')
        self.assertEqual(self.invoke('pull')['saved'],1)
        self.assertEqual(self.tablet.downloads,[uid])
        self.assertEqual(source.read_bytes(),pdf('paper'))
        self.assertEqual([f.read_bytes() for f in self.outbox.glob('*.pdf')],[pdf('annotated')])
        self.assertEqual(self.invoke('auto_pull')['unchanged'],1)
        self.assertEqual(self.tablet.downloads,[uid])
        self.tablet.originals[uid]=pdf('annotated v2')
        self.tablet.rows[uid]['Version']+=1
        self.assertEqual(self.invoke('auto_pull')['saved'],1)
        self.assertEqual({f.read_bytes() for f in self.outbox.glob('*.pdf')},{pdf('annotated'),pdf('annotated v2')})
        self.assertEqual(self.invoke('status')['waiting'],0)

    def test_read_only_sleep_probes(self):
        self.usb=True
        for mode in ('baseline','sleep_read'):
            self.invoke(mode,'USB_CONNECTED')
        self.assertEqual(self.tablet.opens,0)
        self.usb=False
        for mode in ('baseline','sleep_read'):
            self.assertTrue(self.invoke(mode)['connected'])
        self.assertEqual(self.tablet.opens,2)
        self.assertFalse(self.tablet.posts)

    def test_sleep_isolated_from_queued_private_files(self):
        real=self.write('Private draft.pdf','do not send')
        self.usb=True
        self.invoke('sleep','USB_CONNECTED')
        self.assertEqual(self.tablet.opens,0)
        self.assertFalse(self.tablet.posts)
        self.usb=False
        reply=self.invoke('sleep')
        self.assertEqual(reply['sent'],1)
        self.assertEqual(len(self.tablet.posts),1)
        name,data=self.tablet.posts[0]
        self.assertTrue(name.startswith('PaperBridge-Sleep-'))
        self.assertEqual(data,pdf('sleep probe'))
        self.assertEqual(list(self.inbox.iterdir()),[real])
        self.assertEqual(self.invoke('status')['waiting'],1)
        self.assertEqual(self.invoke('auto_pull')['saved'],0)
        self.assertFalse(self.tablet.downloads)
        self.assertFalse(list(self.home.glob('paperbridge-*')))
        self.assertEqual(self.commands,['/usr/sbin/ioreg','/usr/sbin/ioreg','/usr/sbin/cupsfilter'])

if __name__=='__main__':
    unittest.main(verbosity=2)
