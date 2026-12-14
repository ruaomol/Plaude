#!/bin/bash
# Internal packaging step. Hold the renderer lock until staging completes.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  printf '%s\n' 'Usage: Scripts/stage-app.sh <built-product-directory> [Plaude-Preview-<name>]' >&2
  exit 2
fi
BIN_DIR="$1"
STAGE_ROOT="$PWD/dist"
FRESH_PREVIEW=0
if [ "$#" -eq 2 ]; then
  # A side-by-side build is only safe in a fresh, simple directory name,
  # and never replaces or launches an existing bundle.
  [[ "$2" =~ ^Plaude-Preview-[A-Za-z0-9-]+$ ]] && [ ! -L "$STAGE_ROOT" ] || exit 2
  mkdir -p "$STAGE_ROOT"
  mkdir -m 700 "$STAGE_ROOT/$2"
  STAGE_ROOT="$STAGE_ROOT/$2"
  FRESH_PREVIEW=1
fi
APP_NAME="Plaude.app"
python3 -c 'import json; assert json.load(open("Resources/PublicEdition.json")) == {"edition":"public","version":1}'
PUBLIC_EDITION=1
require_stopped_app() {
  if [ "$FRESH_PREVIEW" -eq 1 ]; then
    [ ! -e "$STAGE_ROOT/$APP_NAME" ] && [ ! -L "$STAGE_ROOT/$APP_NAME" ]
    return
  fi
  if ps -axww -o comm= | grep -Fx "$STAGE_ROOT/$APP_NAME/Contents/MacOS/Plaude" >/dev/null; then
    printf '%s\n' 'Plaude is running. The Release build is ready; quit the app before replacing its bundle.' >&2
    exit 1
  fi
}
mkdir -p "$STAGE_ROOT"
require_stopped_app
python3 Scripts/check-agent-desktop-source.py
if [ "$PUBLIC_EDITION" -eq 1 ]; then
  for forbidden in .build/ChatSurface/creative .build/ChatSurface/prompts .build/ChatReference/prompt-library \
    Resources/CreativeLibrary Resources/PromptLibrary Resources/Reference/CreativeArt Resources/Reference/PromptLibrary Resources/RuntimeBridge/Vendor/Creative; do
    if [ -e "$forbidden" ]; then printf '%s\n' "Public preview unexpectedly contains $forbidden" >&2; exit 1; fi
  done
fi
STAGING="$(mktemp -d "$STAGE_ROOT/.plaude-build.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/$APP_NAME"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -R .build/ChatSurface "$APP/Contents/Resources/ChatSurface"
cp -R .build/ChatReference "$APP/Contents/Resources/ChatReference"
cp -R Resources/Assistant "$APP/Contents/Resources/Assistant"
python3 Scripts/verify-assistant.py "$APP/Contents/Resources/Assistant"
cp -R Resources/RuntimeBridge "$APP/Contents/Resources/RuntimeBridge"
if [ "$PUBLIC_EDITION" -eq 1 ]; then
  cp Resources/PublicEdition.json "$APP/Contents/Resources/"
  cp Resources/PublicEdition.json "$APP/Contents/Resources/RuntimeBridge/"
  if [ "${PLAUDE_BUNDLE_PI:-0}" = 1 ]; then
    python3 Scripts/prepare-public-pi.py --stage-to "$APP/Contents/Resources/PiCLI"
  fi
fi
mkdir -p "$APP/Contents/Resources/RuntimeBridge/Pots"
cp .build/Pots/worker.mjs .build/Pots/NOTICES.txt Resources/Reference/Pots/SOURCE.json "$APP/Contents/Resources/RuntimeBridge/Pots/"
HOST="$PWD/.build/PiriHost"
BRIDGE="$APP/Contents/Resources/RuntimeBridge"
if [ ! -x "$HOST/plaude-native-host" ] || [ ! -x "$HOST/NativeDesktopHelper" ]; then
  printf '%s\n' 'Build the bundled desktop host with python3 Scripts/prepare-piri-host.py before staging.' >&2
  exit 1
