#!/bin/bash
set -euo pipefail
# Source revision of the packaged application, visible in Settings.
APP="$1"
sources=(Sources/Plaude/*.swift Sources/PiKit/*.swift Resources/Info.plist
  Runtime/PiriNative/{Helper,Host,Sources}/*.swift
  Resources/RuntimeBridge/piri-native-tools.mjs Resources/RuntimeBridge/plaude-policy.mjs)
if [ -f Resources/RuntimeBridge/plaude-bot-voice.mjs ]; then sources+=(Resources/RuntimeBridge/plaude-bot-voice.mjs); fi
REVISION="$(shasum -a 256 "${sources[@]}" | shasum -a 256 | cut -c1-12)"
/usr/libexec/PlistBuddy -c "Add :PlaudeBuildRevision string $REVISION" "$APP/Contents/Info.plist"
