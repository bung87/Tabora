## GUI file-dialog and form flows for CSV/SQL import/export.

import std/[os, strutils]
import nimui/core/[component, screen]
import nimui/components/text_field as uiTextField
import nimui/containers/dialogs/[dialog, dialog_button]
import nimui/containers/menus/menu_item
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/backend/file_dialog_hooks
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/ui/main_window
import ../src/database/[types, driver]
import ../src/database/sqlite/driver

const Root = currentSourcePath().parentDir().parentDir()

let work = getTempDir() / ("tabora_io_gui_test_" & $getCurrentProcessId())
let cfg = work / "config"
let dbPath = work / "io_gui.db"
let exportCsvPath = work / "exported.csv"
let importCsvPath = work / "imported.csv"
let optionsCsvPath = work / "options.csv"
let importSqlPath = work / "imported.sql"
let exportSqlPath = work / "exported.sql"
let largeCsvPath = work / "large.csv"
let largeExportPath = work / "large-export.csv"
let largeSqlPath = work / "large.sql"
let largeSqlExportPath = work / "large-export.sql"
createDir(cfg)
createDir(work)
putEnv("XDG_CONFIG_HOME", cfg)

block createDb:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = true)
  discard db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, amount REAL)")
  discard db.execute("INSERT INTO items (name, amount) VALUES ('alpha', 1.5)")
  db.close()

writeFile(importCsvPath, "1,2.5,alpha\n2,,beta\n")
writeFile(optionsCsvPath, "orig;age;skip;note\nAnn;30;x;caf\xE9\n")
writeFile(importSqlPath,
  "CREATE TABLE gui_sql (id INTEGER PRIMARY KEY, v TEXT);\n" &
  "INSERT INTO gui_sql (v) VALUES ('from-gui');\n")
block writeLargeCsv:
  var lines = "id,value\n"
  for i in 1 .. 8000:
    lines.add $i & ",row-" & $i & "\n"
  writeFile(largeCsvPath, lines)
block writeLargeSql:
  var lines = "BEGIN;\n"
  for i in 1 .. 400:
    lines.add "INSERT INTO items (name, amount) VALUES ('bulk-" & $i & "', 1);\n"
  lines.add "COMMIT;\n"
  writeFile(largeSqlPath, lines)

applyTaboraTheme()
addAssetRoot(Root / "resources")
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()
app.openDatabase(dbPath)
settle()

proc activeDialog(): Dialog =
  let roots = scr.rootComponents
  for i in countdown(roots.high, 0):
    if roots[i] of Dialog and not roots[i].hidden: return Dialog(roots[i])
  nil

proc dismissDialog() =
  let dlg = activeDialog()
  if dlg != nil:
    dlg.hideDialog(DialogButtonOk)
    settle()

proc formField(i: int): uiTextField.TextField =
  let dlg = activeDialog()
  doAssert dlg != nil, "expected a form dialog"
  result = findComponent[uiTextField.TextField](dlg, "formField" & $i)
  doAssert result != nil, "missing formField" & $i

# The export action is disabled until a table is selected.
let exportCsvItem = findComponent[MenuItem](app.window.rootComponent(), "miExportCsv")
doAssert exportCsvItem != nil and exportCsvItem.disabled
app.selectTable("items", true)
settle()
doAssert not exportCsvItem.disabled

# Mock native file dialog hook.
var nextPath = ""
var cancelNext = false
var lastKind: FileDialogKind
var lastTitle = ""
var lastDefault = ""
var lastFilters: seq[FileDialogFilter]
fileDialogHook = proc(kind: FileDialogKind, id: int, title: string,
                      filters: seq[FileDialogFilter], defaultLocation: string,
                      multiple: bool) =
  lastKind = kind
  lastTitle = title
  lastDefault = defaultLocation
  lastFilters = filters
  if cancelNext or nextPath.len == 0:
    deliverFileDialogResult(id, @[], true)
  else:
    deliverFileDialogResult(id, @[nextPath], false)

# Export CSV through the File menu action and native save dialog.
nextPath = exportCsvPath
app.window.actions.onExportCsv()
pumpFileDialogResults()
settle()
doAssert lastKind == fdSaveFile
doAssert lastTitle == "Export Table as CSV", lastTitle
doAssert lastDefault == "items.csv", lastDefault
doAssert lastFilters.len > 0 and lastFilters[0].pattern.contains("csv")
let exportOptionsDlg = activeDialog()
doAssert exportOptionsDlg != nil
formField(0).text = "items"
formField(1).text = ","
formField(2).text = "yes"
formField(3).text = "utf-8"
dismissDialog()
doAssert fileExists(exportCsvPath)
let exported = readFile(exportCsvPath)
doAssert exported.contains("id,name,amount")
doAssert exported.contains("alpha")
dismissDialog()

