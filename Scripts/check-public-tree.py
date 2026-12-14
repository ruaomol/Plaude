#!/usr/bin/env python3
"""Offline source hygiene checks. Never print file contents."""
from pathlib import Path
import os
import re
import sys
import plistlib
import json
from urllib.parse import unquote

root = Path(__file__).resolve().parents[1]
errors = set()
def problem(path, why):
    errors.add(f'{path.relative_to(root)} ({why})')

skip = {'.git', '.build', '.swiftpm', '__pycache__', 'node_modules', 'dist', 'Artifacts'}
private = {'auth.json', 'models.json', 'call-model.json', 'keychain-password',
           'models-store.json', 'identity.p12', 'local.properties'}
suffixes = {'.pem', '.key', '.pfx', '.p12', '.keychain', '.keychain-db', '.jks', '.keystore', '.dmg'}
# The public edition keeps native conversation audio but not the legacy
# character packs, their private synthesis pipeline, or their stage UI.
retired_folders = {'CallStage', 'ClawdSkins'}
retired_files = {
    'ClawdCallStageWeb.swift', 'CompanionCallCharacter.swift',
    'CompanionCharacterSpeech.swift', 'import-call-stage-assets.py',
    'prepare-companion-coreml.sh', 'check-companion-coreml.py',
}
def check_retired(path):
    if path.name in retired_files or (path.is_file() and retired_folders.intersection(path.relative_to(root).parts[:-1])):
        problem(path, 'retired call character asset or source')
checked = 0
for directory, folders, files in os.walk(root):
    directory = Path(directory)
    folders[:] = [f for f in folders if f not in skip]
    for name in folders + files:
        path = directory / name
        check_retired(path)
        if path.is_symlink():
            problem(path, 'check symlink')
        elif path.is_file():
            checked += 1
            if path.relative_to(root).parts[:2] in {
                    ("Design", "Horizon"), ("Design", "Eastbound"), ("Web", "WebsiteSource")}:
                problem(path, 'exclude production work files')
            if name in private or path.suffix.lower() in suffixes or (
                    name.startswith('.env') and name not in {'.env.example', '.env.sample'}):
                problem(path, 'exclude local data')
            if path.suffix in {'.md', '.swift', '.sh', '.py', '.mjs', '.json', '.jsx', '.txt'}:
                data = path.read_bytes()
                if re.search(rb'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|\bsk-(?:proj-)?[A-Za-z0-9_-]{40,}', data):
                    problem(path, 'review possible credential')
            if path.name == 'agent-desktop' and os.fsencode(Path.home()) in path.read_bytes():
                problem(path, 'local path in native tool')
if '--bundle' in sys.argv:
    app = root/'dist/Plaude.app/Contents'
    info = plistlib.loads((app/'Info.plist').read_bytes())
    if info.get('CFBundleIdentifier') != 'app.plaude.community' or info.get('CFBundleDisplayName') != 'Plaude':
        problem(app, 'unexpected bundle identity')
    for path in app.rglob('*'):
        check_retired(path)
        if path.is_file():
            if path.name in private or path.suffix in suffixes:
                problem(path, 'local data in bundle')
            if path.suffix == '.map' and 'ChatSurface' in path.parts:
                problem(path, 'debug source map')
            b = path.read_bytes()
            if os.fsencode(Path.home()) in b or os.fsencode(root) in b:
                problem(path, 'builder path in bundle')
docs = [*root.glob('*.md'), *(root/'docs').glob('*.md')]
for doc in docs:
    body = doc.read_text()
    links = re.findall(r'\]\(([^)\n]+)\)', body)
    links += re.findall(r'<(?:img|a)\b[^>]*?\b(?:href|src)=["\x27]([^"\x27]+)', body)
    for link in links:
        if '://' in link or link.startswith('#'):
            continue
        target = (doc.parent/unquote(link.split('#')[0])).resolve()
        if not target.is_relative_to(root) or not target.exists():
            problem(doc, 'check link ' + link)
if json.loads((root/'Resources/PublicEdition.json').read_bytes()) != {'edition': 'public', 'version': 1}:
    problem(root/'Resources/PublicEdition.json', 'check edition')
if errors:
    sys.exit('\n'.join(sorted(errors)))
print(f'PASS: {checked} source files, {len(docs)} guides, edition marker and local links')
