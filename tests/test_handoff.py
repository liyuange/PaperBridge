"""Run with /usr/bin/python3 -I -B tests/test_handoff.py."""
import os
from pathlib import Path
import stat
import subprocess
import sys
import unittest
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import handoff

DUMMY = 'Demo only ää 试12!#~39'
PROMPT = "root@10.11.99.1's password: "


def helper(env, msg=PROMPT):
    return subprocess.run([env['SSH_ASKPASS'], msg], env=env, stdin=subprocess.DEVNULL,
                          capture_output=True, timeout=7)


class Tests(unittest.TestCase):
    def test_handoff(self):
        with handoff.auth_env(DUMMY) as env:
            folder = Path(env['PAPERBRIDGE_IPC'])
            self.assertEqual(env['SSH_ASKPASS_REQUIRE'], 'force')
            self.assertNotIn(DUMMY, str(env))
            self.assertEqual(folder.stat().st_mode & 0o777, 0o700)
            self.assertTrue(all(stat.S_ISFIFO(f.stat().st_mode) for f in folder.iterdir()))
            result = helper(env)
            self.assertEqual(result.returncode, 0)
            self.assertEqual(result.stdout, (DUMMY+'\n').encode())
            self.assertFalse(result.stderr)
            self.assertFalse(list(folder.iterdir()))
            self.assertNotEqual(helper(env).returncode, 0)
        self.assertFalse(folder.exists())

    def test_no_other_prompts(self):
        with handoff.auth_env(DUMMY) as env:
            for flag,msg in [('confirm', PROMPT), ('none', PROMPT), ('', 'Enter passphrase for key:'),
                             ('', 'Confirm host?'), ('', 'Password:'), ('', "user@10.11.99.1's password:")]:
                r=helper(dict(env,SSH_ASKPASS_PROMPT=flag), msg)
                self.assertNotEqual(r.returncode, 0)
                self.assertFalse(r.stdout or r.stderr)
            self.assertEqual(helper(env, "root@192.168.12.34's password:").returncode, 0)

    def test_wrong_ticket(self):
        with handoff.auth_env(DUMMY) as env:
            r=helper(dict(env,PAPERBRIDGE_TICKET='f'*64))
            self.assertNotEqual(r.returncode,0)
            self.assertFalse(r.stdout or r.stderr)

    def test_cleanup(self):
        with handoff.auth_env(DUMMY) as env:
            save=dict(env)
            folder=Path(env['PAPERBRIDGE_IPC'])
        self.assertNotIn('PAPERBRIDGE_TICKET', env)
        self.assertFalse(folder.exists())
        self.assertNotEqual(helper(save).returncode,0)

    def test_invalid_password(self):
        for p in ('', '\n', 'abc\x00', DUMMY+'\r', 'x'*511):
            with self.assertRaises(ValueError):
                with handoff.auth_env(p):
                    self.fail()


if __name__=='__main__':
    unittest.main(verbosity=2)
