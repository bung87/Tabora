# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config

# Native driver libraries for the libSQL and DuckDB drivers.
# Override with TABORA_LIBSQL_LIB / TABORA_DUCKDB_LIB (directory containing the
# shared library; DuckDB also expects duckdb.h there). The `nimble vendorLibs`
# task downloads the pinned releases into build/vendor/.
import std/os

const libExt =
  when defined(macosx): "dylib"
  elif defined(linux): "so"
  else: "dll"

proc firstWithFile(paths: openArray[string], name: string): string =
  for p in paths:
    if p.len > 0 and fileExists(p / name):
      return p
  ""

let libsqlLibDir = firstWithFile([getEnv("TABORA_LIBSQL_LIB"), "build/vendor/libsql"],
                                 "liblibsql." & libExt)
let duckdbLibDir = firstWithFile([getEnv("TABORA_DUCKDB_LIB"), "build/vendor/duckdb"],
                                 "libduckdb." & libExt)

if libsqlLibDir.len > 0:
  switch("passL", "-L" & libsqlLibDir)
  when defined(macosx) or defined(linux):
    switch("passL", "-Wl,-rpath," & libsqlLibDir)
if duckdbLibDir.len > 0:
  switch("passC", "-I" & duckdbLibDir)
  switch("passL", "-L" & duckdbLibDir)
  when defined(macosx) or defined(linux):
    switch("passL", "-Wl,-rpath," & duckdbLibDir)
