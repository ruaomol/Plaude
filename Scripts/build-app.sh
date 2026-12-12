#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION="${1:-release}"
if [[ $# -gt 1 || ( "$CONFIGURATION" != release && "$CONFIGURATION" != debug ) ]]; then
  printf '%s\n' 'Usage: Scripts/build-app.sh [release|debug]' >&2
  exit 2
fi
if [ -f Resources/PublicEdition.json ] && [ "${PLAUDE_BUNDLE_PI:-0}" = 1 ]; then
  python3 Scripts/prepare-public-pi.py
fi
python3 Scripts/prepare-piri-host.py
python3 Scripts/verify-persona.py
python3 Scripts/build-persona.py --check
python3 Scripts/check-interface-localizations.py
python3 Scripts/verify-clawd-assets.py
python3 Scripts/verify-clawd-performance.py
python3 Scripts/verify-eidolon.py
python3 Scripts/verify-orb-cordis.py
python3 Scripts/verify-point-taken.py
python3 Scripts/verify-coopanion.py
python3 Scripts/verify-desktop-feedback-sources.py
python3 Scripts/verify-memewiki.py
python3 Scripts/check-clawd-screen-motion.py --assets-only
python3 Scripts/build-clawd-side-assets.py --check
if [ -f Resources/AppIcon-source.png ] && python3 -c 'import PIL' >/dev/null 2>&1; then
  python3 Scripts/build-app-icon.py
  swift Scripts/make-icon.swift "$PWD/Resources"
  iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
fi
if [ ! -d Web/ChatSurface/node_modules ]; then npm ci --prefix Web/ChatSurface --no-audit --no-fund; fi
if [ ! -d Runtime/Pots/node_modules ]; then npm ci --prefix Runtime/Pots --ignore-scripts --no-audit --no-fund; fi
if [ -f Resources/PublicEdition.json ] && [ "$CONFIGURATION" = release ]; then
  # The app resolves its inputs from Bundle.main. Do not embed the build machine's paths.
  swift build -c "$CONFIGURATION" -Xswiftc -file-prefix-map -Xswiftc "$PWD=/Plaude" -Xswiftc -gnone
else
  swift build -c "$CONFIGURATION"
fi
BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
# Generate the renderer immediately before staging. Shared native checks can
# rebuild the reference cache while a long Swift build is running.
npm run --prefix Web/ChatSurface build
python3 Scripts/with-renderer-build-lock.py -- bash Scripts/stage-app.sh "$BIN_DIR"
