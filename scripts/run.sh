#!/usr/bin/env bash
# Run the staged Tabora binary with the platform SDL3 library path.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/build/tabora"

if [ ! -x "$BIN" ]; then
  echo "Tabora is not built. Run scripts/build.sh first." >&2
  exit 1
fi

case "$(uname -s)" in
  Darwin)
    export DYLD_LIBRARY_PATH="${SDL_LIB:-/opt/homebrew/lib}:${DYLD_LIBRARY_PATH:-}"
    ;;
  Linux)
    if [ -n "${SDL_LIB:-}" ]; then
      export LD_LIBRARY_PATH="$SDL_LIB:${LD_LIBRARY_PATH:-}"
    fi
    ;;
esac

exec "$BIN" "$@"
