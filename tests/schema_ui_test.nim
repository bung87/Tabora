## Schema editing through real UI dialogs: rename table, edit view/index/trigger
## SQL (drop+recreate inside a savepoint), create unique index, create trigger,
## drop with confirmation, revert and copy-CREATE-SQL.

import std/[os, strutils]
import nimui/core/component
import nimui/core/screen
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/backend/text_input_hooks
import nimui/components/[text_area]
import nimui/containers/table_view
import nimui/components/text_field as uiTextField
import nimui/containers/dialogs/[dialog, dialog_button]
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/ui/main_window
import ../src/database/[driver, types]
import ../src/database/sqlite/driver

const Root = currentSourcePath().parentDir().parentDir()

let work = getTempDir() / ("tabora_schema_test_" & $getCurrentProcessId())
let cfg = work / "config"
let dbPath = work / "schema.db"
createDir(cfg)
createDir(work)
putEnv("XDG_CONFIG_HOME", cfg)

block createDb:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = true)
  discard db.execute("CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)")
  discard db.execute("CREATE TABLE scratch (id INTEGER PRIMARY KEY)")
  discard db.execute("INSERT INTO notes (body) VALUES ('one')")
  discard db.execute("CREATE VIEW note_bodies AS SELECT id, body FROM notes")
  discard db.execute("CREATE INDEX idx_notes_body ON notes(body)")
  discard db.execute("CREATE TRIGGER trg_notes_after AFTER INSERT ON notes BEGIN " &
                     "UPDATE notes SET body = upper(body) WHERE id = NEW.id; END")
  discard db.execute("CREATE TABLE strict_notes (id INTEGER PRIMARY KEY, " &
                     "title TEXT COLLATE NOCASE CHECK(length(title) > 0)) STRICT")
  db.close()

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
  let roots = screen.instance().rootComponents
  for i in countdown(roots.high, 0):
    if roots[i] of Dialog and not roots[i].hidden:
      return Dialog(roots[i])
  nil

proc okDialog() =
  let dlg = activeDialog()
  doAssert dlg != nil, "expected an open dialog"
  dlg.hideDialog(DialogButtonOk)
  settle()

proc yesDialog() =
  let dlg = activeDialog()
  doAssert dlg != nil, "expected an open confirmation"
  dlg.hideDialog(DialogButtonYes)
  settle()

proc formField(i: int): uiTextField.TextField =
  let dlg = activeDialog()
  doAssert dlg != nil, "expected an open form dialog"
  let f = findComponent[uiTextField.TextField](dlg, "formField" & $i)
  doAssert f != nil, "missing formField" & $i
  f

proc formArea(i: int): TextArea =
  let dlg = activeDialog()
  doAssert dlg != nil, "expected an open form dialog"
  let a = findComponent[TextArea](dlg, "formField" & $i)
  doAssert a != nil, "missing textarea formField" & $i
  a

proc hasTrigger(name: string): bool =
  for trg in app.state.schema.triggers:
    if trg.name == name: return true
  false

proc hasIndex(name: string): bool =
  for idx in app.state.schema.indexes:
    if idx.name == name: return true
  false

# Copy CREATE SQL uses the system clipboard hook.
setClipboard("")
app.copySchemaSql("view", "note_bodies")
doAssert getClipboard().contains("CREATE VIEW"), getClipboard()

# Rename the selected table; SQLite updates it and it remains selected.
app.selectTable("notes", true)
settle()
app.editSchemaObject("table", "notes")
formField(0).text = "notes_renamed"
okDialog()
doAssert app.state.currentTable == "notes_renamed", app.state.currentTable
doAssert app.state.schema.schemaTable("notes_renamed").name == "notes_renamed", $app.state.tableNames()
var viewReferencesRenamed = false
for v in app.state.schema.views:
  if v.name == "note_bodies": viewReferencesRenamed = v.sql.contains("notes_renamed")
doAssert viewReferencesRenamed, "RENAME should update views"
doAssert app.state.driver.inTransaction()
app.saveChanges()
doAssert not app.state.driver.inTransaction()

# Create a UNIQUE index through the form dialog.
app.window.actions.onCreateIndex()
formField(0).text = "idx_notes_unique_id"
formField(1).text = "notes_renamed"
formField(2).text = "id"
formField(3).text = "yes"
okDialog()
doAssert hasIndex("idx_notes_unique_id")
var uniqueOk = false
for idx in app.state.schema.indexes:
  if idx.name == "idx_notes_unique_id": uniqueOk = idx.unique
doAssert uniqueOk

