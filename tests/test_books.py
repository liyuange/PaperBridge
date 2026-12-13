"""Run the remote book scripts against a temporary fixture, never a tablet."""
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import books

IP = '192.168.10.27'
PASSWORD = 'local-only-mock-credential'
LOCAL_RUN = subprocess.run
FIXTURE = r"""
ip(){ printf 'inet %s/24\n' "$MOCK_WLAN"; }
df(){ printf 'disk 1000000 1 %s 1%% .\n' "$MOCK_FREE"; }
if [ "$(uname -s)" = Darwin ]; then
    stat(){ /usr/bin/stat -f '%z' "$3"; }
    sha256sum(){ /usr/bin/shasum -a 256; }
fi
ln(){
    [ "$2" = '.' ] || return 1
    if [ "$MOCK_RACE" = yes ]; then printf 'competing writer' >"./${1##*/}"; fi
    /bin/ln "$1" "$2"
}
"""


class Books(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.remote = self.home / 'books'
        self.remote.mkdir()
        self.src = self.home / 'new.epub'
        self.src.write_bytes(b'fictional bytes\0\xff')
        self.env = dict(MOCK_WLAN=IP, MOCK_FREE='6000000', MOCK_RACE='no',
                        SSH_CONNECTION='192.168.10.21 50214 ' + IP + ' 22')
        self.corrupt = False
        patcher = patch.object(books.subprocess, 'run', side_effect=self.local_shell)
        self.ssh = patcher.start()
        self.addCleanup(patcher.stop)

    def local_shell(self, args, env, **options):
        self.assertEqual(args[:4], ['/usr/bin/ssh', '-F', '/dev/null', '-T'])
        self.assertIn('HostKeyAlias=10.11.99.1', args)
        self.assertIn('StrictHostKeyChecking=yes', args)
        self.assertIn('ClearAllForwardings=yes', args)
        self.assertIn('NumberOfPasswordPrompts=1', args)
        self.assertEqual('root@' + IP, args[-2])
        self.assertEqual(env.get('SSH_ASKPASS_REQUIRE'), 'force')
        self.assertNotIn(PASSWORD, str(env) + str(args))
        parts = shlex.split(args[-1])
        self.assertEqual(parts[:2], ['bash', '-c'])
        self.assertEqual(len(parts), 3)
        script = FIXTURE + parts[2].replace('/home/root', str(self.home))
        if self.corrupt:
            del options['stdin']
            options['input'] = b'truncated file'
        return LOCAL_RUN(['/bin/bash', '-c', script], env=dict(os.environ, **self.env),
                         cwd=str(self.home), **options)

    def send(self, path=None, subdir=''):
        return books.send(IP, PASSWORD, path or self.src, subdir=subdir)

    def listing(self):
        return books.listing(IP, PASSWORD)

    def test_name_never_becomes_shell_code(self):
        name = "-卷 '$' $(touch BAD) `touch BAD` \" & ;.EPUB"
        p = self.src.with_name(name)
        p.write_bytes(bytes(range(256)) * 12000)
        self.assertEqual(self.send(p), 'sent')
        self.assertEqual(self.ssh.call_count, 1)
        self.assertNotIn(name, self.ssh.call_args.args[0][-1])
        self.assertNotIn('input', self.ssh.call_args.kwargs)
        self.assertEqual((self.remote / name).read_bytes(), p.read_bytes())
        self.assertFalse((self.remote / 'BAD').exists())
        self.assertEqual(self.listing(), [{'title': name, 'size': p.stat().st_size}])

    def test_conflicts_and_duplicate(self):
        self.assertEqual(self.send(), 'sent')
        self.assertEqual(self.send(), 'same')
        dest = self.remote / self.src.name
        original = dest.read_bytes()
        self.src.write_bytes(b'updated')
        self.assertEqual(self.send(), 'conflict')
        self.assertEqual(dest.read_bytes(), original)
        self.assertEqual(list(self.remote.iterdir()), [dest])

    def test_concurrent_create_not_replaced(self):
        self.env['MOCK_RACE'] = 'yes'
        self.assertEqual(self.send(), 'conflict')
        self.assertEqual((self.remote / self.src.name).read_bytes(), b'competing writer')
        self.assertEqual(len(list(self.remote.iterdir())), 1)

    def test_folders_and_enumeration(self):
        self.assertEqual(self.listing(), [])
        for subdir in ('My files', 'Annotated', ''):
            self.assertEqual(self.send(subdir=subdir), 'sent')
        (self.remote / 'other').mkdir()
        (self.remote / 'other/hidden.epub').write_bytes(b'other')
        for n in ['.secret.epub', 'bad\nname.txt', 'note.sdr', 'missing.ext']:
            (self.remote / n).write_bytes(b'not a title')
        self.assertEqual([row['title'] for row in self.listing()],
                         ['Annotated/new.epub', 'My files/new.epub', 'new.epub'])

    def test_symlinks_and_directories(self):
        target = self.remote / self.src.name
        target.symlink_to(self.src)
        self.assertEqual(self.send(), 'conflict')
        self.assertEqual(self.listing(), [])
        target.unlink()
        target.mkdir()
        self.assertEqual(self.send(), 'conflict')
        self.assertEqual(list(target.iterdir()), [])
        outside = self.home / 'other'
        outside.mkdir()
        (self.remote / 'My files').symlink_to(outside)
        with self.assertRaisesRegex(books.b.Stop, 'KO_DIR'):
            self.send(subdir='My files')
        self.remote.rename(self.home / 'oldbooks')
        self.remote.symlink_to(outside)
        for operation in (self.listing, self.send):
            with self.assertRaisesRegex(books.b.Stop, 'KO_DIR'):
                operation()
        self.assertEqual(list(outside.iterdir()), [])

    def test_preconditions_and_truncated_data(self):
        self.corrupt = True
        with self.assertRaisesRegex(books.b.Stop, 'KO_IO'):
            self.send()
        self.assertEqual(list(self.remote.iterdir()), [])
        self.corrupt = False
        self.env['MOCK_FREE'] = '32768'
        with self.assertRaisesRegex(books.b.Stop, 'KO_SPACE'):
            self.send()
        self.env['MOCK_WLAN'] = '192.168.10.28'
        with self.assertRaisesRegex(books.b.Stop, 'WLAN_IP_MISMATCH'):
            self.send()
        self.env['SSH_CONNECTION'] = '1 2 3 4'
        with self.assertRaisesRegex(books.b.Stop, 'SSH_ADDRESS_MISMATCH'):
            self.send()
        self.assertEqual(list(self.remote.iterdir()), [])

    def test_missing_book_directory_is_not_created(self):
        self.remote.rmdir()
        for operation in (self.listing, self.send):
            with self.assertRaisesRegex(books.b.Stop, 'KO_DIR'):
                operation()
        self.assertFalse(self.remote.exists())

    def test_reject_before_ssh(self):
        supported = 'epub txt mobi pdf djvu fb2 html htm doc rtf chm cbz cbt md azw docx cbr jpg jpeg png'
        self.assertEqual(set(supported.split()), books.EXTENSIONS)
        for ext in supported.split():
            self.assertTrue(books.valid_name('中文.' + ext))
        for name in ('', '.', '.a.txt', 'd/e.pdf', 'a\\b.doc', 'x\n.epub', 'x.md\0',
                     'a.sh', '=.azw3', ' '.join(['', '.txt']), '木' * 80 + '.mobi'):
            self.assertFalse(books.valid_name(name), repr(name))
        for addr in ('127.0.0.1', '8.8.8.8', '10.11.99.1', 'host;what', '10.0.0.1\n'):
            with self.assertRaisesRegex(books.b.Stop, 'WIFI_IP_INVALID'):
                books.listing(addr, PASSWORD)
        for folder in ('x', '..', './Annotated', '/home/root', 'My files;'):
            with self.assertRaisesRegex(books.b.Stop, 'KO_DIR'):
                self.send(subdir=folder)
        link = self.home / 'local.txt'
        link.symlink_to(self.src)
        with self.assertRaisesRegex(books.b.Stop, 'KO_FILE'):
            self.send(link)
        self.src.write_bytes(b'')
        with self.assertRaisesRegex(books.b.Stop, 'KO_FILE'):
            self.send()
        self.ssh.assert_not_called()

    def test_remote_errors_are_sanitized(self):
        for raw, tag in [(b'Permission denied', 'AUTH'), (b'Host key verification failed', 'HOST_KEY'),
                         (b'Operation not permitted', 'LAN_ACCESS'), (b'No route to host', 'OFFLINE'),
                         (b'Connection refused', 'SSH_REFUSED'), (b'other', 'SSH_DISCONNECTED')]:
            self.ssh.side_effect = None
            self.ssh.return_value = subprocess.CompletedProcess([], 255, b'', raw + PASSWORD.encode())
            with self.assertRaisesRegex(books.b.Stop, '^' + tag + '$'):
                self.listing()
        self.ssh.side_effect = subprocess.TimeoutExpired([], 3)
        with self.assertRaisesRegex(books.b.Stop, 'SSH_TIMEOUT'):
            self.listing()

    def test_shelf_bytes_round_trip(self):
        data = b'name\0new\n\x1f\0\xff'
        self.assertEqual(books._remote(IP, PASSWORD, 'cat', input=data), data)
        with self.assertRaisesRegex(books.b.Stop, 'SHELF_MISSING'):
            books._remote(IP, PASSWORD, 'pb_fail SHELF_MISSING')


if __name__ == '__main__':
    unittest.main(verbosity=2)
