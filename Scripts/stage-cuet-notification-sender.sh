#!/bin/bash
set -euo pipefail
app="$1"
sender="$app/Contents/Helpers/Cuet.app"
mkdir -p "$sender/Contents/MacOS" "$sender/Contents/Resources"
parent=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")
python3 - "$sender/Contents/Info.plist" "$parent" <<'PY'
import plistlib,sys
with open(sys.argv[1], 'wb') as f:
    plistlib.dump(dict(
        CFBundleIdentifier=sys.argv[2]+'.cuet-notifications',
        CFBundleName='Cuet', CFBundleDisplayName='Cuet',
        CFBundleExecutable='CuetNotificationSender', CFBundlePackageType='APPL',
        CFBundleIconFile='CuetNotificationWhite.icns',
        CFBundleVersion='5', CFBundleShortVersionString='1.0',
        LSMinimumSystemVersion='14.0', LSUIElement=True
    ), f)
PY
cp Resources/CuetNotificationWhite.icns "$sender/Contents/Resources/"
if [ -f Resources/PublicEdition.json ]; then
  swiftc -O -gnone -file-prefix-map "$PWD=/Plaude" -target "$(uname -m)-apple-macos14.0" Runtime/CuetNotifications/main.swift -o "$sender/Contents/MacOS/CuetNotificationSender"
  /usr/bin/strip -S -x "$sender/Contents/MacOS/CuetNotificationSender"
else
  swiftc -O -target "$(uname -m)-apple-macos14.0" Runtime/CuetNotifications/main.swift -o "$sender/Contents/MacOS/CuetNotificationSender"
fi
