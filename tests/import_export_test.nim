## CSV and SQL import/export round trips through the real application
## controller and a real SQLite database.

import std/[os, strutils]
import nimui/core/component
import nimui/core/screen
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/containers/dialogs/[dialog, dialog_button]
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/database/[driver, types, csv]
from ../src/database/dump import SqlExportOptions, sdmSchemaOnly, sdmDataOnly
import ../src/database/sqlite/driver

const Root = currentSourcePath().parentDir().parentDir()

let work = getTempDir() / ("tabora_io_test_" & $getCurrentProcessId())
let cfg = work / "config"
let dbPath = work / "source.db"
let restoredPath = work / "restored.db"
let csvPath = work / "items.csv"
let dumpPath = work / "source.sql"
createDir(cfg)
createDir(work)
putEnv("XDG_CONFIG_HOME", cfg)

proc dismissDialog() =
  let roots = screen.instance().rootComponents
  if roots.len == 0: return
  let last = roots[^1]
  if last of Dialog:
    Dialog(last).hideDialog(DialogButtonOk)
    settle()

block createSource:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = true)
  discard db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, note TEXT, amount REAL)")
  discard db.execute("CREATE TABLE audit (id INTEGER PRIMARY KEY, item_id INTEGER, label TEXT)")
  discard db.execute("CREATE INDEX idx_items_name ON items(name)")
  discard db.execute("CREATE VIEW item_names AS SELECT id, name FROM items")
  discard db.execute("CREATE TRIGGER trg_items AFTER INSERT ON items BEGIN " &
                     "INSERT INTO audit(item_id, label) VALUES (NEW.id, 'created'); END")
  # child sorts before parent, so the dump creates/inserts child first while
  # foreign keys are enforced; import must defer FK checks until commit.
  discard db.execute("CREATE TABLE child (id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES parent(id))")
  discard db.execute("CREATE TABLE parent (id INTEGER PRIMARY KEY, name TEXT)")
  discard db.execute("CREATE TABLE gen_items (id INTEGER PRIMARY KEY, base INTEGER, " &
                     "doubled INTEGER GENERATED ALWAYS AS (base * 2) STORED)")
  discard db.execute("INSERT INTO parent (id, name) VALUES (7, 'p')")
  discard db.execute("INSERT INTO child (id, parent_id) VALUES (1, 7)")
  discard db.execute("INSERT INTO gen_items (base) VALUES (5)")
  # More than one 1000-row export chunk to exercise paged dumping.
  discard db.execute("CREATE TABLE bulk (id INTEGER PRIMARY KEY, value TEXT)")
  discard db.execute("BEGIN")
  for i in 1 .. 2300:
    discard db.execute("INSERT INTO bulk (id, value) VALUES (?, ?)",
                       @[dbInt(i), dbText("v" & $i)])
  discard db.execute("COMMIT")
  discard db.execute("INSERT INTO items (name, note, amount) VALUES (?, ?, ?)",
                     @[dbText("alpha"), dbText("has, comma"), dbFloat(1.5)])
  discard db.execute("INSERT INTO items (name, note, amount) VALUES (?, ?, ?)",
                     @[dbText("beta"), dbText("say \"hi\"\nand bye"), dbNullValue()])
  db.close()
  let blank = newSqliteDriver()
  blank.open(restoredPath, createNew = true)
  blank.close()

addAssetRoot(Root / "resources")
applyTaboraTheme()
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()
app.openDatabase(dbPath)
app.selectTable("items", true)
settle()

# CSV export escapes commas, quotes and newlines and keeps a header row.
doAssert app.exportCsv(csvPath)
let csvText = readFile(csvPath)
let csvRows = parseCsv(csvText)
doAssert csvRows.len == 3, $csvRows.len
doAssert csvRows[0] == @["id", "name", "note", "amount"], $csvRows[0]
doAssert csvRows[1] == @["1", "alpha", "has, comma", "1.5"], $csvRows[1]
doAssert csvRows[2] == @["2", "beta", "say \"hi\"\nand bye", ""], $csvRows[2]

# CSV import creates a new table and preserves quoted values.
let imported = app.importCsvText(
  "code,description,extra\n" &
  "\"A1\",\"hello, \"\"world\"\"\",value\n" &
  "B2,\"line 1\nline 2\",\n", "imported_csv")
doAssert imported
app.saveChanges()
doAssert "imported_csv" in app.state.tableNames()
let check = app.state.driver.query("SELECT code, description, extra FROM imported_csv ORDER BY code", @[], 10)
doAssert check.rows.len == 2, $check.rows.len
doAssert check.rows[0][0].textVal == "A1"
doAssert check.rows[0][1].textVal == "hello, \"world\""
doAssert check.rows[0][2].textVal == "value"
doAssert check.rows[1][0].textVal == "B2"
doAssert check.rows[1][1].textVal == "line 1\nline 2"
doAssert check.rows[1][2].textVal == ""

