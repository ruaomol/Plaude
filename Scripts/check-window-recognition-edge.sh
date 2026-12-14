#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=Tests/WindowRecognitionFeedback/main.swift
artifacts="${1:-Artifacts/window-recognition-edge}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -parse-as-library Sources/PiriAssistant/Reused/DesktopWindowFeedback.swift "$fixture" -o "$scratch/cuet"
"$scratch/cuet" "$artifacts/cuet"
swiftc -parse-as-library Runtime/PiriNative/Sources/DesktopWindowFeedback.swift "$fixture" -o "$scratch/host"
"$scratch/host" "$artifacts/host"
for frame in opening crossing settled action reduced; do
    cmp "$artifacts/cuet/$frame.png" "$artifacts/host/$frame.png"
done
