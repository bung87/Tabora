#!/usr/bin/env bash
# Build Tabora and assemble a self-contained macOS .app bundle.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "error: scripts/package_macos.sh must be run on macOS." >&2
  exit 1
fi

"$ROOT/scripts/build.sh"

VERSION="$(sed -n 's/.*AppVersion = "\([^"]*\)".*/\1/p' src/app/application.nim | head -1)"
if [ -z "$VERSION" ]; then VERSION="0.1.0"; fi

APP="$ROOT/dist/Tabora.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
FRAMEWORKS="$CONTENTS/Frameworks"

rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES" "$FRAMEWORKS"

cp "$ROOT/build/tabora" "$MACOS/tabora-bin"
chmod +x "$MACOS/tabora-bin"

# Launcher puts the bundled SDL3 in the dynamic-loader search path. This keeps
# the bundle launchable from Finder without requiring Homebrew's environment.
cat > "$MACOS/tabora" <<'LAUNCHER'
#!/bin/sh
DIR="$(cd "$(dirname "$0")" && pwd)"
export DYLD_LIBRARY_PATH="$DIR/../Frameworks:${DYLD_LIBRARY_PATH:-}"
exec "$DIR/tabora-bin" "$@"
LAUNCHER
chmod +x "$MACOS/tabora"

cp -R "$ROOT/resources/." "$RESOURCES/"

# Bundle SDL3 so the .app does not depend on the caller's shell environment.
SDL_LIB_DIR="${SDL_LIB:-}"
if [ -z "$SDL_LIB_DIR" ]; then
  for candidate in /opt/homebrew/lib /usr/local/lib "$(brew --prefix sdl3 2>/dev/null || true)/lib"; do
    if [ -n "$candidate" ] && [ -e "$candidate/libSDL3.dylib" ]; then
      SDL_LIB_DIR="$candidate"
      break
    fi
  done
fi
if [ -z "$SDL_LIB_DIR" ] || [ ! -e "$SDL_LIB_DIR/libSDL3.dylib" ]; then
  echo "error: libSDL3.dylib not found. Install SDL3 (brew install sdl3) or set SDL_LIB." >&2
  exit 1
fi
cp -L "$SDL_LIB_DIR/libSDL3.dylib" "$FRAMEWORKS/libSDL3.dylib"
if [ -e "$SDL_LIB_DIR/libSDL3.0.dylib" ]; then
  cp -L "$SDL_LIB_DIR/libSDL3.0.dylib" "$FRAMEWORKS/libSDL3.0.dylib"
fi
SDL_LICENSE="$(ls /opt/homebrew/Cellar/sdl3/*/LICENSE.txt 2>/dev/null | head -1 || true)"
if [ -n "$SDL_LICENSE" ] && [ -f "$SDL_LICENSE" ]; then
  mkdir -p "$RESOURCES/licenses"
  cp "$SDL_LICENSE" "$RESOURCES/licenses/SDL3-LICENSE.txt"
fi

# Round app icon from the 128 px database artwork.
ICONSET="$(mktemp -d)/Tabora.iconset"
mkdir -p "$ICONSET"
SRC_ICON="$ROOT/resources/icons/128/sqlite.png"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$SRC_ICON" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$SRC_ICON" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RESOURCES/Tabora.icns"
rm -rf "$(dirname "$ICONSET")"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Tabora</string>
  <key>CFBundleExecutable</key>
  <string>tabora</string>
  <key>CFBundleIconFile</key>
  <string>Tabora.icns</string>
  <key>CFBundleIdentifier</key>
  <string>dev.tabora.Tabora</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Tabora</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$VERSION</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>11.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>Tabora contributors</string>
</dict>
</plist>
PLIST

plutil -lint "$CONTENTS/Info.plist" >/dev/null

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP" >/dev/null
  codesign --verify --deep --strict "$APP"
fi

echo
echo "Packaged: $APP"
echo "Launch with: open \"$APP\""
