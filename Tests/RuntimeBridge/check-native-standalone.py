#!/usr/bin/env python3
"""Compile the shipped Swift sources with no neighboring checkout or installed Piri."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix="plaude-standalone-") as temp:
    isolated = Path(temp)
    build = isolated / "Scripts/prepare-piri-host.py"
    build.parent.mkdir()
    shutil.copy2(root / "Scripts" / build.name, build)
    for path in ("Runtime/PiriNative", "Resources/RuntimeBridge/AgentDesktop"):
        assert not any(f.is_symlink() for f in (root / path).rglob("*")), path
        shutil.copytree(root / path, isolated / path)
    subprocess.run(["python3", build], cwd=isolated, check=True)
    out = isolated / ".build/PiriHost"
    for binary in ("plaude-native-host", "NativeDesktopHelper"):
        build_info = subprocess.check_output(["xcrun", "vtool", "-show-build", out / binary], text=True)
        assert "minos 14.0" in build_info, build_info
        deps = subprocess.check_output(["otool", "-L", out / binary], text=True).splitlines()[1:]
        assert not any("Piri" in line or "claudex" in line for line in deps), deps
    catalog = json.loads((out / "piri-native-tools.json").read_text())
    props = {tool["name"]: tool["parameters"]["properties"] for tool in catalog}
    assert {"open", "quit", "move", "list_windows"} <= set(props["desktop_app"]["action"]["enum"])
    assert {"type", "click", "scroll", "drag", "press", "set_text", "key"} <= set(props["desktop_action"]["kind"]["enum"])
    assert {"fill", "press", "click", "close", "snapshot", "resume", "hand_off"} <= set(props["ego_browser"]["action"]["enum"])
    assert "trash" not in props["local_files"]["action"]["enum"]
    print("PASS: isolated native host, helper, linked libraries and all six tool schemas")
