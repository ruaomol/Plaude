#!/usr/bin/env python3
"""Build and verify the desktop installer from a signed community release."""
from pathlib import Path
import hashlib
import os
import plistlib
import subprocess
import sys
import tempfile

import dmgbuild

root = Path(__file__).resolve().parents[1]
os.chdir(root)
dist = root / 'dist'
app = dist / 'Plaude.app'
resources = app / 'Contents/Resources'
bundle = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
if (app.is_symlink() or bundle['CFBundleIdentifier'] != 'app.plaude.community'
        or bundle['CFBundleName'] != 'Plaude' or not (resources/'PublicEdition.json').is_file()
        or not os.access(resources/'PiCLI/bin/pi', os.X_OK)):
    sys.exit('Run PLAUDE_BUNDLE_PI=1 bash Scripts/build-app.sh release first.')

def run(*cmd):
    subprocess.run(cmd, check=True)

def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()

run('codesign', '--verify', '--deep', '--strict', app)
with tempfile.TemporaryDirectory(prefix='.installer-', dir=dist) as scratch:
    work = Path(scratch)
    out = work / 'Plaude.dmg'
    run('swift', 'Scripts/dmg-background.swift', work)
    dmgbuild.build_dmg(str(out), 'Plaude', settings={
        'format': 'UDZO',
        'files': [str(app)],
        'symlinks': {'Applications': '/Applications'},
        'icon': str(resources/'AppIcon.icns'),
        'background': str(work/'install.png'),
        'window_rect': ((160, 140), (600, 324)),
        'icon_locations': {'Plaude.app': (154, 183), 'Applications': (446, 183)},
        'icon_size': 108, 'text_size': 14
    })
    run(sys.executable, 'Scripts/sign-app.py', app, '--image', out)
    run('hdiutil', 'verify', '-quiet', out)
    volumes = plistlib.loads(subprocess.check_output([
        'diskutil', 'image', 'attach', '--plist', '--nobrowse', '--readOnly', out
    ]))['system-entities']
    device = volumes[0]['dev-entry']
    try:
        mount = next(Path(row['mount-point']) for row in volumes if row.get('mount-point'))
        installed = mount / app.name
        run('codesign', '--verify', '--deep', '--strict', installed)
        if (os.readlink(mount/'Applications') != '/Applications'
                or not (mount/'.DS_Store').is_file()
                or digest(installed/'Contents/MacOS/Plaude') != digest(app/'Contents/MacOS/Plaude')):
            sys.exit('The installer payload or layout is invalid.')
    finally:
        run('diskutil', 'eject', device)
    checksum = digest(out)
    out.replace(dist / out.name)
    (dist / 'Plaude.dmg.sha256').write_text(checksum + '  Plaude.dmg\n')
    print(f'Verified {dist / out.name} ({checksum})')
