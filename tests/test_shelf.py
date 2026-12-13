"""Offline integration tests for original-file export to KOReader."""
import contextlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid
import zipfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import shelf

ADDR = '192.168.2.1'
PASSWORD = 'fixture only'
PDF = b'%PDF-1.7\nreader fixture\n%%EOF\n'


def uid():
    return str(uuid.uuid4())


def archive(entries):
    data = io.BytesIO()
    with zipfile.ZipFile(data, 'w', zipfile.ZIP_DEFLATED) as z:
        for name, payload in entries:
            z.writestr(name, payload)
    return data.getvalue()


EPUB = archive([('mimetype', b'application/epub+zip'), ('META-INF/container.xml', b'xml')])


def document(ident, name, fmt='pdf'):
    return {'ID': ident, 'VissibleName': name, 'fileType': fmt, 'Type': 'DocumentType'}


def folder(ident, name):
    return {'ID': ident, 'VisibleName': name, 'Type': 'CollectionType'}


class Tablet(shelf.b.Connection):
    def __init__(self):
        super().__init__(ADDR)
        self.rows = {'': []}
        self.calls = []
        self.sock = 'fixture'

    @contextlib.contextmanager
    def open(self):
        yield self

    def check(self, timeout=12):
        self.logged_in = True

    def call(self, method, path):
        assert method == 'GET' and path.startswith('/documents/')
        self.calls.append(path)
        return 200, json.dumps(self.rows[path[len('/documents/'):]]).encode()


