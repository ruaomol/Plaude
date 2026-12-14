"""Check the two untouched Piri execution inputs and their Plaude host."""
from pathlib import Path
import hashlib
import json
import sys

root = Path(__file__).resolve().parents[1]
source = root / "Resources/Assistant"
assets = Path(sys.argv[1]) if len(sys.argv) > 1 else source
manifest = (source / "SOURCE.json").read_bytes()
assert (assets / "SOURCE.json").read_bytes() == manifest
pinned = json.loads(manifest)["originalSHA256"]
for name in ["Pi/native-tools.mjs", "Pi/Skills/ego-browser/SKILL.md"]:
    assert hashlib.sha256((assets / name).read_bytes()).hexdigest() == pinned["Resources/" + name], name
assistant = root / "Sources/PiriAssistant"
for name in ["UI/SiriOrb.swift", "UI/PiriReplyCardViews.swift", "Core/PiriController.swift",
             "Desktop/DesktopToolbox.swift", "Core/PiriAppleMusic.swift"]:
    assert name in pinned and (assistant / name).is_file(), name
host = (assistant / "PlaudeAssistant.swift").read_text()
for symbol in ["PiriController(", "PiriPanelController(", "PiriSelectionGestures(", "executeWindowChatTool(", "reveal?(channel)", "PlaudeMemory.shared.load"]:
    assert symbol in host, symbol
assert (assets / "Cuet.md").read_bytes() == (source / "Cuet.md").read_bytes()
assert "Cuet" in (assets / "Cuet.md").read_text()
assert "callRecordCards(" in (root / "Sources/Plaude/DotCallHistoryView.swift").read_text()
assert "ClawdInputFocusOwner" in (root / "Sources/Plaude/ClawdCallWindow.swift").read_text()
print("PASS: Piri native tools, browser skill, assistant controller, memory and Duet")
