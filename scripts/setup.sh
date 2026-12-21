#!/usr/bin/env bash
# Fetch the pinned NimUI checkout plus its Pixie dependencies.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEPS="$ROOT/.deps"
NIMUI="$DEPS/nimui"
NIMUI_URL="https://github.com/ghazalialshafi/nimui.git"
NIMUI_COMMIT="c0a20d3077f3c8a3f8e3f71e35a403f9a453d6c1"

if ! command -v nim >/dev/null 2>&1; then
  echo "error: Nim is required (>= 2.2). Install it first." >&2
  exit 1
fi

mkdir -p "$DEPS"

if [ ! -d "$NIMUI/.git" ]; then
  echo "==> fetching NimUI"
  rm -rf "$NIMUI"
  mkdir -p "$NIMUI"
  git -C "$NIMUI" init -q
  git -C "$NIMUI" remote add origin "$NIMUI_URL"
fi

if ! git -C "$NIMUI" cat-file -e "$NIMUI_COMMIT^{commit}" 2>/dev/null; then
  echo "==> fetching NimUI commit ${NIMUI_COMMIT:0:8}"
  git -C "$NIMUI" fetch -q --depth 1 origin "$NIMUI_COMMIT"
fi

# .deps/nimui is a managed dependency: reset tracked files to the pinned commit.
# Untracked Pixie deps/ are left untouched. All lifecycle fixes Tabora used to
# carry as local patches are included in c0a20d3, so no patches are applied.
echo "==> pinning NimUI to ${NIMUI_COMMIT:0:8}"
git -C "$NIMUI" checkout -q --force "$NIMUI_COMMIT"
git -C "$NIMUI" reset -q --hard "$NIMUI_COMMIT"

echo "==> fetching Pixie stack"
"$NIMUI/tools/setup_deps.sh"

echo
echo "Dependencies are ready."
echo "SDL3 is a system dependency:"
echo "  macOS:  brew install sdl3      (run with DYLD_LIBRARY_PATH=/opt/homebrew/lib)"
echo "  Linux:  install the SDL3 development package from your distribution"
echo "  Windows: place SDL3.dll and sqlite3.dll where the loader can find them"
