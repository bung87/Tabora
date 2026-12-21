# Package metadata only declares the dependencies needed to build Tabora.
# Tabora is distributed as an application, not installed as a Nimble package.
version       = "0.1.0"
author        = "bung87"
description   = "Native desktop database browser and editor built with Nim and NimUI"
license       = "MIT"
srcDir        = "src"
bin           = @["tabora"]

requires "nim >= 2.2.0"
requires "https://github.com/bung87/nimui#f852ea8e2c5fb910b3da7b2e5f05c87c9accabd3"

task macos, "Build a self-contained macOS app bundle":
  exec "nimpacker build --target macos --release --icon=resources/icons/128/sqlite.png"
