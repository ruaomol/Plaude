#!/usr/bin/env python3
"""Capture the installed, signed Claude web distribution as a static input.

Only the application bundle is read. Account data, cookies, caches and model
configuration are never inputs. The capture is for research; production builds
must pin their reviewed dependency closure under Resources/Reference.
"""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import struct
import subprocess


def archive_entries(node, prefix=''):
    for name, entry in node.get('files', {}).items():
        relative = prefix + name
        if 'files' in entry:
            yield from archive_entries(entry, relative + '/')
        else:
            yield relative, entry


def capture(app, output):
    app = app.resolve(strict=True)
    output = output.resolve()
    if output == app or app in output.parents or output.exists():
        raise ValueError('Use a new capture directory outside the application bundle')
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if info.get('CFBundleIdentifier') != 'com.anthropic.claudefordesktop':
        raise ValueError('Not a Claude Desktop bundle')
    archive = app / 'Contents/Resources/ion-dist.asar'
    if not archive.is_file() or archive.is_symlink():
        raise ValueError('This capture requires the packaged ion-dist.asar distribution')
    with archive.open('rb') as handle:
        archive_hash = hashlib.file_digest(handle, 'sha256').hexdigest()
    records = []
    with archive.open('rb') as handle:
        header = struct.unpack('<4I', handle.read(16))
        if header[0] != 4 or not 0 < header[3] <= 16 * 1024 * 1024:
            raise ValueError('Invalid ASAR header')
        tree = json.loads(handle.read(header[3]))
        base = 8 + header[1]
        entries = list(archive_entries(tree))
        # Validate the entire directory before writing any file.
        for name, entry in entries:
            path = PurePosixPath(name)
            if path.is_absolute() or '..' in path.parts or entry.get('link') or entry.get('unpacked'):
                raise ValueError('Unsupported archive entry: ' + name)
            size, offset = entry.get('size'), int(entry.get('offset', -1))
            if not isinstance(size, int) or size < 0 or offset < 0 or base + offset + size > archive.stat().st_size:
                raise ValueError('Invalid archive extent: ' + name)
        output.mkdir(parents=True)
        for name, entry in entries:
            handle.seek(base + int(entry['offset']))
            data = handle.read(entry['size'])
            if len(data) != entry['size']:
                raise ValueError('Truncated entry: ' + name)
            target = output / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            records.append(dict(path=name, bytes=len(data), sha256=hashlib.sha256(data).hexdigest()))
    manifest = dict(application=str(app), version=info['CFBundleShortVersionString'],
        bundleID=info['CFBundleIdentifier'], archive='Contents/Resources/ion-dist.asar',
        archiveSHA256=archive_hash, scope='Static signed application distribution only', files=records)
    (output / 'CAPTURE.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return dict(version=manifest['version'], output=str(output), archiveSHA256=archive_hash, files=len(records))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=Path('/Applications/Claude.app'))
    parser.add_argument('--output', required=True, type=Path)
    arguments = parser.parse_args()
    print(json.dumps(capture(arguments.app, arguments.output), indent=2))
