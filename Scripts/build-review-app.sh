#!/bin/bash
set -euo pipefail
# Compatibility entry point: there is now exactly one application bundle.
exec "$(dirname "$0")/build-app.sh" "$@"
