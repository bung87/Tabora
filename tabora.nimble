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

task macos, "Build a self-contained macOS app bundle":
  exec "nimpacker build --target macos --release --icon=resources/icons/128/sqlite.png"

task test, "Build and run the headless regression suite against a real SQLite database":
  makeSampleDb()
  exec "mkdir -p build/tests"
  for testName in [
      "db_test",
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
