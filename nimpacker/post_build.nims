#!/usr/bin/env nim

mode = ScriptMode.Verbose

import std/os

const APP_DIR {.strdefine.} = ""

when defined(macosx):
  let contents = APP_DIR / "Contents"
  let macosDir = contents / "MacOS"
  let resources = contents / "Resources"
  let frameworks = contents / "Frameworks"

  if not dirExists(resources):
    mkDir(resources)
  if not dirExists(frameworks):
    mkDir(frameworks)
  cpDir("resources", resources)

  # Bundle SDL3 so the .app does not depend on the caller's shell environment.
  var sdlLibDir = getEnv("SDL_LIB")
  if sdlLibDir.len == 0:
    for candidate in ["/opt/homebrew/lib", "/usr/local/lib"]:
      if fileExists(candidate / "libSDL3.dylib"):
        sdlLibDir = candidate
        break
  if sdlLibDir.len == 0 or not fileExists(sdlLibDir / "libSDL3.dylib"):
    quit("error: libSDL3.dylib not found. Install SDL3 (brew install sdl3) or set SDL_LIB.")

  cpFile(sdlLibDir / "libSDL3.dylib", frameworks / "libSDL3.dylib")
  if fileExists(sdlLibDir / "libSDL3.0.dylib"):
    cpFile(sdlLibDir / "libSDL3.0.dylib", frameworks / "libSDL3.0.dylib")

  # Bundle optional native driver libraries when present in build/vendor.
  let libsqlDir = if getEnv("TABORA_LIBSQL_LIB").len > 0:
                    getEnv("TABORA_LIBSQL_LIB")
                  else: "build/vendor/libsql"
  let duckdbDir = if getEnv("TABORA_DUCKDB_LIB").len > 0:
                    getEnv("TABORA_DUCKDB_LIB")
                  else: "build/vendor/duckdb"
  for pair in [("liblibsql.dylib", libsqlDir), ("libduckdb.dylib", duckdbDir)]:
    let src = pair[1] / pair[0]
    if fileExists(src):
      cpFile(src, frameworks / pair[0])
    else:
      echo "Warning: ", src, " not bundled; the corresponding driver will not load"

  let sdlCellar = "/opt/homebrew/Cellar/sdl3"
  if dirExists(sdlCellar):
    for kind, path in walkDir(sdlCellar):
      if kind == pcDir and fileExists(path / "LICENSE.txt"):
        if not dirExists(resources / "licenses"):
          mkDir(resources / "licenses")
        cpFile(path / "LICENSE.txt", resources / "licenses" / "SDL3-LICENSE.txt")
        break

  # Launcher puts the bundled SDL3 in the dynamic-loader search path. This keeps
  # the bundle launchable from Finder without requiring Homebrew's environment.
  let launcher = macosDir / "tabora"
  let binary = macosDir / "tabora-bin"
  if fileExists(launcher) and not fileExists(binary):
    mvFile(launcher, binary)
  writeFile(launcher, """#!/bin/sh
DIR="$(cd "$(dirname "$0")" && pwd)"
export DYLD_LIBRARY_PATH="$DIR/../Frameworks:${DYLD_LIBRARY_PATH:-}"
exec "$DIR/tabora-bin" "$@"
""")
  exec("chmod +x \"" & launcher & "\"")

  exec("codesign --force --deep --sign - \"" & APP_DIR & "\" >/dev/null")
  exec("codesign --verify --deep --strict \"" & APP_DIR & "\"")

  echo "Packaged: " & APP_DIR
  echo "Launch with: open \"" & APP_DIR & "\""
elif defined(windows):
  cpDir("resources", APP_DIR / "resources")
elif defined(linux):
  cpDir("resources", APP_DIR / "usr" / "bin" / "resources")
