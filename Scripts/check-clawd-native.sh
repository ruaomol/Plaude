#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BIN_DIR="$(swift build -c debug --show-bin-path)"
CHECK_BINARY="$(mktemp "$PWD/.build/clawd-native-checks.XXXXXX")"
trap 'rm -f "$CHECK_BINARY"' EXIT
swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" -I "$BIN_DIR" \
  Sources/Plaude/DesktopClawdArtwork.swift Sources/Plaude/ClawdExpressionScript.swift Sources/Plaude/DesktopClawdInteraction.swift \
  Sources/Plaude/ComposerTextView.swift Tests/ClawdNativeChecks/main.swift \
  Sources/Plaude/InterfaceLanguage.swift \
  "$BIN_DIR/PiKit.o" -o "$CHECK_BINARY"
"$CHECK_BINARY"
