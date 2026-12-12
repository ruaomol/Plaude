#!/usr/bin/env python3
"""Exercise the actual native companion with synthetic in-memory sessions."""
from pathlib import Path
import platform, subprocess, os
from plaude_probe_link import plaude_probe_dependencies

root = Path(__file__).resolve().parents[1]
subprocess.run(["swift", "build", "-c", "debug"], cwd=root, check=True)
products = Path(subprocess.check_output(["swift", "build", "-c", "debug", "--show-bin-path"], cwd=root, text=True).strip())
modules = list((root / ".build").glob("**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule"))
assert len(modules) == 1
objects = [str(p) for p in modules[0].parent.glob("*.o") if p.name != "PlaudeApp.o" and (root/"Sources/Plaude"/(p.stem+".swift")).exists()]
output = root / ".build" / "clawd-performance-checks"
subprocess.run(["swiftc", "-parse-as-library", "-target", platform.machine()+"-apple-macos14.0", "-I", str(modules[0].parent), "-I", str(products), str(root/"Tests/ClawdNativeChecks/Performance.swift"), *objects, *plaude_probe_dependencies(products), "-o", str(output)], cwd=root, check=True)
env = dict(os.environ, PLAUDE_CLAWD_SILENT_TESTS="1")
subprocess.run([str(output)], cwd=root, env=env, check=True)
