#!/bin/bash
# Provision Core ML's Python tooling outside both Plaude and the voice venv.
set -euo pipefail

voice_root="${PLAUDE_CALL_VOICE_ROOT:-$HOME/AmadeusYukino/voice}"
voice_python="$voice_root/.venv-s2s/bin/python"
coreml_root="$HOME/Library/Application Support/Plaude/VoiceCoreML"
if [ ! -x "$voice_python" ]; then
  printf '%s\n' "Cannot find the voice Python at $voice_python" >&2
  exit 1
fi
if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != "--offline" ]; }; then
  printf '%s\n' 'Usage: Scripts/prepare-companion-coreml.sh [--offline]' >&2
  exit 2
fi
mkdir -p -m 700 "$coreml_root"
if [ -d "$coreml_root/python-9" ]; then
  printf '%s\n' "$coreml_root/python-9"
  exit 0
fi
stage="$(mktemp -d "$coreml_root/.python-9.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
uv pip install "$@" --python "$voice_python" --target "$stage" --no-deps \
  'coremltools==9.0' 'cattrs==26.2.1' 'attrs==26.1.0' 'pyaml==26.7.0' 'PyYAML==6.0.3' 'typing_extensions==4.16.0'
PYTHONPATH="$stage" PYTHONDONTWRITEBYTECODE=1 "$voice_python" -c 'import coremltools; assert coremltools.__version__ == "9.0"'
"$voice_python" - "$stage" "$coreml_root/python-9" <<'PY'
import errno
import os
import sys

try:
    os.rename(sys.argv[1], sys.argv[2])
except OSError as error:
    if error.errno not in (errno.EEXIST, errno.ENOTEMPTY):
        raise
PY
printf '%s\n' "$coreml_root/python-9"