# Cancelling the native dialog does nothing.
nextPath = ""
cancelNext = true
app.window.actions.onExportCsv()
pumpFileDialogResults()
settle()
doAssert activeDialog() == nil
cancelNext = false

# Import CSV through the native open dialog and form options.
nextPath = importCsvPath
app.window.actions.onImportCsv()
pumpFileDialogResults()
settle()
doAssert lastKind == fdOpenFile
doAssert lastTitle == "Import CSV", lastTitle
formField(0).text = "gui_csv"
formField(1).text = "no"
formField(2).text = "yes"
dismissDialog()
doAssert "gui_csv" in app.state.tableNames(), $app.state.tableNames()
let guiCsv = app.state.schema.schemaTable("gui_csv")
doAssert guiCsv.columns.len == 3
doAssert guiCsv.columns[0].name == "column1"
doAssert guiCsv.columns[0].declaredType == "INTEGER"
doAssert guiCsv.columns[1].declaredType == "REAL"
doAssert guiCsv.columns[2].declaredType == "TEXT"
let guiCsvRows = app.state.driver.query(
  "SELECT column1, column2, column3 FROM gui_csv ORDER BY column1", @[], 10)
doAssert guiCsvRows.rows.len == 2
doAssert guiCsvRows.rows[0][2].textVal == "alpha"
doAssert guiCsvRows.rows[1][1].kind == dbNull
app.saveChanges()

# Import CSV with delimiter, Latin-1 encoding and a column mapping.
nextPath = optionsCsvPath
app.window.actions.onImportCsv()
pumpFileDialogResults()
settle()
formField(0).text = "options_csv"
formField(3).text = ";"
formField(4).text = "latin-1"
formField(5).text = "name,age:INTEGER,,notes"
dismissDialog()
doAssert "options_csv" in app.state.tableNames()
let optionsTable = app.state.schema.schemaTable("options_csv")
doAssert optionsTable.columns.len == 3
doAssert optionsTable.columns[1].name == "age"
doAssert optionsTable.columns[1].declaredType == "INTEGER"
let optionsRows = app.state.driver.query(
  "SELECT name, age, notes FROM options_csv", @[], 10)
doAssert optionsRows.rows.len == 1
doAssert optionsRows.rows[0][0].textVal == "Ann"
doAssert optionsRows.rows[0][1].intVal == 30
doAssert optionsRows.rows[0][2].textVal == "café"
app.saveChanges()

# Import SQL through the native open dialog; it stays in the transaction until saved.
nextPath = importSqlPath
app.window.actions.onImportSql()
pumpFileDialogResults()
settle()
doAssert lastKind == fdOpenFile
doAssert lastTitle == "Import SQL", lastTitle
doAssert "gui_sql" in app.state.tableNames()
doAssert app.state.driver.inTransaction()
let guiSqlRows = app.state.driver.query("SELECT v FROM gui_sql", @[], 10)
doAssert guiSqlRows.rows.len == 1 and guiSqlRows.rows[0][0].textVal == "from-gui"
dismissDialog()
app.saveChanges()

# Export SQL dump through the native save dialog.
nextPath = exportSqlPath
app.window.actions.onExportSql()
pumpFileDialogResults()
settle()
doAssert lastKind == fdSaveFile
doAssert lastTitle == "Export Database as SQL", lastTitle
doAssert lastDefault.endsWith(".sql"), lastDefault
let sqlExportOptions = activeDialog()
doAssert sqlExportOptions != nil
formField(0).text = "schema+data"
formField(1).text = ""
dismissDialog()
doAssert fileExists(exportSqlPath)
let dump = readFile(exportSqlPath)
doAssert dump.contains("CREATE TABLE items")
doAssert dump.contains("CREATE TABLE gui_sql")
dismissDialog()

# Large CSV import is chunked, shows progress and can be cancelled mid-way.
nextPath = largeCsvPath
app.window.actions.onImportCsv()
pumpFileDialogResults()
settle()
formField(0).text = "large_cancel"
let progressDlg = activeDialog()
doAssert progressDlg != nil
progressDlg.hideDialog(DialogButtonOk)
let importProgress = activeDialog()
doAssert importProgress != nil and importProgress.id == "progressDialog",
  "expected chunked import progress dialog, got " & (if importProgress.isNil: "nil" else: importProgress.id)
