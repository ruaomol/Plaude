#!/usr/bin/env python3
"""Read selected design facts from an official local Claude bundle; never requires login.

This records small token values and asset hashes, not proprietary application sources.
"""
import hashlib
import json
from pathlib import Path
import plistlib
import re
import struct
import sys

app = Path(sys.argv[1] if len(sys.argv) > 1 else Path.home() / "Applications/Claude.app")
with (app / "Contents/Info.plist").open("rb") as fp:
    version = plistlib.load(fp)["CFBundleShortVersionString"]
archive = app / "Contents/Resources/app.asar"
with archive.open("rb") as fp:
    header = struct.unpack("<4I", fp.read(16))
    tree = json.loads(fp.read(header[3]))
    offset = 8 + header[1]
    def walk(node, path=""):
        for name, value in node.get("files", {}).items():
            item = f"{path}/{name}".lstrip("/")
            if "files" in value:
                yield from walk(value, item)
            else:
                yield item, value
    candidates = [(name, data) for name, data in walk(tree)
                  if "main_window/assets/MainWindowPage-" in name and name.endswith(".css")]
    if len(candidates) != 1:
        raise SystemExit("Main window stylesheet changed; inspect the new package before updating selectors.")
    name, entry = candidates[0]
    fp.seek(offset + int(entry["offset"]))
    raw = fp.read(entry["size"])
css = raw.decode("utf-8")
keys = ["cds-gray-0", "cds-gray-10", "cds-gray-20", "cds-gray-100", "cds-gray-800",
        "cds-gray-850", "cds-gray-900", "cds-surface-0", "cds-surface-1", "cds-surface-2",
        "cds-surface-3", "cds-radius-composer", "cds-ring-hairline", "cds-text-primary"]
tokens = {key: list(dict.fromkeys(re.findall(r"--" + re.escape(key) + r":([^;}]+)", css))) for key in keys}
print(json.dumps({"version": version, "asset": name, "sha256": hashlib.sha256(raw).hexdigest(),
                  "tokens": tokens, "scope": "Local static CSS only; authenticated UI and rollout variants unverified."}, indent=2))
