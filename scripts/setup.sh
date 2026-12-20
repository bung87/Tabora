#!/usr/bin/env bash
# Fetch and patch the pinned NimUI checkout plus its Pixie dependencies.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEPS="$ROOT/.deps"
NIMUI="$DEPS/nimui"
NIMUI_URL="https://github.com/ghazalialshafi/nimui.git"
NIMUI_COMMIT="3c6a85c0d62dc9b41d3399d52a3d8ea804ee3529"
PATCH_DIR="$ROOT/patches"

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

# .deps/nimui is a managed dependency: reset tracked files to the pinned commit,
# then apply Tabora's remaining local bugfix patches. Untracked Pixie deps/ are
# left untouched. HiDPI, syntax-highlight spans and tooltip disposal are now
# upstream and need no patches.
echo "==> pinning NimUI to ${NIMUI_COMMIT:0:8}"
git -C "$NIMUI" checkout -q --force "$NIMUI_COMMIT"
git -C "$NIMUI" reset -q --hard "$NIMUI_COMMIT"

echo "==> applying Tabora bugfix patches"
for patch in "$PATCH_DIR"/*.patch; do
  if ! git -C "$NIMUI" apply "$patch"; then
    echo "error: $patch does not apply to ${NIMUI_COMMIT:0:8}" >&2
    exit 1
  fi
done

echo "==> fetching Pixie stack"
"$NIMUI/tools/setup_deps.sh"

echo
echo "Dependencies are ready."
echo "SDL3 is a system dependency:"
echo "  macOS:  brew install sdl3      (run with DYLD_LIBRARY_PATH=/opt/homebrew/lib)"
echo "  Linux:  install the SDL3 development package from your distribution"
echo "  Windows: place SDL3.dll and sqlite3.dll where the loader can find them"
