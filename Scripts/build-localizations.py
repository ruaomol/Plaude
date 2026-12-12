#!/usr/bin/env python3
"""Build native SwiftUI/AppKit catalogs from the shared web/native dictionary."""
import json
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
messages = json.loads((root / "Resources/InterfaceTranslations.json").read_text())
destination = Path(sys.argv[1])
keys = sorted(set().union(*(set(values) for values in messages.values())))
for locale, folder in [("zh-CN", "zh-Hans"), ("en-US", "en"), ("ja-JP", "ja")]:
    output = destination / (folder + ".lproj")
    output.mkdir(parents=True, exist_ok=True)
    pairs = [(key, messages.get(locale, {}).get(key, key)) for key in keys]
    # JSON string escaping is compatible with UTF-8 .strings values.
    contents = "/* Generated from InterfaceTranslations.json. */\n" + "\n".join(
        json.dumps(key, ensure_ascii=False) + " = " + json.dumps(value, ensure_ascii=False) + ";"
        for key, value in pairs
    ) + "\n"
    (output / "Localizable.strings").write_text(contents)
