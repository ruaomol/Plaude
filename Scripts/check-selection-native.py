#!/usr/bin/env python3
"""Exercise production native quote state and the WK selection UI, using isolated fixtures."""
from pathlib import Path
import platform
import subprocess
import sys
from plaude_probe_link import plaude_probe_dependencies

root = Path(__file__).resolve().parents[1]
def run(args):
    result = subprocess.run([str(arg) for arg in args], cwd=root)
    if result.returncode:
        raise SystemExit(result.returncode)

run(["swift", "build", "-c", "debug"])
products = Path(subprocess.check_output(["swift", "build", "-c", "debug", "--show-bin-path"], cwd=root, text=True).strip())
modules = list((root / ".build").glob("**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule"))
assert len(modules) == 1
objects = [p for p in modules[0].parent.glob("*.o") if p.name != "PlaudeApp.o" and (root / "Sources/Plaude" / (p.stem + ".swift")).is_file()]
output = root / ".build/selection-composer-checks"
run(["swiftc", "-parse-as-library", "-target", platform.machine()+"-apple-macos14.0", "-I", modules[0].parent, "-I", products,
     root / "Tests/SelectionComposerChecks/main.swift", *objects, *plaude_probe_dependencies(products), "-o", output])
run([sys.executable, root / 'Scripts/with-renderer-build-lock.py', '--shared', '--', output])
output = root / ".build/selection-surface-checks"
run(["swiftc", "-I", products, products / "PiKit.o", root / "Sources/Plaude/SelectionAssistant.swift",
     root / "Tests/SelectionSurfaceChecks/main.swift", "-o", output])
run([sys.executable, root / 'Scripts/with-renderer-build-lock.py', '--shared', '--', output, *sys.argv[1:]])
