#!/usr/bin/env python3
"""Verify integration state/transactions with isolated, deterministic RPC fixtures."""
from pathlib import Path
import platform
import subprocess
import uuid
from plaude_probe_link import plaude_probe_dependencies

root = Path(__file__).resolve().parents[1]

def run(arguments):
    subprocess.run([str(item) for item in arguments], cwd=root, check=True)

run(['swift', 'build', '-c', 'debug', '--product', 'Plaude'])
products = Path(subprocess.check_output(['swift', 'build', '-c', 'debug', '--show-bin-path'], cwd=root, text=True).strip())
modules = list((root / '.build').glob('**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule'))
assert len(modules) == 1
objects = [item for item in modules[0].parent.glob('*.o')
           if item.name != 'PlaudeApp.o' and (root / 'Sources/Plaude' / (item.stem + '.swift')).is_file()]
output = root / '.build' / ('customization-integrations-' + uuid.uuid4().hex)
try:
    run(['swiftc', '-parse-as-library', '-target', platform.machine() + '-apple-macos14.0',
         '-I', modules[0].parent, '-I', products, root / 'Tests/CustomizationIntegrationChecks/main.swift',
         *objects, *plaude_probe_dependencies(products), '-o', output])
    run([output])
finally:
    output.unlink(missing_ok=True)
