#!/usr/bin/env bash
# Build Tabora and stage its runtime resources next to the binary.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ ! -d "$ROOT/.deps/nimui/src/nimui" ] || [ ! -d "$ROOT/.deps/nimui/deps/pixie/src" ]; then
  echo "NimUI or its Pixie stack is missing. Run scripts/setup.sh first." >&2
  exit 1
fi

mkdir -p build
nim c -d:release --noNimblePath -o:build/tabora src/tabora.nim

rm -rf build/resources
cp -R resources build/resources

echo
echo "Built: $ROOT/build/tabora"
echo "Run with: scripts/run.sh"
