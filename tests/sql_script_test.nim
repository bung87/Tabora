## Multi-statement SQL execution, statement classification and read-only app mode.

import std/[os, strutils]
import ui/core/[component, screen]
import ui/components/button
import ui/backend/screen_impl
import ui/backend/embedded_assets
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/ui/main_window
import ../src/database/[types, driver]
import ../src/database/sqlite/driver

const Root = currentSourcePath().parentDir().parentDir()

let work = getTempDir() / ("tabora_script_test_" & $getCurrentProcessId())
let cfg = work / "config"
let dbPath = work / "script.db"
createDir(cfg)
createDir(work)
putEnv("XDG_CONFIG_HOME", cfg)

block createDb:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = true)
  discard db.execute("CREATE TABLE log (id INTEGER PRIMARY KEY, note TEXT)")
  db.close()

applyTaboraTheme()
addAssetRoot(Root / "resources")
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()
app.openDatabase(dbPath)
app.window.switchToSql()
settle()

let executeAll = findComponent[Button](app.window.rootComponent(), "sqlExecuteAll")
doAssert executeAll != nil, "Execute All button missing"
doAssert not executeAll.disabled

# A script runs every statement; the last row-returning result is displayed
# and writes stay inside the uncommitted transaction.
app.window.setSqlText(
  "INSERT INTO log (note) VALUES ('first');\n" &
  "INSERT INTO log (note) VALUES ('second');\n" &
  "SELECT note FROM log ORDER BY id;")
app.executeSqlScript()
settle()
doAssert app.state.driver.inTransaction(), "script writes stay uncommitted"
doAssert app.state.driver.query("SELECT COUNT(*) FROM log", @[], 1).rows[0][0].intVal == 2
doAssert app.state.sqlResult.rows.len == 2, $app.state.sqlResult.rows.len
doAssert app.state.sqlResult.rows[1][0].textVal == "second"
app.saveChanges()
doAssert not app.state.driver.inTransaction()

# Statement classification happens for every statement before execution: a
# syntax error later in the script must not apply earlier writes.
app.window.setSqlText(
  "INSERT INTO log (note) VALUES ('must-roll-back');\n" &
  "SELEC broken;")
app.executeSqlScript()
settle()
doAssert not app.state.driver.inTransaction()
doAssert app.state.driver.query("SELECT COUNT(*) FROM log WHERE note = 'must-roll-back'",
                                @[], 1).rows[0][0].intVal == 0

# Runtime failure mid-script rolls back only the transaction started by the script.
app.window.setSqlText(
  "INSERT INTO log (note) VALUES ('rolled-back');\n" &
  "INSERT INTO log (id, note) VALUES (1, 'duplicate');\n")
app.executeSqlScript()
settle()
doAssert not app.state.driver.inTransaction()
doAssert app.state.driver.query("SELECT COUNT(*) FROM log WHERE note = 'rolled-back'",
                                @[], 1).rows[0][0].intVal == 0

# Explicit transaction control in a script is honored as written.
app.window.setSqlText(
  "BEGIN;\n" &
  "INSERT INTO log (note) VALUES ('committed');\n" &
  "COMMIT;")
app.executeSqlScript()
settle()
doAssert not app.state.driver.inTransaction()
doAssert app.state.driver.query("SELECT COUNT(*) FROM log WHERE note = 'committed'",
                                @[], 1).rows[0][0].intVal == 1

# Read-only app mode labels the connection, disables writes and blocks imports.
discard app.closeDatabase()
app.openDatabase(dbPath, readOnly = true)
settle()
doAssert app.state.driver.readOnly
let statusConnection = findComponent[Component](app.window.rootComponent(), "statusConnection")
doAssert statusConnection.getTextDisplay().textVal.contains("read-only"),
  statusConnection.getTextDisplay().textVal
let before = app.state.driver.query("SELECT COUNT(*) FROM log", @[], 1).rows[0][0].intVal
app.window.setSqlText("INSERT INTO log (note) VALUES ('readonly');")
app.executeSql()
settle()
doAssert app.state.driver.query("SELECT COUNT(*) FROM log", @[], 1).rows[0][0].intVal == before
doAssert app.state.isOpen()
discard app.closeDatabase()

removeDir(work)
echo "sql script test passed"