# CSV import infers INTEGER/REAL/TEXT columns and supports headerless files.
doAssert inferCsvColumnType(@[@["1", "2.5", "007"], @["2", "3.5", "8"]], 0, 0) == cctInteger
doAssert inferCsvColumnType(@[@["1", "2.5", "007"], @["2", "3.5", "8"]], 1, 0) == cctReal
doAssert inferCsvColumnType(@[@["1", "2.5", "007"], @["2", "3.5", "8"]], 2, 0) == cctText
let typedImported = app.importCsvText(
  "1,2.5,alpha\n" &
  "2,,beta\n", "typed_csv", CsvImportOptions(hasHeader: false, inferTypes: true))
doAssert typedImported
app.saveChanges()
let typedTable = app.state.schema.schemaTable("typed_csv")
doAssert typedTable.columns.len == 3
doAssert typedTable.columns[0].name == "column1"
doAssert typedTable.columns[0].declaredType == "INTEGER"
doAssert typedTable.columns[1].declaredType == "REAL"
doAssert typedTable.columns[2].declaredType == "TEXT"
let typedRows = app.state.driver.query(
  "SELECT column1, column2, column3 FROM typed_csv ORDER BY column1", @[], 10)
doAssert typedRows.rows.len == 2
doAssert typedRows.rows[0][0].kind == dbInteger and typedRows.rows[0][0].intVal == 1
doAssert typedRows.rows[0][1].kind == dbFloat
doAssert typedRows.rows[0][2].textVal == "alpha"
doAssert typedRows.rows[1][1].kind == dbNull, "empty numeric cell imports as NULL"
doAssert typedRows.rows[1][2].textVal == "beta"

# CSV options: custom delimiter, encoding and column mapping.
let mappedImport = app.importCsvText(
  "orig;age;skip;note\n" &
  "Ann;30;x;hello\n", "mapped_csv",
  CsvImportOptions(hasHeader: true, inferTypes: true, delimiter: ';',
                   encoding: "utf-8", mapping: "name,age:INTEGER,,notes"))
doAssert mappedImport
app.saveChanges()
let mappedTable = app.state.schema.schemaTable("mapped_csv")
doAssert mappedTable.columns.len == 3
doAssert mappedTable.columns[0].name == "name"
doAssert mappedTable.columns[1].name == "age"
doAssert mappedTable.columns[1].declaredType == "INTEGER"
doAssert mappedTable.columns[2].name == "notes"
let mappedRows = app.state.driver.query(
  "SELECT name, age, notes FROM mapped_csv", @[], 10)
doAssert mappedRows.rows.len == 1
doAssert mappedRows.rows[0][0].textVal == "Ann"
doAssert mappedRows.rows[0][1].intVal == 30
doAssert mappedRows.rows[0][2].textVal == "hello"

let latinImported = app.importCsvText("name\ncaf\xE9\n", "latin_csv",
  CsvImportOptions(encoding: "latin-1"))
doAssert latinImported
app.saveChanges()
let latinRow = app.state.driver.query("SELECT name FROM latin_csv", @[], 10)
doAssert latinRow.rows[0][0].textVal == "café"
let optCsvPath = work / "optimized.csv"
doAssert app.exportCsv(optCsvPath,
  CsvExportOptions(delimiter: ';', includeHeader: false, encoding: "latin-1"),
  "latin_csv")
doAssert readFile(optCsvPath) == "caf\xE9\n"

# SQL dump options: schema-only, data-only and selective tables.
let schemaOnlyPath = work / "schema_only.sql"
doAssert app.exportSqlDump(schemaOnlyPath, SqlExportOptions(mode: sdmSchemaOnly))
let schemaOnly = readFile(schemaOnlyPath)
doAssert schemaOnly.contains("CREATE TABLE items")
doAssert not schemaOnly.contains("INSERT INTO \"items\"")
let dataOnlyPath = work / "data_only.sql"
doAssert app.exportSqlDump(dataOnlyPath, SqlExportOptions(mode: sdmDataOnly))
let dataOnly = readFile(dataOnlyPath)
doAssert dataOnly.contains("INSERT INTO \"items\"")
doAssert not dataOnly.contains("CREATE TABLE items")
let selectedPath = work / "selected.sql"
doAssert app.exportSqlDump(selectedPath, SqlExportOptions(tables: @["items"]))
let selectedDump = readFile(selectedPath)
doAssert selectedDump.contains("CREATE TABLE items")
doAssert not selectedDump.contains("CREATE TABLE bulk")
doAssert not selectedDump.contains("INSERT INTO \"bulk\"")

