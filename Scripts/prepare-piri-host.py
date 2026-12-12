#!/usr/bin/env python3
"""Build the in-tree native host and derive Pi's schema from the compiled tools."""
import argparse
import json
import platform
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
native = root / "Runtime/PiriNative"
sources = sorted((native / "Sources").glob("*.swift")) + sorted((native / "Host").glob("*.swift"))
helper = native / "Helper/main.swift"
out = root / ".build/PiriHost"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--check", action="store_true", help="type check without installing binaries")
args = parser.parse_args()
# Match Package.swift. Otherwise swiftc uses the build machine's OS as the minimum.
swiftc = ["swiftc", "-target", f"{platform.machine()}-apple-macosx14.0",
          "-swift-version", "5", "-parse-as-library", "-j", "3"]
if args.check:
    for files in ([helper], sources):
        subprocess.run([*swiftc, "-typecheck", *files], check=True)
else:
    out.mkdir(parents=True, exist_ok=True)
    subprocess.run([*swiftc, "-O", helper, "-o", out / "NativeDesktopHelper"], check=True)
    host = out / "plaude-native-host"
    subprocess.run([*swiftc, "-O", *sources, "-o", host], check=True)
    runtime = out / "AgentDesktop"
    original = (root / "Resources/RuntimeBridge/AgentDesktop").resolve(strict=True)
    if runtime.is_symlink() and runtime.resolve() != original:
        runtime.unlink()
    if not runtime.exists():
        runtime.symlink_to(original, target_is_directory=True)
    result = subprocess.check_output([host, "--plaude-catalog"])
    tools = json.loads(result)
    names = {"desktop_app", "desktop_observe", "desktop_action", "local_files", "ego_browser", "media_playback"}
    if {tool["name"] for tool in tools} != names or len(tools) != len(names):
        raise SystemExit("Unexpected native tool catalog")
    (out / "piri-native-tools.json").write_bytes(result)
