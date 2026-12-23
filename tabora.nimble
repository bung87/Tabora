# Package metadata only declares the dependencies needed to build Tabora.
# Tabora is distributed as an application, not installed as a Nimble package.
version       = "0.1.0"
author        = "bung87"
description   = "Native desktop database browser and editor built with Nim and NimUI"
license       = "MIT"
srcDir        = "src"
bin           = @["tabora"]

requires "nim >= 2.2.0"
requires "https://github.com/ghazalialshafi/nimui#ad0db463147cd1203b095d3f7a2b9707fed43d17"
requires "libsql >= 0.1.0"
requires "duckdb >= 0.1.1"

proc makeSampleDb() =
  ## Recreate the demo SQLite database used by the tests and screenshots.
  if findExe("sqlite3").len == 0:
    raise newException(OSError, "the sqlite3 CLI is required to create the sample database")
  const dbPath = "examples/shop.db"
  if fileExists(dbPath):
    rmFile(dbPath)
  exec "sqlite3 " & dbPath & " < examples/sample.sql"
  echo "Created ", dbPath

task sampleDb, "Recreate the demo SQLite database used by tests and screenshots":
  makeSampleDb()

task vendorLibs, "Download pinned libSQL and DuckDB native C libraries (macOS arm64)":
  exec "mkdir -p build/vendor/libsql build/vendor/duckdb"
  if not fileExists("build/vendor/libsql/liblibsql.dylib"):
    exec "curl -fL --retry 2 -o build/vendor/libsql.zip https://github.com/tursodatabase/libsql-c/releases/download/v0.3.4/aarch64-apple-darwin-release.zip"
    exec "unzip -o -q build/vendor/libsql.zip -d build/vendor/libsql"
  if not fileExists("build/vendor/duckdb/libduckdb.dylib"):
    exec "curl -fL --retry 2 -o build/vendor/duckdb.zip https://github.com/duckdb/duckdb/releases/download/v1.5.2/libduckdb-osx-universal.zip"
    exec "unzip -o -q build/vendor/duckdb.zip -d build/vendor/duckdb"

task macos, "Build a self-contained macOS app bundle":
  exec "nimpacker build --target macos --release --icon=resources/icons/128/sqlite.png"

task testCloud, "Run the real Turso cloud capability gate (requires TURSO_URL and TURSO_TOKEN)":
  exec "mkdir -p build/tests tests/tmp"
  exec "nim c -d:release -d:requireCloud -o:build/tests/turso_cloud_test tests/turso_cloud_test.nim"
  exec "build/tests/turso_cloud_test"

task test, "Build and run the headless regression suite against real databases":
  makeSampleDb()
  exec "mkdir -p build/tests tests/tmp"
  for testName in [
      "db_test",
      "libsql_driver_test",
      "duckdb_driver_test",
      "turso_test",
      "turso_cloud_test",
      "sql_text_test",
      "sql_highlight_test",
      "sql_highlight_perf_test",
      "streaming_test",
      "import_export_test",
      "import_export_gui_test",
      "schema_ui_test",
      "app_integration_test",
      "sql_script_test",
      "long_text_ui_test",
      "hybrid_browse_test",
      "large_table_test",
      "polish_ui_test",
      "window_lifecycle_test",
      "render_hidpi_test",
      "render_test",
      "menu_hover_test",
    ]:
    echo "==> ", testName
    exec "nim c -d:release -o:build/tests/" & testName & " tests/" & testName & ".nim"
    exec "build/tests/" & testName
  echo ""
  echo "All tests passed."
  echo "HiDPI screenshots: /tmp/tabora_hidpi_browse.png, /tmp/tabora_hidpi_small.png, /tmp/tabora_hidpi_sql.png"