fi
cp "$HOST/plaude-native-host" "$HOST/NativeDesktopHelper" "$BRIDGE/"
python3 - "$BRIDGE" <<'PIRIHASH'
from pathlib import Path
import hashlib,json,subprocess,sys
folder=Path(sys.argv[1])
# Keep the bundle write in the staging process. The helper only writes
# to a pipe, including when the staged executable lives inside Plaude.app.
catalog=subprocess.check_output([folder/"plaude-native-host", "--plaude-catalog"])
tools=json.loads(catalog)
(folder/"piri-native-tools.json").write_bytes(catalog)
names={"desktop_app","desktop_observe","desktop_action","local_files","ego_browser","media_playback"}
assert len(tools)==len(names) and {tool["name"] for tool in tools}==names
files=["plaude-native-host","NativeDesktopHelper","piri-native-tools.mjs","piri-native-tools.json"]
(folder/"piri-native.SOURCE.json").write_text(json.dumps({
    "source":"Runtime/PiriNative", "sha256":{name:hashlib.sha256((folder/name).read_bytes()).hexdigest() for name in files}
},sort_keys=True)+"\n")
PIRIHASH
case "$(uname -m)" in
  arm64) rm -rf "$APP/Contents/Resources/RuntimeBridge/AgentDesktop/x64" ;;
  x86_64) rm -rf "$APP/Contents/Resources/RuntimeBridge/AgentDesktop/arm64" ;;
  *) printf '%s\n' 'Unsupported agent-desktop build architecture' >&2; exit 1 ;;
esac
cp -R Resources/DesktopMods "$APP/Contents/Resources/DesktopMods"
cp Resources/Identity.md "$APP/Contents/Resources/Identity.md"
cp -R Resources/ThirdPartyNotices "$APP/Contents/Resources/ThirdPartyNotices"
cp Resources/InterfaceTranslations.json "$APP/Contents/Resources/InterfaceTranslations.json"
python3 Scripts/build-localizations.py "$APP/Contents/Resources"
cp -R Resources/Reference/Duet "$APP/Contents/Resources/Duet"
python3 Scripts/verify-dot-assets.py "$APP/Contents/Resources/Duet"
cp -R Resources/Illustrations "$APP/Contents/Resources/Illustrations"
cp -R Resources/Clawd "$APP/Contents/Resources/Clawd"
cp -R Resources/Companion "$APP/Contents/Resources/Companion"
cp -R Resources/CallStage "$APP/Contents/Resources/CallStage"
if [ "$PUBLIC_EDITION" -eq 0 ]; then
  python3 Scripts/import-call-stage-assets.py --stage-to "$APP/Contents/Resources/CallStage"
fi
for skin in IrohaUniform YukinoUniform YuiUniform; do
  skin_dir="$APP/Contents/Resources/ClawdSkins/$skin"
  mkdir -p "$skin_dir"
  cp Design/ClawdSkins/"$skin"/assets/clawd-*.svg "$skin_dir/"
done
python3 Scripts/verify-point-taken.py --resources "$APP/Contents/Resources"
node Scripts/check-bundled-renderer.mjs "$APP/Contents/Resources"
cp "$BIN_DIR/Plaude" "$APP/Contents/MacOS/Plaude"
if [ "$PUBLIC_EDITION" -eq 1 ] && [[ "$BIN_DIR" =~ /[Rr]elease$ ]]; then
  /usr/bin/strip -S -x "$APP/Contents/MacOS/Plaude"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ "$PUBLIC_EDITION" -eq 1 ]; then
  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier app.plaude.community' "$APP/Contents/Info.plist"
fi
bash Scripts/stamp-build.sh "$APP"
mkdir -p "$APP/Contents/Resources/Icons"
cp Resources/Icons/* "$APP/Contents/Resources/Icons/"
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
find "$APP/Contents/Resources" -type f \( -name '*.pyc' -o -name '*.pyo' \) -delete
find "$APP/Contents/Resources" -depth -type d -name __pycache__ -empty -delete
bash Scripts/stage-cuet-notification-sender.sh "$APP"
python3 Scripts/sign-app.py "$APP"
require_stopped_app
DESTINATION="$STAGE_ROOT/$APP_NAME"
if [ -d "$DESTINATION" ]; then mv "$DESTINATION" "$STAGING/Previous.app"; fi
if ! mv "$APP" "$DESTINATION"; then
  if [ -d "$STAGING/Previous.app" ]; then mv "$STAGING/Previous.app" "$DESTINATION"; fi
  exit 1
fi
if [ "$FRESH_PREVIEW" -eq 0 ] && [ -d "$DESTINATION/Contents/Helpers/Cuet.app" ]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DESTINATION/Contents/Helpers/Cuet.app" >/dev/null 2>&1 || true
fi
printf '%s\n' "$DESTINATION"
