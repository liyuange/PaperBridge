"""Offline checks of the native rendered PDF -> KOReader pipeline."""
import contextlib
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import types
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'src'))
import ink

FIRST = '11111111-2222-3333-4444-555555555555'
SECOND = '11111111-2222-3333-4444-666666666666'
SAMPLE = '11111111-2222-3333-4444-777777777777'
IP = '192.168.2.8'
PW = 'test-fixture-only'
PDF = b'%PDF-1.7\nRendered native ink\n%%EOF\n'


class InkTests(unittest.TestCase):
    def setUp(self):
        cm = contextlib.ExitStack()
        self.addCleanup(cm.close)
        self.root = Path(cm.enter_context(tempfile.TemporaryDirectory()))
        cm.enter_context(patch.object(tempfile, 'tempdir', str(self.root)))
        cm.enter_context(patch('subprocess.Popen', side_effect=AssertionError('no subprocess')))
        cm.enter_context(patch('socket.socket.connect', side_effect=AssertionError('no network')))
        self.opens, self.level = 0, 0
        self.downloads, self.sent, self.paths = [], {}, []
        self.titles = {FIRST: "实验论文.pdf", SECOND: "My paper", SAMPLE: "Notebook example"}
        self.pages = {FIRST: PDF, SECOND: PDF}
        self.format = {}
        self.export_failure = None
        self.send_error = None
        self.blocked = set()
        self.errors = []
        self.logged_in = False

        @contextlib.contextmanager
        def credentials(password):
            self.assertEqual(password, PW)
            self.assertEqual(self.level, 0)
            self.level += 1
            self.opens += 1
            try:
                yield {'fixture': True}
            finally:
                self.level -= 1

        def connection(addr, env):
            self.assertEqual((addr, env), (IP, {'fixture':True}))
            return self

        cm.enter_context(patch.object(ink.handoff,'auth_env',credentials))
        cm.enter_context(patch.object(ink.bridge,'Connection',connection))
        cm.enter_context(patch.dict(sys.modules, {'books':types.SimpleNamespace(send=self.send)}))

    @contextlib.contextmanager
    def open(self):
        self.assertEqual(self.level, 1)
        yield self

    def check(self, timeout):
        if self.export_failure:
            raise ink.bridge.Stop(self.export_failure)
        self.logged_in = True

    def call(self, method, path):
        self.assertEqual((method, path), ('GET', '/documents/'))
        return 200, json.dumps([dict(ID=uid, VisibleName=title,
                                     Type='DocumentType', FileType=self.format.get(uid, 'pdf'))
                                for uid, title in self.titles.items()]).encode()

    def export_pdf(self, uid, file):
        self.assertEqual(self.level, 1)
        self.downloads.append(uid)
        file.write(self.pages[uid])
        return 200

    def send(self, addr, password, path, *, subdir):
        self.assertEqual(subdir, 'Annotated')
        self.assertEqual((addr,password,self.level), (IP,PW,0))
        self.assertTrue(path.is_relative_to(self.root))
        self.assertEqual(path.parent.stat().st_mode & 0o777, 0o700)
        self.paths.append(path)
        if self.send_error:
            raise ink.bridge.Stop(self.send_error)
        if path.name in self.blocked:
            return 'conflict'
        if path.name in self.sent:
            return 'same' if self.sent[path.name] == path.read_bytes() else 'conflict'
        self.sent[path.name] = path.read_bytes()
        return 'sent'

    def tearDown(self):
        self.assertEqual(self.level, 0)
        self.assertEqual(list(self.root.iterdir()), [])

    def test_selected_render_and_dedup(self):
        digest = hashlib.sha256(PDF).hexdigest()[:8]
        name = f'实验论文 — 批注版 [{digest}].pdf'
        self.assertEqual(ink.copy_selected(IP,PW,[FIRST,FIRST]),
                         [dict(id=FIRST,status='sent',title=name)])
        self.assertEqual(self.sent, {name: PDF})
        self.assertEqual(self.downloads, [FIRST])
        self.assertFalse(self.paths[0].exists())
        self.assertEqual(ink.copy_selected(IP,PW,[FIRST])[0]['status'], 'same')
        self.blocked.add(name)
        self.assertEqual(ink.copy_selected(IP,PW,[FIRST])[0]['status'], 'conflict')
        self.pages[FIRST] = PDF.replace(b'ink',b'ink 2')
        self.assertEqual(ink.copy_selected(IP,PW,[FIRST])[0]['status'], 'sent')
        self.assertEqual(len(self.sent), 2)
        self.assertEqual(self.sent[name],PDF)

    def test_invalid_and_missing_exports(self):
        self.pages[FIRST] = PDF[:20]
        self.format[SECOND] = "epub"
        results = ink.copy_selected(IP,PW,[FIRST,SECOND])
        self.assertEqual([item['error'] for item in results], ['INK_EXPORT','INK_MISSING'])
        self.assertEqual(self.downloads, [FIRST])
        self.assertFalse(self.sent)

    def test_filename_safety_and_batch(self):
        self.titles[FIRST] = '../:bad/\n'+('科学' * 100)
        rows = ink.copy_selected(IP,PW,[FIRST,SECOND])
        self.assertEqual([r['status'] for r in rows], ['sent','sent'])
        title = rows[0]['title']
        self.assertNotIn('/', title)
        self.assertFalse(title.startswith('.'))
        self.assertLess(len(title.encode()),200)
        self.assertEqual(self.downloads, [FIRST,SECOND])

    def test_auth_failure_and_cleanup(self):
        self.export_failure = 'SSH_NO_LOGIN_REPLY'
        self.errors = ['AUTH']
        with self.assertRaisesRegex(ink.bridge.Stop,'AUTH'):
            ink.copy_selected(IP,PW,[FIRST])
        self.assertFalse(self.downloads)
        self.export_failure = None
        self.send_error = 'HOST_KEY'
        with self.assertRaisesRegex(ink.bridge.Stop,'HOST_KEY'):
            ink.copy_selected(IP,PW,[FIRST])
        self.assertEqual(len(self.paths),1)

    def test_invalid_selection_no_connection(self):
        for ids in [None, [], [FIRST, 'not-an-id'], '../x', [FIRST]*101]:
            with self.assertRaisesRegex(ink.bridge.Stop,'BAD_SELECTION'):
                ink.copy_selected(IP,PW,ids)
        for ip in ['10.11.99.1','8.8.8.8','127.0.0.1','invalid']:
            with self.assertRaisesRegex(ink.bridge.Stop,'WIFI_IP_INVALID'):
                ink.copy_selected(ip,PW,[FIRST])
        with self.assertRaisesRegex(ink.bridge.Stop,'NO_PASSWORD'):
            ink.copy_selected(IP,'',[FIRST])
        self.assertEqual(self.opens,0)


if __name__=='__main__':
    unittest.main()
