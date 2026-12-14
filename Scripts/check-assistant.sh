#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
swift build --target PiriAssistant
bin="$(swift build --show-bin-path)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.plaude.checks</string></dict></plist>
PLIST
swiftc -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$tmp/info.plist" -parse-as-library -target "$(uname -m)-apple-macos14.0" -I "$bin" \
  -Xcc "-fmodule-map-file=$bin/../../Intermediates.noindex/GeneratedModuleMaps/PlaudeAudioTap.modulemap" \
  -framework AVFAudio "$bin/PlaudeAudioTap.o" "$bin/PiKit.o" "$bin/PiriAssistant.o" \
  Tests/AssistantChecks/main.swift Tests/AssistantChecks/SystemNowPlayingTransport.swift Tests/AssistantChecks/NativeFiles.swift Tests/AssistantChecks/CuetLocalReminders.swift -o "$tmp/check"
mkdir -p "${1:-$tmp}"
HOME="$tmp" CFFIXED_USER_HOME="$tmp" "$tmp/check" "${1:-$tmp}"
if [[ -f Resources/PublicEdition.json ]]; then
    cli="${PLAUDE_PI_EXECUTABLE:-$PWD/.build/PublicPi/bin/pi}"
else
    cli="${PLAUDE_PI_EXECUTABLE:-$HOME/Library/Application Support/Plaude/Runtime/bin/pi}"
fi
if [[ -x "$cli" ]]; then
    swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" -I "$bin" \
      -Xcc "-fmodule-map-file=$bin/../../Intermediates.noindex/GeneratedModuleMaps/PlaudeAudioTap.modulemap" \
      -framework AVFAudio "$bin/PlaudeAudioTap.o" "$bin/PiKit.o" "$bin/PiriAssistant.o" \
      Tests/AssistantChecks/Integration.swift -o "$tmp/integration"
    python3 Tests/AssistantChecks/fixture.py "$tmp/integration" "$cli"
else
    printf 'SKIP Pi CLI integration (set PLAUDE_PI_EXECUTABLE)\n'
fi

if [[ -n "${CUET_SPEECH_FIXTURE:-}" ]]; then
    swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" -I "$bin" \
      -Xcc "-fmodule-map-file=$bin/../../Intermediates.noindex/GeneratedModuleMaps/PlaudeAudioTap.modulemap" \
      -framework AVFAudio "$bin/PlaudeAudioTap.o" "$bin/PiKit.o" "$bin/PiriAssistant.o" \
      Tests/AssistantChecks/Speech.swift -o "$tmp/speech"
    HOME="$tmp" CFFIXED_USER_HOME="$tmp" "$tmp/speech" "$CUET_SPEECH_FIXTURE"
fi

if [[ "${CUET_LIVE_EDITOR_FIXTURE:-0}" == 1 ]]; then
    fixture="$tmp/CuetEditFixture.app"
    mkdir -p "$fixture/Contents/MacOS" "$fixture/Contents/Resources/RuntimeBridge"
    ln -s "$PWD/Resources/RuntimeBridge/AgentDesktop" "$fixture/Contents/Resources/RuntimeBridge/AgentDesktop"
    cat >"$fixture/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.plaude.editfixture</string><key>CFBundleExecutable</key><string>EditCheck</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
    swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" -I "$bin" \
      -Xcc "-fmodule-map-file=$bin/../../Intermediates.noindex/GeneratedModuleMaps/PlaudeAudioTap.modulemap" \
      -framework AVFAudio "$bin/PlaudeAudioTap.o" "$bin/PiKit.o" "$bin/PiriAssistant.o" \
      Tests/AssistantChecks/LiveEditor.swift -o "$fixture/Contents/MacOS/EditCheck"
    "$fixture/Contents/MacOS/EditCheck"
fi
