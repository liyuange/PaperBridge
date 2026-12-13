import sys
sys.dont_write_bytecode = True
import io
import json
import socket
import sqlite3
import tempfile
import unittest
import importlib.util
from pathlib import Path
from unittest.mock import patch

ROOT=Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("return_pdf", ROOT.parent/"src"/"return_pdf.py")
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
sample=b"%PDF-1.4\n"+b"0"*8000+b"\n%%EOF\n"

def doc(uid="myid", name="论文.pdf", version=1, kind="pdf"):
    return {"ID": uid,"VissibleName":name,"ModifiedClient":version,"Type":"DocumentType","fileType":kind}
def collection(uid):
    return {"ID":uid,"VisibleName":"Papers","Type":"CollectionType"}

class Conn:
    def __init__(self):
        self.tree={"":[doc(),doc("pending"),doc("foreign"),doc("sample","Example document")]}
        self.calls=[]
        self.exports=[]
        self.page=sample
        self.code=200
    def call(self, method,path):
        assert method=="GET"
        assert path.startswith('/documents/')
        self.calls.append(path)
        return 200, json.dumps(self.tree[path[len('/documents/'):]]).encode()
    def export_pdf(self,uid,out):
        self.exports.append(uid)
        out.write(self.page)
        return self.code

class ReturnTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(dir=ROOT)
        self.addCleanup(self.temp.cleanup)
        self.db=sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.execute('CREATE TABLE deliveries(remote_id TEXT,outcome TEXT)')
        self.db.executemany("INSERT INTO deliveries VALUES(?,?)",[("pending","pending"),("myid","done")])
        self.folder=Path(self.temp.name)/'Annotated'
        self.conn=Conn()
        self.notes=[]
        self.no_net=patch.object(socket,'socket',side_effect=AssertionError("no network"))
        self.no_net.start()
        self.addCleanup(self.no_net.stop)

    def pull(self,force=False,ids=None):
        return m.pull(self.conn,self.db,self.folder,force,lambda *event:self.notes.append(event),ids)
    def files(self):
        return list(self.folder.glob('*.pdf'))
    def test_auto_change_duplicate_manual(self):
        self.assertEqual(self.pull(False,['foreign']),dict(saved=1,skipped=0,failed=0))
        self.assertEqual(self.conn.exports,['myid'])
        a=self.files()[0]
        self.assertEqual(a.read_bytes(),sample)
        self.assertFalse(a.stat().st_mode&0o077)
        self.assertEqual(self.pull()['skipped'],1)
        self.assertEqual(self.conn.exports,['myid'])
        self.conn.tree[""][0]['ModifiedClient']=2
        self.assertEqual(self.pull()['skipped'],1)
        self.assertEqual(self.conn.exports,['myid']*2)
        self.conn.page=sample+b"\n"
        self.assertEqual(self.pull(True),dict(saved=1,skipped=0,failed=0))
        self.assertCountEqual(self.conn.exports,['myid']*3)
        self.assertEqual(len(self.files()),2)
        self.assertEqual(a.read_bytes(),sample)
        self.assertEqual(self.pull(True)['skipped'],1)
        self.assertEqual(len(self.files()),2)
    def test_export_reason_is_separate_from_the_title(self):
        self.conn.code=404
        self.assertEqual(self.pull()['failed'],1)
        self.assertIn(('PULL_FAILED','论文','EXPORT_HTTP_404'),self.notes)

    def test_manually_selected(self):
        self.assertEqual(self.pull(True,['foreign','foreign','../myid'])['saved'],1)
        self.assertEqual(self.conn.exports,['foreign'])
        self.assertEqual(self.pull(True,[])['saved'],0)
        self.assertEqual(self.pull()['saved'],1)
        self.assertEqual(self.conn.exports,['foreign','myid'])
    def test_duplicate_title_not_identity(self):
        self.conn.tree[""]= [doc('unrelated'),doc('myid','renamed.pdf')]
        self.pull()
        self.assertEqual(self.conn.exports,['myid'])
        self.assertTrue(self.files()[0].name.startswith("renamed"))
    def test_move_cycle_restore(self):
        self.conn.tree={"":[collection('first')],"first":[collection('first'),collection('next')],"next":[doc()]}
        self.assertEqual(self.pull()['saved'],1)
        self.assertEqual(self.conn.exports,['myid'])
        self.assertEqual(self.conn.calls,['/documents/','/documents/first','/documents/next','/documents/'])
    def test_invalid_id_and_trash(self):
        self.conn.tree[""]=[dict(doc(),deleted=True),doc('foreign',kind='notebook'),doc('sample','Example document',kind='epub'),collection('../private')]
        self.assertEqual(self.pull(True),dict(saved=0,skipped=1,failed=0))
        self.assertEqual(self.conn.exports,[])
        self.assertEqual(self.conn.calls,['/documents/'])
    def test_incomplete_not_published(self):
        for self.conn.page,self.conn.code in [(sample,404),(sample[:-200],200),(b'error',200)]:
            self.assertEqual(self.pull()['failed'],1)
            self.assertFalse(list(self.folder.iterdir()))
        self.conn.page=sample
        self.conn.code=200
        self.assertEqual(self.pull()['saved'],1)
    def test_no_overwrite_edited_or_link(self):
        self.pull()
        a=self.files()[0]
        a.write_bytes(b'local edits')
        self.assertEqual(self.pull()['saved'],1)
        self.assertEqual(a.read_bytes(),b'local edits')
        b=next(x for x in self.files() if x!=a)
        b.unlink()
        b.symlink_to(a)
        self.assertEqual(self.pull()['saved'],1)
        self.assertTrue(b.is_symlink())
        self.assertEqual(a.read_bytes(),b'local edits')
    def test_name_escape(self):
        self.conn.tree[""]=[doc('myid','../folder/\x00..:....\\'+'a'*500+'.pdf')]
        self.pull()
        self.assertEqual(len(self.files()),1)
        self.assertFalse(self.files()[0].name.startswith('.'))
        self.assertTrue(len(self.files()[0].name.encode('utf8'))<255)
    def test_unknown_stamp_cooldown(self):
        self.conn.tree[""]=[doc(version=None)]
        self.assertEqual(self.pull()['saved'],1)
        self.assertEqual(self.pull()['skipped'],1)
        self.assertEqual(self.conn.exports,['myid'])
        self.db.execute('UPDATE rm_pdf_exports SET checked=0')
        self.assertEqual(self.pull()['skipped'],1)
        self.assertEqual(self.conn.exports,['myid','myid'])
    def test_manual_export_ignores_untracked_titles(self):
        self.conn.tree[""]=[doc('sample','Example document'),doc('other','Example document.pdf')]
        self.assertEqual(self.pull(True)['saved'],0)
        self.assertEqual(self.conn.exports,[])
    def test_no_ledger(self):
        self.db.execute('DELETE FROM deliveries')
        self.assertEqual(self.pull()['saved'],0)
        self.assertEqual(self.conn.calls,[])
        self.assertEqual(self.pull(True)['saved'],0)
        self.assertEqual(self.conn.exports,[])
        self.assertEqual(self.conn.calls,[])
    def test_stream(self):
        for responses,ok,count in [
            ([('200 OK', sample,len(sample),'application/pdf')],True,1),
            ([('404 Not Found', b'',0,''),('200 OK', sample,len(sample),'application/pdf')],True,2),
            ([('200 OK', sample,len(sample)+4,'application/pdf')],False,1),
            ([('200 OK', sample,len(sample),'text/html')],False,1),
            ([('301 Redirect',sample,len(sample),'application/pdf')],False,1),
            ([('503 Busy',sample,len(sample),'application/pdf')],False,1)]:
            urls=[]
            class Sock:
                def settimeout(self,s):pass
                def connect(self,path):assert path=='local-mock-path'
                def sendall(self,data):urls.append(data.split()[1])
                def makefile(self,*args):
                    code,b,n,t=responses.pop(0)
                    return io.BytesIO(('HTTP/1.1 '+code+'\r\nContent-Type: '+t+'\r\nContent-Length: '+str(n)+'\r\n\r\n').encode()+b)
                def close(self):pass
            self.conn.sock='local-mock-path'
            self.conn.check=lambda: None
            self.conn.export_pdf=None
            with patch.object(m.socket,'socket',return_value=Sock()):
                result=self.pull(True,['myid'])
            self.assertEqual(result['failed'],0 if ok else 1)
            self.assertEqual(urls,[b'/download/myid/pdf',b'/download/myid/placeholder'][:count])
            self.assertFalse(list(self.folder.glob('*.part')))
if __name__=="__main__":unittest.main(verbosity=2)
