#!/usr/bin/env python3
"""Two disposable builds must share a certificate-bound identity, not a cdhash."""
from pathlib import Path
import json
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

root=Path(__file__).resolve().parents[1]
def command(argv):return subprocess.check_output(argv,stderr=subprocess.STDOUT,text=True)
search=shlex.split(command(['security','list-keychains','-d','user']))
with tempfile.TemporaryDirectory(prefix='plaude-fixed-signing-') as folder:
    folder=Path(folder);app=folder/'Plaude.app';state=folder/'signing'
    binary=app/'Contents/MacOS/Plaude';binary.parent.mkdir(parents=True)
    shutil.copyfile('/usr/bin/true',binary)
    info=dict(CFBundleIdentifier='app.plaude.community',CFBundleName='Plaude',CFBundleExecutable='Plaude',CFBundlePackageType='APPL')
    identities=[];hashes=[]
    for version in ['1','2']:
        info['CFBundleVersion']=version
        (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
        command([sys.executable,str(root/'Scripts/sign-app.py'),str(app),'--state-dir',str(state)])
        details=command(['codesign','-d','--verbose=4','--requirements','-',str(app)])
        identities.append(next(line.removeprefix('# ') for line in details.splitlines() if 'designated =>' in line))
        hashes.append(re.search(r'^CDHash=(.*)$',details,re.MULTILINE)[1])
    assert identities[0]==identities[1] and hashes[0]!=hashes[1]
    assert 'certificate leaf' in identities[0] and 'cdhash' not in identities[0]
    assert not any(p.suffix in {'.pem','.p12','.keychain-db'} for p in app.rglob('*'))
    assert state.stat().st_mode&0o777==0o700
    assert (state/'keychain-password').stat().st_mode&0o777==0o600
    command(['security','delete-keychain',str(state/'Plaude.keychain-db')])
assert search==shlex.split(command(['security','list-keychains','-d','user']))
report=dict(twoVersionsVerified=True,designatedRequirementStable=True,contentHashesDiffer=True,certificateBound=True,keychainSearchUnchanged=True,noPrivateMaterialInApp=True)
destination=Path(sys.argv[1]) if len(sys.argv)>1 else root/'Artifacts/signing'
destination.mkdir(parents=True,exist_ok=True)
(destination/'stable-signing.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report))