importProgress.syncComponentValidation(false)
let progressStatus = findComponent[Component](importProgress, "progressStatus")
doAssert progressStatus != nil
progressStatus.syncComponentValidation(false)
doAssert progressStatus.getTextDisplay().textVal.contains("Importing") or
       progressStatus.getTextDisplay().textVal.contains("Inspecting"),
  progressStatus.getTextDisplay().textVal
doAssert app.state.driver.query(
  "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'large_cancel'",
  @[], 1).rows[0][0].intVal == 1, "first chunks should have created the table"
importProgress.hideDialog(DialogButtonCancel)
settle()
doAssert app.state.driver.query(
  "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'large_cancel'",
  @[], 1).rows[0][0].intVal == 0,
  "cancelling must roll back the import savepoint"
doAssert not app.state.driver.inTransaction()
dismissDialog()

# Large CSV export is chunked, updates progress and completes over frames.
discard app.state.driver.execute(
  "CREATE TABLE big_export AS WITH RECURSIVE cnt(x) AS " &
  "(VALUES(1) UNION ALL SELECT x + 1 FROM cnt WHERE x < 5000) " &
  "SELECT x AS id, 'row-' || x AS name FROM cnt")
app.refreshSchema()
app.selectTable("big_export", true)
settle()
nextPath = largeExportPath
app.window.actions.onExportCsv()
pumpFileDialogResults()
let largeExportOptions = activeDialog()
doAssert largeExportOptions != nil and largeExportOptions.id != "progressDialog"
largeExportOptions.hideDialog(DialogButtonOk)
let exportProgress = activeDialog()
doAssert exportProgress != nil and exportProgress.id == "progressDialog",
  "expected chunked export progress dialog"
exportProgress.syncComponentValidation(false)
let exportStatus = findComponent[Component](exportProgress, "progressStatus")
doAssert exportStatus != nil
exportStatus.syncComponentValidation(false)
doAssert exportStatus.getTextDisplay().textVal.contains("1000 of 5000"),
  exportStatus.getTextDisplay().textVal
settle(200)
doAssert activeDialog() != nil and activeDialog().id != "progressDialog",
  "export should finish and show the result message"
let bigCsv = readFile(largeExportPath)
doAssert bigCsv.strip().splitLines().len == 5001, $bigCsv.strip().splitLines().len
doAssert bigCsv.startsWith("id,name\n")
doAssert not fileExists(largeExportPath & ".tabora-tmp")
dismissDialog()

# Large SQL import is chunked, shows progress and can be cancelled mid-way.
let itemsBefore = app.state.driver.query(
  "SELECT COUNT(*) FROM items WHERE name LIKE 'bulk-%'", @[], 1).rows[0][0].intVal
nextPath = largeSqlPath
app.window.actions.onImportSql()
pumpFileDialogResults()
let sqlImportProgress = activeDialog()
doAssert sqlImportProgress != nil and sqlImportProgress.id == "progressDialog"
sqlImportProgress.syncComponentValidation(false)
let sqlImportStatus = findComponent[Component](sqlImportProgress, "progressStatus")
doAssert sqlImportStatus != nil
sqlImportStatus.syncComponentValidation(false)
doAssert sqlImportStatus.getTextDisplay().textVal.contains("Executed") and
       sqlImportStatus.getTextDisplay().textVal.contains("statements"),
  sqlImportStatus.getTextDisplay().textVal
sqlImportProgress.hideDialog(DialogButtonCancel)
settle()
doAssert app.state.driver.query(
  "SELECT COUNT(*) FROM items WHERE name LIKE 'bulk-%'", @[], 1).rows[0][0].intVal == itemsBefore
doAssert not app.state.driver.inTransaction()
dismissDialog()

# Large SQL dump export is chunked and completes across frames.
nextPath = largeSqlExportPath
app.window.actions.onExportSql()
pumpFileDialogResults()
let largeSqlOptions = activeDialog()
doAssert largeSqlOptions != nil and largeSqlOptions.id != "progressDialog"
largeSqlOptions.hideDialog(DialogButtonOk)
let sqlExportProgress = activeDialog()
doAssert sqlExportProgress != nil and sqlExportProgress.id == "progressDialog"
settle(300)
doAssert activeDialog() != nil and activeDialog().id != "progressDialog"
let bigDump = readFile(largeSqlExportPath)
doAssert bigDump.contains("INSERT INTO \"big_export\"")
doAssert bigDump.contains("row-5000")
doAssert not fileExists(largeSqlExportPath & ".tabora-tmp")
dismissDialog()

doAssert app.closeDatabase()
fileDialogHook = nil
removeDir(work)
echo "import/export GUI test passed"
