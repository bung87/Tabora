## Window lifecycle: close-request guard for uncommitted changes (save/discard/
## cancel) and rebuilding the UI with the new NimUI scale.

import std/os
import nimui/core/[component, screen]
import nimui/containers/dialogs/[dialog, dialog_button]
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/styles/composite_style_sheet
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/ui/main_window
import ../src/database/[driver, types]
import ../src/database/sqlite/driver

const Root = currentSourcePath().parentDir().parentDir()

let work = getTempDir() / ("tabora_lifecycle_test_" & $getCurrentProcessId())
let cfg = work / "config"
let dbPath = work / "lifecycle.db"
createDir(cfg)
createDir(work)
putEnv("XDG_CONFIG_HOME", cfg)

applyTaboraTheme()
addAssetRoot(Root / "resources")
let scr = screen.instance()
scr.width = 1200
scr.height = 800

var quitCalls = 0
let app = newTaboraApp(proc() = inc quitCalls)
app.install()
settle()

proc activeDialog(): Dialog =
  for i in countdown(scr.rootComponents.high, 0):
    if scr.rootComponents[i] of Dialog and not scr.rootComponents[i].hidden:
      return Dialog(scr.rootComponents[i])
  nil

proc countRows(table: string): int =
  let db = newSqliteDriver()
  db.open(dbPath, createNew = false)
  defer: db.close()
  db.query("SELECT COUNT(*) FROM " & table, @[], 10).rows[0][0].intVal.int

# Create a clean database. Closing an unmodified database is allowed directly.
app.openDatabase(dbPath, createNew = true)
settle()
app.window.setSqlText("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT)")
app.executeSql()
settle()
app.window.setSqlText("INSERT INTO items (name) VALUES ('first')")
app.executeSql()
settle()
doAssert app.state.isModified()
app.saveChanges()
doAssert not app.state.isModified()
doAssert app.requestWindowClose(), "clean window close should be allowed"
doAssert not app.state.isOpen(), "clean close should close the database"
doAssert quitCalls == 0

# Uncommitted edits veto the close and show the Save/Revert prompt.
app.openDatabase(dbPath)
settle()
app.window.setSqlText("INSERT INTO items (name) VALUES ('second')")
app.executeSql()
settle()
doAssert app.state.isModified()
doAssert not app.requestWindowClose(), "dirty window close must be vetoed while prompting"
var dlg = activeDialog()
doAssert dlg != nil, "dirty close should show Save/Revert prompt"
dlg.hideDialog(DialogButtonCancel)
settle()
doAssert app.state.isOpen() and app.state.isModified()
doAssert quitCalls == 0

# Choosing Save commits, closes the database and completes the quit.
doAssert not app.requestWindowClose()
dlg = activeDialog()
doAssert dlg != nil
dlg.hideDialog(DialogButtonYes)
settle()
doAssert not app.state.isOpen()
doAssert quitCalls == 1
doAssert countRows("items") == 2

# Choosing Discard rolls back, closes and quits.
app.openDatabase(dbPath)
settle()
app.window.setSqlText("INSERT INTO items (name) VALUES ('discarded')")
app.executeSql()
settle()
doAssert not app.requestWindowClose()
dlg = activeDialog()
doAssert dlg != nil
dlg.hideDialog(DialogButtonNo)
settle()
doAssert not app.state.isOpen()
doAssert quitCalls == 2
doAssert countRows("items") == 2

# UI scale rebuild: state, SQL text and result survive moving to a 2x display.
app.openDatabase(dbPath)
settle()
app.selectTable("items", true)
settle()
app.window.switchToSql()
app.window.setSqlText("SELECT id, name FROM items ORDER BY id")
app.executeSql()
settle()
doAssert app.state.sqlHasResult
let sqlBefore = app.window.sqlText()
setStyleScale(2.0)
applyTaboraTheme()
app.rebuildWindowForScale()
scr.width = 2400
scr.height = 1600
scr.resizeRootComponents()
settle()
doAssert app.state.currentTable == "items"
doAssert app.state.sqlHasResult
doAssert app.window.sqlText() == sqlBefore
doAssert app.window.currentTab() == 2
doAssert findComponent[Component](app.window.rootComponent(), "sqlEditor") != nil
let sidebar = findComponent[Component](app.window.rootComponent(), "sidebarPane")
doAssert sidebar != nil and sidebar.width() >= 420.0,
  "rebuilt sidebar should use the 2x scale, got " & $sidebar.width()

doAssert app.closeDatabase()
removeDir(work)
echo "window lifecycle test passed"
