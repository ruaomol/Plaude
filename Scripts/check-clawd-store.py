#!/usr/bin/env python3
"""Link a native integration probe against the real debug application objects."""
from pathlib import Path
import platform
import subprocess
from plaude_probe_link import plaude_probe_dependencies

root = Path(__file__).resolve().parents[1]
subprocess.run(["swift", "build", "-c", "debug"], cwd=root, check=True)
products = Path(subprocess.check_output(["swift", "build", "-c", "debug", "--show-bin-path"], cwd=root, text=True).strip())
modules = list((root / ".build").glob("**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule"))
assert len(modules) == 1, "Expected one macOS debug module"
objects = [str(p) for p in modules[0].parent.glob("*.o") if p.name != "PlaudeApp.o"]
assert len(objects) > 50
output = root / ".build" / "clawd-store-checks"
subprocess.run(["swiftc", "-parse-as-library", "-target", platform.machine() + "-apple-macos14.0", "-I", str(modules[0].parent), "-I", str(products), str(root / "Tests/ClawdNativeChecks/StoreAndDock.swift"), *objects, *plaude_probe_dependencies(products), "-o", str(output)], cwd=root, check=True)
subprocess.run([str(output)], cwd=root, check=True)