# Duplicate table names are rejected explicitly.
doAssert not app.importCsvText("a,b\n1,2\n", "IMPORTED_CSV")
dismissDialog()
# Malformed CSV is rejected with an explicit parse error.
doAssert not app.importCsvText("a,b\n\"unterminated,2\n", "bad_csv")
dismissDialog()
doAssert "bad_csv" notin app.state.tableNames()

# SQL dump includes schema objects and data; import replays it into a new DB.
doAssert app.exportSqlDump(dumpPath)
let dumpText = readFile(dumpPath)
doAssert dumpText.contains("CREATE TABLE items")
doAssert dumpText.contains("CREATE VIEW item_names")
doAssert dumpText.contains("CREATE INDEX idx_items_name")
doAssert dumpText.contains("CREATE TRIGGER trg_items")
doAssert dumpText.contains("INSERT INTO \"items\"")
doAssert dumpText.contains("INSERT INTO \"gen_items\" (\"id\", \"base\")"), "generated columns are skipped in INSERTs"
doAssert dumpText.contains("has, comma")
doAssert dumpText.contains("''") or dumpText.contains("\"\"") or dumpText.contains("say")

doAssert app.closeDatabase()
app.openDatabase(restoredPath)
doAssert app.importSqlText(dumpText)
doAssert app.state.driver.inTransaction(),
  "imported SQL stays in the uncommitted transaction until Save Changes"
app.saveChanges()
settle()
let restored = app.state.schema
doAssert restored.schemaTable("items").name == "items"
doAssert restored.schemaTable("item_names").isView
var hasIndex = false
for idx in restored.indexes:
  if idx.name == "idx_items_name": hasIndex = true
doAssert hasIndex
doAssert restored.triggers.len == 1, $restored.triggers.len
let restoredItems = app.state.driver.query("SELECT id, name, note, amount FROM items ORDER BY id", @[], 10)
doAssert restoredItems.rows.len == 2
doAssert restoredItems.rows[0][1].textVal == "alpha"
doAssert restoredItems.rows[1][2].textVal == "say \"hi\"\nand bye"
doAssert restoredItems.rows[1][3].kind == dbNull

# The recreated trigger works after the import.
discard app.state.driver.execute("INSERT INTO items (name) VALUES (?)", @[dbText("gamma")])
let audit = app.state.driver.query("SELECT item_id, label FROM audit WHERE item_id = 3", @[], 10)
doAssert audit.rows.len == 1, $audit.rows.len
doAssert audit.rows[0][1].textVal == "created"

# The three tables and every paged row survived the dump/import round trip.
let bulkCount = app.state.driver.query("SELECT COUNT(*), MIN(id), MAX(id) FROM bulk", @[], 1)
doAssert bulkCount.rows[0][0].intVal == 2300
doAssert bulkCount.rows[0][1].intVal == 1
doAssert bulkCount.rows[0][2].intVal == 2300
let lastBulk = app.state.driver.query("SELECT value FROM bulk WHERE id = 2300", @[], 1)
doAssert lastBulk.rows[0][0].textVal == "v2300"
let genRows = app.state.driver.query("SELECT base, doubled FROM gen_items", @[], 10)
doAssert genRows.rows.len == 1
doAssert genRows.rows[0][0].intVal == 5
doAssert genRows.rows[0][1].intVal == 10
doAssert app.state.driver.query("PRAGMA foreign_key_check", @[], 10).rows.len == 0
let parentJoin = app.state.driver.query(
  "SELECT p.name FROM child c JOIN parent p ON p.id = c.parent_id", @[], 10)
doAssert parentJoin.rows.len == 1 and parentJoin.rows[0][0].textVal == "p"

# Transaction-control statements in imported SQL are ignored so Tabora keeps
# Save Changes/Revert Changes in control, and the script stays uncommitted.
doAssert app.importSqlText(
  "BEGIN;\nINSERT INTO items (name) VALUES ('tx-only');\nCOMMIT;\n")
doAssert app.state.driver.inTransaction(), "manual COMMIT must not end Tabora's transaction"
doAssert app.state.driver.query("SELECT COUNT(*) FROM items WHERE name = 'tx-only'", @[], 1).rows[0][0].intVal == 1
app.state.driver.rollbackTransaction()
doAssert app.state.driver.query("SELECT COUNT(*) FROM items WHERE name = 'tx-only'", @[], 1).rows[0][0].intVal == 0

doAssert app.closeDatabase()
removeDir(work)
echo "import/export test passed"
