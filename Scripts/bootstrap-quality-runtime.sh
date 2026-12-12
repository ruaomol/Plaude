#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
QUALITY_ROOT="$HOME/Library/Application Support/Plaude/Runtime/quality"
RUNTIME_ROOT="$HOME/Library/Application Support/Plaude/Runtime"
UV_TOOL="$(command -v uv)"
umask 077
mkdir -p "$QUALITY_ROOT" "$RUNTIME_ROOT/bin"
if [ ! -d "$QUALITY_ROOT/venv" ]; then "$UV_TOOL" venv --python "$RUNTIME_ROOT/venv/bin/python" "$QUALITY_ROOT/venv"; fi
if [ ! -f Resources/quality-requirements.lock ]; then
  "$UV_TOOL" pip compile Resources/quality-requirements.in --python "$QUALITY_ROOT/venv/bin/python" --generate-hashes -o Resources/quality-requirements.lock
fi
"$UV_TOOL" pip sync --python "$QUALITY_ROOT/venv/bin/python" Resources/quality-requirements.lock
cp Resources/RuntimeBridge/quality.py "$QUALITY_ROOT/quality.py"
"$QUALITY_ROOT/venv/bin/python" - "$RUNTIME_ROOT" "$QUALITY_ROOT" <<'PY'
from pathlib import Path
import sys
r, q = map(Path, sys.argv[1:])
candidates = sorted((r / 'pi-home/tools').glob('chromium-*/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing'))
if candidates:
    (q / 'chromium.path').write_text(str(candidates[-1]))
PY
if [ ! -f "$QUALITY_ROOT/chromium.path" ]; then
  PLAYWRIGHT_BROWSERS_PATH="$QUALITY_ROOT/browsers" "$QUALITY_ROOT/venv/bin/python" -m playwright install chromium
fi
# LibreOffice stays inside the independent runtime. Source + hash come from
# the official release mirror manifest; never alter /Applications or Gatekeeper.
if [ "$(uname -s)-$(uname -m)" = "Darwin-arm64" ] && [ ! -x "$QUALITY_ROOT/LibreOffice.app/Contents/MacOS/soffice" ]; then
  OFFICE_IMAGE="$QUALITY_ROOT/LibreOffice_26.8.1_MacOS_aarch64.dmg"
  if [ ! -f "$OFFICE_IMAGE" ]; then
    "$QUALITY_ROOT/venv/bin/python" Scripts/download-office.py "$OFFICE_IMAGE"
  fi
  IMAGE_HASH="$(shasum -a 256 "$OFFICE_IMAGE" | cut -d ' ' -f 1)"
  if [ "$IMAGE_HASH" != 'ca074e0b13571efb30a31fc531c5f95e997030637325e5d5de92d67aefdf0dfc' ]; then printf '%s\n' 'LibreOffice SHA256 mismatch' >&2; exit 1; fi
  OFFICE_MOUNT="$(mktemp -d "$QUALITY_ROOT/.office-mount.XXXXXX")"
  trap 'hdiutil detach "$OFFICE_MOUNT" >/dev/null 2>&1 || true; rmdir "$OFFICE_MOUNT" 2>/dev/null || true' EXIT
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$OFFICE_MOUNT" "$OFFICE_IMAGE"
  ditto "$OFFICE_MOUNT/LibreOffice.app" "$QUALITY_ROOT/LibreOffice.app"
  codesign --verify --deep --strict "$QUALITY_ROOT/LibreOffice.app"
  hdiutil detach -quiet "$OFFICE_MOUNT"; rmdir "$OFFICE_MOUNT"; trap - EXIT
fi
cat > "$RUNTIME_ROOT/bin/plaude-quality" <<'SH'
#!/bin/bash
set -euo pipefail
QUALITY_ROOT="$(cd "$(dirname "$0")/../quality" && pwd -P)"
export PLAYWRIGHT_BROWSERS_PATH="$QUALITY_ROOT/browsers"
exec "$QUALITY_ROOT/venv/bin/python" "$QUALITY_ROOT/quality.py" "$@"
SH
chmod 700 "$RUNTIME_ROOT/bin/plaude-quality"
"$RUNTIME_ROOT/bin/plaude-quality" --capabilities > "$QUALITY_ROOT/capabilities.json"
cat "$QUALITY_ROOT/capabilities.json"
