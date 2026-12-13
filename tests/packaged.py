"""Validate the actual distribution with an isolated home and no tablet."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import handoff

app = Path(sys.argv[1]).resolve()
engine = app / 'Contents/Resources/Engine/pb-engine'
assert engine.is_file() and os.access(engine, os.X_OK)
assert not (engine.parent / 'engine.py').exists()
assert (app / 'Contents/Resources/Notices/LICENSE.cpython.txt').is_file()
binaries = []
with tempfile.TemporaryDirectory(prefix='pb-test-') as tmp:
    env = dict(HOME=tmp, PATH='/usr/bin:/bin:/usr/sbin:/sbin', LANG='en_US.UTF-8', TMPDIR=tmp)
    for req, error in [({'mode':'status','ip':'192.168.12.34'}, ''),
                       ({'mode':'verify','ip':'0.0.0.0'}, 'WIFI_IP_INVALID'),
                       ({'mode':'discover','deviceName':'not/a/hostname'}, 'NOT_FOUND')]:
        p = subprocess.run([str(engine)], env=env, input=json.dumps(req).encode(),
                           capture_output=True, check=True, timeout=12)
        value = json.loads(p.stdout)
        assert value['error'] == error and value['ok'] == (not error), value
    assert (Path(tmp)/'Library/Application Support/rM2-PDF-Sync/state.sqlite').exists()
    with handoff.auth_env('example-only') as ipc:
        env.update({k:v for k,v in ipc.items() if k.startswith('PAPERBRIDGE_')})
        p = subprocess.run([str(engine), "root@10.11.99.1's password: "], env=env,
                           capture_output=True, check=True, timeout=8)
        assert p.stdout == b'example-only\n' and not p.stderr
for path in app.rglob('*'):
    if path.is_symlink():
        assert app in path.resolve(strict=True).parents, path
    if not path.is_file():
        continue
    data = path.read_bytes()
    assert str(Path.home()).encode() not in data, path
    if data[:4] in [b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe']:
        binaries.append(str(path))
assert len(binaries)>10
info = subprocess.check_output(['otool','-l',*binaries],text=True)
targets = re.findall(r'^\s*minos\s+(\d+)\.', info, re.M)
assert len(targets)==len(binaries) and max(map(int,targets))<=14, targets
links = subprocess.check_output(['otool','-L',*binaries],text=True)
for line in links.splitlines():
    if line.startswith('\t'):
        assert line.strip().startswith(('/usr/lib/', '/System/Library/', '@')), line
print('Embedded engine, offline queue, password helper and', len(binaries), 'binaries OK')
