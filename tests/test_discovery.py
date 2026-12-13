"""Physically attached tablet and Bonjour scenarios, without network access."""
import base64
import contextlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import discovery as d
import engine
import books


def sample_key(byte):
    data = b'\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20' + byte * 32
    return b'10.11.99.1 ssh-ed25519 ' + base64.b64encode(data)


class SetupTests(unittest.TestCase):
    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        home = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        self.home = home
        stack.enter_context(patch.dict(os.environ, {'HOME':str(home)}))
        stack.enter_context(patch.object(d.b,'STATE',home/'state'))
        stack.enter_context(patch.object(d.b,'event',d.b.event))
        stack.enter_context(patch('subprocess.Popen',side_effect=AssertionError('no external processes')))
        self.observed = sample_key(b'a')
        self.fingerprint = d.read_key(self.observed)
        self.req = dict(mode='usb_setup',fingerprint=self.fingerprint,trust=True,password='example-only')
        self.route = b'  interface: en7\n flags: <UP,HOST,DONE>\n'
        self.cfg = b'\tinet 10.11.99.2 netmask 0xfffffff8\n'
        self.usb = b'"USB Vendor Name" = "reMarkable"'
        self.wifi = b'PB_WIFI=192.168.12.34\nPB_NAME=Tablet-2\n'
        self.login = 0
        self.calls = []
        self.previous = b''
        self.resolved = b'name: tablet-2.local\nip_address: 192.168.12.34\n'
        stack.enter_context(patch.object(d,'run',self.run_fixture))
        self.auth = stack.enter_context(patch.object(d.handoff,'auth_env',
                                side_effect=lambda pw: contextlib.nullcontext({'ASKPASS':'fixture'})))

    def run_fixture(self,args,timeout=0,env=None):
        self.calls.append(args)
        self.assertNotIn('example-only',str(args)+str(env))
        def done(out,rc=0):
            return subprocess.CompletedProcess(args,rc,out,b'')
        if args[0]=='/usr/sbin/ioreg':return done(self.usb)
        if args[0]=='/sbin/route':return done(self.route)
        if args[0]=='/sbin/ifconfig':return done(self.cfg)
        if args[0]=='/usr/bin/dscacheutil':return done(self.resolved)
        if args[0]=='/usr/bin/ssh-keygen':return done(self.previous)
        self.assertEqual(args[0],'/usr/bin/ssh')
        self.assertEqual(args[-2],'root@10.11.99.1')
        self.assertEqual(args[args.index('-B')+1],'en7')
        key_file = Path(next(a.split('=',1)[1] for a in args if a.startswith('UserKnownHostsFile=')))
        if 'PreferredAuthentications=none' in args:
            self.assertIn('BatchMode=yes',args)
            self.assertNotIn('SSH_ASKPASS',env)
            self.assertEqual(args[-1],'true')
            key_file.write_bytes(self.observed+b'\n')
            return done(b'',255)
        self.assertIn('StrictHostKeyChecking=yes',args)
        self.assertEqual(key_file.read_bytes().strip(),self.observed)
        self.assertEqual(env,{'ASKPASS':'fixture'})
        return done(self.wifi,self.login)

    def test_no_cable_or_wrong_route_never_invokes_ssh(self):
        for route,cfg in [(b'interface: utun1\n',self.cfg),
                          (self.route+b'GATEWAY',self.cfg),(self.route,b'inet 192.168.1.2 ')]:
            self.route=route
            self.cfg=cfg
            self.assertEqual(engine.invoke(self.req)['error'],'USB_LINK')
        self.usb=b''
        self.assertEqual(engine.invoke(self.req)['error'],'USB_MISSING')
        self.assertNotIn('/usr/bin/ssh',[a[0] for a in self.calls])
        self.auth.assert_not_called()

    def test_read_only_probe(self):
        r=engine.invoke(dict(mode='usb_probe'))
        self.assertTrue(r['ok'])
        self.assertEqual(r['fingerprint'],self.fingerprint)
        self.assertNotIn(self.observed.decode(),json.dumps(r))
        self.assertFalse(d.b.pin_file().exists())
        self.auth.assert_not_called()

    def test_confirmed_key_required_before_password(self):
        for changes in [dict(trust=False),dict(trust='true'),dict(fingerprint='other')]:
            self.assertEqual(engine.invoke(dict(self.req,**changes))['error'],'HOST_KEY')
        self.observed=sample_key(b'b')
        self.assertEqual(engine.invoke(self.req)['error'],'HOST_KEY')
        self.auth.assert_not_called()
        self.assertFalse(d.b.pin_file().exists())

    def test_conflicting_terminal_key(self):
        prior=self.home/'.ssh'/'known_hosts'
        prior.parent.mkdir()
        self.previous=sample_key(b'b')
        prior.write_bytes(self.previous)
        self.assertEqual(engine.invoke(self.req)['error'],'HOST_KEY')
        self.assertEqual(prior.read_bytes(),self.previous)
        self.auth.assert_not_called()

    def test_pin_after_login_and_do_not_modify_wireless_by_default(self):
        r=engine.invoke(self.req)
        self.assertEqual(r['address'],'192.168.12.34')
        self.assertEqual(r['deviceName'],'tablet-2')
        self.assertNotIn('rm-ssh-over-wlan',self.calls[-1][-1])
        self.assertNotIn('example-only',json.dumps(r))
        self.assertEqual(d.b.pin_file().read_bytes().strip(),self.observed)
        self.assertIn('GlobalKnownHostsFile=/dev/null',books._command(r['address'],'true'))
        self.assertIn('StrictHostKeyChecking=yes',books._command(r['address'],'true'))
        self.observed=sample_key(b'b')
        self.assertEqual(engine.invoke(dict(self.req,fingerprint=d.read_key(self.observed)))['error'],'HOST_KEY')
        self.assertEqual(self.auth.call_count,1)

    def test_explicit_opt_in_only(self):
        for option in (False,1,'true',True):
            r=engine.invoke(dict(self.req,enable=option))
            self.assertTrue(r['ok'])
            self.assertEqual('rm-ssh-over-wlan on' in self.calls[-1][-1],option is True)

    def test_failed_usb_validation_does_not_pin(self):
        for code,error in [(71,'WRONG_MODEL'),(72,'NO_WIFI'),(73,'WLAN_ENABLE'),(255,'USB_LINK')]:
            self.login=code
            self.assertEqual(engine.invoke(self.req)['error'],error)
            self.assertFalse(d.b.pin_file().exists())
        self.login=0
        self.wifi=b'PB_WIFI=10.11.99.1\n'
        self.assertEqual(engine.invoke(self.req)['error'],'WIFI_IP_INVALID')
        self.assertFalse(d.b.pin_file().exists())

    def test_wireless_final_step_requires_unplug(self):
        self.assertEqual(engine.invoke(dict(mode='pair_wireless'))['error'],'UNPLUG')
        self.auth.assert_not_called()

    def test_lookup_one_local_name_only(self):
        self.assertEqual(d.resolve('Tablet-2'),'192.168.12.34')
        self.assertEqual(self.calls[-1][-1],'tablet-2.local')
        for name in ['','-name','a.local','x/y','host.com','127.0.0.1','☃',None]:
            with self.assertRaises(d.b.Stop):
                d.resolve(name)
        self.assertEqual(len(self.calls),1)
        self.auth.assert_not_called()

    def test_unusable_or_ambiguous_lookup_never_authenticates(self):
        for value in (b'',b'ip_address: 10.11.99.1',b'ip_address: 8.8.8.8',
                      self.resolved+b'ip_address: 192.168.12.56\n'):
            self.resolved=value
            r=engine.invoke(dict(mode='discover',password='example-only'))
            self.assertEqual(r['error'],'NOT_FOUND')
        self.auth.assert_not_called()
