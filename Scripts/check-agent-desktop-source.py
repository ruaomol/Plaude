#!/usr/bin/env python3
"""Check the exact npm native payload before it can enter an application."""
import hashlib
import json
from pathlib import Path
import subprocess
import platform

root=Path(__file__).resolve().parents[1]/'Resources/RuntimeBridge/AgentDesktop'
manifest=json.loads((root/'SOURCE.json').read_text())
assert manifest['version']=='1.3.1'
arch='arm64' if platform.machine()=='arm64' else 'x64'
native=manifest.get('native_build',{})
assert native.get('arch')==arch and native.get('source_commit')==manifest['commit'],'Build the reviewed native policy for this architecture first'
assert hashlib.sha256((root/'background-activation.patch').read_bytes()).hexdigest()==native['patch_sha256']
for name,expected in manifest['files'].items():
    path=root/name
    assert path.is_file() and not path.is_symlink(),name
    assert hashlib.sha256(path.read_bytes()).hexdigest()==expected,name
    if path.name.startswith('agent-desktop'):
        assert path.stat().st_mode & 0o111,name
        if name.startswith('arm64/'):
            subprocess.run(['codesign','--verify','--strict',str(path)],check=True)
print('agent-desktop 1.3.1: pinned source build, background policy, payload hashes and license verified')