# Create a trigger through the form dialog.
app.window.actions.onCreateTrigger()
formField(0).text = "trg_notes_delete"
formField(1).text = "notes_renamed"
formField(2).text = "BEFORE"
formField(3).text = "DELETE"
formArea(4).text = "UPDATE notes_renamed SET body = 'deleted' WHERE id = OLD.id;"
okDialog()
doAssert hasTrigger("trg_notes_delete")

# Editing a view drops and recreates it with the new SQL.
app.editSchemaObject("view", "note_bodies")
formArea(0).text = "CREATE VIEW note_bodies AS SELECT id, body FROM notes_renamed WHERE id > 0"
okDialog()
var viewSql = ""
for v in app.state.schema.views:
  if v.name == "note_bodies": viewSql = v.sql
doAssert viewSql.contains("WHERE id > 0"), viewSql

# Editing an index keeps it present with the new definition.
app.editSchemaObject("index", "idx_notes_body")
formArea(0).text = "CREATE INDEX idx_notes_body ON notes_renamed(body DESC)"
okDialog()
var indexSql = ""
for idx in app.state.schema.indexes:
  if idx.name == "idx_notes_body": indexSql = idx.sql
doAssert indexSql.contains("DESC"), indexSql

# Editing a trigger replaces its body.
app.editSchemaObject("trigger", "trg_notes_after")
formArea(0).text = "CREATE TRIGGER trg_notes_after AFTER INSERT ON notes_renamed BEGIN " &
                  "UPDATE notes_renamed SET body = lower(body) WHERE id = NEW.id; END"
okDialog()
var triggerSql = ""
for trg in app.state.schema.triggers:
  if trg.name == "trg_notes_after": triggerSql = trg.sql
doAssert triggerSql.contains("lower(body)"), triggerSql

# Drop a table after confirmation and revert all pending schema edits.
doAssert app.state.driver.inTransaction()
app.dropSchemaObject("table", "scratch")
yesDialog()
doAssert "scratch" notin app.state.tableNames()
app.window.actions.onRevertChanges()
yesDialog()
doAssert "scratch" in app.state.tableNames()
# The earlier rename was committed by Save Changes; edits after it roll back.
doAssert "notes_renamed" in app.state.tableNames()
doAssert "notes" notin app.state.tableNames()
doAssert hasTrigger("trg_notes_after")
doAssert not app.state.driver.inTransaction()

# Dropping a trigger only takes effect after confirmation.
app.dropSchemaObject("trigger", "trg_notes_after")
yesDialog()
doAssert not hasTrigger("trg_notes_after")
app.window.actions.onRevertChanges()
yesDialog()
doAssert hasTrigger("trg_notes_after")

# Column editor: direct APIs and the Add Column dialog.
doAssert app.addColumn("notes_renamed", "extra", "TEXT")
app.saveChanges()
var hasExtra = false
for col in app.state.schema.schemaTable("notes_renamed").columns:
  if col.name == "extra": hasExtra = true
doAssert hasExtra
doAssert app.renameColumn("notes_renamed", "extra", "renamed_extra")
app.saveChanges()
var hasRenamedExtra = false
for col in app.state.schema.schemaTable("notes_renamed").columns:
  if col.name == "renamed_extra": hasRenamedExtra = true
doAssert hasRenamedExtra
app.window.actions.onColumnOperation("add", "notes_renamed")
formField(1).text = "via_dialog"
formField(2).text = "INTEGER"
formField(3).text = "no"
formField(4).text = "7"
okDialog()
app.saveChanges()
var hasDialogCol = false
for col in app.state.schema.schemaTable("notes_renamed").columns:
  if col.name == "via_dialog" and col.declaredType == "INTEGER": hasDialogCol = true
doAssert hasDialogCol
doAssert app.dropColumn("notes_renamed", "via_dialog")
app.saveChanges()
for col in app.state.schema.schemaTable("notes_renamed").columns:
  doAssert col.name != "via_dialog"
doAssert app.dropColumn("notes_renamed", "renamed_extra")
app.saveChanges()

# Structure grid exposes metadata columns and STRICT/CHECK table metadata.
app.window.switchToStructure()
app.refreshSchema()
settle()
let structureGrid = findComponent[TableView](app.window.rootComponent(), "structureGrid")
doAssert structureGrid != nil
var structureCols: seq[string]
for child in structureGrid.header.childComponents:
  if child.id.len > 0: structureCols.add child.id
doAssert "collation" in structureCols, $structureCols
doAssert "flags" in structureCols, $structureCols
doAssert "checks" in structureCols, $structureCols
let strictInfo = app.state.schema.schemaTable("strict_notes")
doAssert strictInfo.strict
doAssert strictInfo.checks.len == 1
doAssert strictInfo.columns[1].collation.toUpperAscii() == "NOCASE"

discard app.closeDatabase()
removeDir(work)
echo "schema ui test passed"