class ShelfTests(unittest.TestCase):
    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.tmp = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        stack.enter_context(patch.object(tempfile, 'tempdir', str(self.tmp)))
        stack.enter_context(patch('subprocess.Popen', side_effect=AssertionError('No live SSH')))
        stack.enter_context(patch('socket.socket.connect', side_effect=AssertionError('No live network')))
        self.tablet = Tablet()
        self.sent = {}
        self.responses = {}
        self.downloads = []
        self.opens = []
        self.paths = []
        self.row = self.tablet.rows['']

        @contextlib.contextmanager
        def auth(password):
            self.assertEqual(password, PASSWORD)
            yield {'fixture': 'test'}

        def connect(addr, env):
            self.assertEqual(addr, ADDR)
            self.assertEqual(env, {'fixture': 'test'})
            self.opens.append(addr)
            return self.tablet

        def publish(addr, password, path, subdir=''):
            self.assertEqual(addr, ADDR)
            self.assertEqual(password, PASSWORD)
            self.assertEqual(subdir, 'My files')
            self.assertTrue(shelf.books.valid_name(path.name))
            self.assertEqual(path.parent.parent, self.tmp)
            self.assertEqual(path.parent.stat().st_mode & 0o077, 0)
            self.paths.append(path)
            data = path.read_bytes()
            if path.name in self.sent:
                return 'same' if self.sent[path.name] == data else 'conflict'
            self.sent[path.name] = data
            return 'sent'

        class Http:
            def __init__(http, socket):
                self.assertEqual(socket, self.tablet.sock)

            def request(http, method, path, headers):
                self.assertEqual(method, 'GET')
                ident = path.split('/')[2]
                self.assertEqual(path, '/download/' + ident + '/rmdoc')
                self.assertNotIn(PASSWORD, repr(headers))
                self.downloads.append(ident)
                http.ident = ident

            def getresponse(http):
                info = self.responses[http.ident]
                if isinstance(info, bytes):
                    info = (200, info, len(info))
                code, data, length = info
                answer = io.BytesIO(data)
                answer.status, answer.length = code, length
                return answer

            def close(http):
                pass

        stack.enter_context(patch.object(shelf.handoff, 'auth_env', auth))
        stack.enter_context(patch.object(shelf.b, 'Connection', connect))
        stack.enter_context(patch.object(shelf.books, 'send', publish))
        stack.enter_context(patch.object(shelf.return_pdf, '_HTTP', Http))

    def copy(self, ids):
        result = shelf.copy_selected(ADDR, PASSWORD, ids)
        self.assertTrue(all(not p.exists() for p in self.paths))
        self.assertEqual(list(self.tmp.iterdir()), [])
        return result

    def test_bfs_native_names_unknown_formats_and_restore(self):
        f, sub, pdf, epub, ignored = [uid() for _ in range(5)]
        self.row.extend([folder(f, 'Folder'), document(pdf, 'Paper.PDF'),
                         folder(ignored, 'Trash'), document(uid(), 'Note', 'notebook'),
                         document('bad/path', 'No'), document(uid(), 'Bad', 'unsupported')])
        self.tablet.rows[f] = [folder(sub, '子目录')]
        self.tablet.rows[sub] = [folder(f, 'Cycle'), document(epub, '书名', 'application/epub+zip')]
        rows = shelf.catalog(ADDR, PASSWORD)
        self.assertEqual({item['id']: item['title'] for item in rows},
                         {pdf: 'Paper.pdf', epub: 'Folder/子目录/书名.epub'})
        self.assertEqual(self.tablet.calls, ['/documents/', '/documents/' + f,
                                             '/documents/' + sub, '/documents/'])
        self.assertFalse(self.downloads or self.sent)

    def test_native_trash_and_deleted(self):
        self.row.extend([dict(document(uid(), 'gone'), deleted=True),
                         dict(document(uid(), 'gone too'), parent='trash')])
        self.assertFalse(shelf.catalog(ADDR, PASSWORD))

    def test_copy_selected_original_only_and_no_overwrite(self):
        pdf = uid()
        self.row.extend([document(pdf, '论文'), document(uid(), 'Not selected')])
        self.responses[pdf] = archive([(pdf + '.pdf', PDF), (pdf + '.metadata', b'{}'),
                                       (pdf + '/1.rm', b'ink'), ('../../outside.pdf', b'no')])
        self.assertEqual(self.copy([pdf, pdf])[0]['status'], 'sent')
        self.assertEqual(self.downloads, [pdf])
        self.assertEqual(self.sent, {'论文.pdf': PDF})
        self.assertEqual(self.copy([pdf])[0]['status'], 'same')
        self.sent['论文.pdf'] = b'KOReader changed its own copy'
        self.assertEqual(self.copy([pdf])[0]['status'], 'conflict')
        self.assertEqual(self.sent['论文.pdf'], b'KOReader changed its own copy')

    def test_epub_original_prioritized_over_generated_pdf(self):
        book, other = uid(), uid()
        self.row.append(document(book, 'Hamlet', None))
        self.responses[book] = archive([(other + '.epub', EPUB), (other + '.pdf', PDF)])
        self.assertEqual(self.copy([book])[0]['status'], 'sent')
        self.assertEqual(self.sent, {'Hamlet.epub': EPUB})
        self.row[0]['fileType'] = 'epub'
        self.responses[book] = archive([(book + '.pdf', PDF)])
        self.assertEqual(self.copy([book])[0]['reason'], 'missing')

    def test_bad_ids_never_open_session(self):
        for invalid in ([], ['../file'], [None], [uid()] * 101, 'test'):
            with self.assertRaisesRegex(shelf.b.Stop, 'BAD_SELECTION'):
                self.copy(invalid)
        self.assertEqual(self.opens, [])

    def test_sanitization_conflicts_and_disappeared_file(self):
        a, b, missing = uid(), uid(), uid()
        for doc_id in (a, b):
            self.row.append(document(doc_id, '../../路径\n' + 'a' * 250))
            self.responses[doc_id] = archive([(doc_id + '.pdf', PDF)])
        result = self.copy([a, b, missing])
        self.assertEqual([r['status'] for r in result], ['sent', 'sent', 'failed'])
        self.assertEqual(result[-1]['reason'], 'missing')
        self.assertEqual(self.downloads, [a, b])
        self.assertEqual(len(self.sent), 2)
        self.assertEqual([r['status'] for r in self.copy([b, a])], ['same', 'same'])

    def test_reject_invalid_http_archive_and_members(self):
        doc = uid()
        self.row.append(document(doc, 'data'))
        link = zipfile.ZipInfo(doc + '.pdf')
        link.external_attr = 0o120755 << 16
        invalid = [
            (b'<html>login</html>', 'archive'),
            ((301, b'', 0), 'http'),
            ((404, b'', 0), 'missing'),
            ((200, b'Bad', 100), 'incomplete'),
            ((200, b'', shelf._LIMIT + 1), 'space'),
            (archive([(link, PDF)]), 'archive'),
            (archive([('../' + doc + '.pdf', PDF)]), 'missing'),
            (archive([(uid() + '.pdf', PDF), (uid() + '.pdf', PDF)]), 'archive'),
            (archive([(doc + '.pdf', PDF[:-7])]), 'incomplete'),
            (archive([(doc + '.pdf', b'<html/>')]), 'format'),
        ]
        for value, expected in invalid:
            self.responses[doc] = value
            attempt = self.copy([doc])[0]
            self.assertEqual(attempt['status'], 'failed')
            self.assertEqual(attempt['reason'], expected)
        self.assertFalse(self.sent)

    def test_disk_capacity_and_cleanup(self):
        doc = uid()
        self.row.append(document(doc, 'paper'))
        self.responses[doc] = archive([(doc + '.pdf', PDF)])
        with patch.object(shelf, '_capacity', side_effect=[100000, 2]):
            self.assertEqual(self.copy([doc])[0]['reason'], 'space')
        self.assertFalse(self.sent)


if __name__ == '__main__':
    unittest.main(verbosity=2)
