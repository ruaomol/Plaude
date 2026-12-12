#!/usr/bin/env python3
"""Exercise the production quick-entry panel with in-memory conversations."""
import sys
from pathlib import Path
import platform
import subprocess
from plaude_probe_link import plaude_probe_dependencies

root = Path(__file__).resolve().parents[1]
subprocess.run(['swift', 'build', '-c', 'debug'], cwd=root, check=True)
products = Path(subprocess.check_output(['swift', 'build', '-c', 'debug', '--show-bin-path'], cwd=root, text=True).strip())
modules = list((root / '.build').glob('**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule'))
assert len(modules) == 1, 'Expected one debug application module'
objects = [str(p) for p in modules[0].parent.glob('*.o') if p.name != 'PlaudeApp.o' and (root/'Sources/Plaude'/(p.stem+'.swift')).exists()]
output = root / '.build/quick-entry-checks'
subprocess.run(['swiftc', '-parse-as-library', '-target', platform.machine() + '-apple-macos14.0', '-I', str(modules[0].parent), '-I', str(products), str(root / ('Tests/ClawdNativeChecks/' + (sys.argv[1] if len(sys.argv) > 1 else 'QuickEntry.swift'))), *objects, *plaude_probe_dependencies(products), '-o', str(output)], cwd=root, check=True)
if '--compile-only' not in sys.argv[2:]:
    subprocess.run([str(output), *sys.argv[2:]], cwd=root, check=True)
