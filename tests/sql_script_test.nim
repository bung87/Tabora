## Multi-statement SQL execution, statement classification and read-only app mode.

import std/[os, strutils]
import nimui/core/[component, screen]
import nimui/components/button
import nimui/containers/dialogs/dialog
import nimui/backend/frame_pump
import nimui/backend/input_impl
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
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

addAssetRoot(Root / "resources")
applyTaboraTheme()
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()
app.openDatabase(dbPath)
app.window.switchToSql()
settle()

proc activeDialog(): Dialog =
  let roots = scr.rootComponents
  for i in countdown(roots.high, 0):
    if roots[i] of Dialog and not roots[i].hidden: return Dialog(roots[i])
  nil

proc waitForDialogOrDone(timeoutMs = 2000): bool =
  var waited = 0
  while waited < timeoutMs:
    pumpFrame(float(waited))
    if activeDialog() != nil or not app.state.driver.isNil:
      if activeDialog() != nil: return true
    sleep(5)
    waited += 5
  false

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

# Slow Execute SQL runs off the UI thread with a cancellable progress dialog.
let cancelDbPath = work / "cancel.db"
block createCancelDb:
  let db = newSqliteDriver()
  db.open(cancelDbPath, createNew = true)
  db.close()
discard app.closeDatabase()
app.openDatabase(cancelDbPath, queryTimeoutMs = 0)
settle()
app.window.switchToSql()
app.window.setSqlText("WITH RECURSIVE cnt(x) AS (VALUES(0) UNION ALL " &
  "SELECT x + 1 FROM cnt) SELECT count(*) FROM cnt")
app.executeSqlInteractive()
doAssert activeDialog() != nil and activeDialog().id == "progressDialog",
  "slow query should show cancellable progress dialog"
let cancelBtn = findComponent[Button](activeDialog(), "progressCancel")
doAssert cancelBtn != nil, "progress dialog should expose Cancel button"
let cx = cancelBtn.screenLeft() + cancelBtn.width() / 2.0
let cy = cancelBtn.screenTop() + cancelBtn.height() / 2.0
handleMouseButton(true, mouseLeft, cx, cy)
handleMouseButton(false, mouseLeft, cx, cy)
var waited = 0
while activeDialog() != nil and waited < 3000:
  pumpFrame(float(waited))
  sleep(5)
  waited += 5
doAssert waited < 3000, "cancelled query should finish and close progress"
doAssert activeDialog() == nil, "cancelled query should finish and close progress"
settle()
doAssert not app.state.driver.inTransaction()
app.window.setSqlText("SELECT 7 AS ok")
app.executeSql()
settle()
doAssert app.state.sqlResult.rows[0][0].intVal == 7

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
