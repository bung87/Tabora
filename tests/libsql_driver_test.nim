## Real local libSQL database integration test.
## Requires the libSQL C library (liblibsql.dylib/.so/.dll) and the `libsql`
## Nimble package. Uses a separate driver, not the SQLite C API driver.

import std/[os, strutils]
import ../src/database/[driver, types, records, identifiers]
import ../src/database/libsql/driver

const DbPath = "tests/tmp/libsql_driver.db"

proc sameValue(a, b: DbValue): bool =
  if a.kind != b.kind: return false
  case a.kind
  of dbNull: true
  of dbInteger: a.intVal == b.intVal
  of dbFloat: a.floatVal == b.floatVal
  of dbText: a.textVal == b.textVal
  of dbBlob: a.blobVal == b.blobVal

proc freshDatabase(): LibSqlDriver =
  if fileExists(DbPath): removeFile(DbPath)
  let db = newLibSqlDriver()
  db.openWithOptions(DbPath, OpenOptions(createNew: true))
  db

proc cleanup(db: var LibSqlDriver) =
  if db.isOpen(): db.close()
  if fileExists(DbPath): removeFile(DbPath)

block create_schema_and_inspect:
  var db = freshDatabase()
  try:
    doAssert db.kind == dkLibSQL
    doAssert db.isOpen()
    doAssert db.version().startsWith("libSQL")
    doAssert not db.capabilities.supportsInterrupt
    doAssert db.capabilities.supportsSavepoints
    doAssert db.capabilities.supportsIntegrityCheck
    discard db.execute("""
      CREATE TABLE items (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        price REAL DEFAULT 0,
        data BLOB,
        note TEXT
      )
    """)
    discard db.execute("CREATE VIEW expensive AS SELECT * FROM items WHERE price > 10")
    discard db.execute("CREATE INDEX idx_items_name ON items(name)")
    discard db.execute("CREATE TRIGGER trg_items AFTER INSERT ON items BEGIN SELECT 1; END")

    let schema = db.readSchema()
    doAssert schema.tables.len == 1
    doAssert schema.tables[0].name == "items"
    doAssert schema.tables[0].columns.len == 5
    doAssert schema.tables[0].foreignKeys.len == 0
    doAssert schema.views.len == 1 and schema.views[0].name == "expensive"
    doAssert schema.indexes.len == 1 and schema.indexes[0].name == "idx_items_name"
    doAssert schema.triggers.len == 1 and schema.triggers[0].name == "trg_items"
    echo "  [OK] create local libSQL database and inspect schema"
  finally:
    db.cleanup()

block values_and_browse:
  var db = freshDatabase()
  try:
    discard db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, price REAL, data BLOB)")
    let table = db.readSchema().tables[0]
    discard insertRow(db, table, @[("name", dbText("alpha")), ("price", dbFloat(1.5))])
    discard insertRow(db, table, @[("name", dbText("beta")), ("price", dbNullValue())])
    discard db.execute("INSERT INTO items (name, price, data) VALUES (?, ?, ?)",
      @[dbText("gamma"), dbFloat(3.25), dbBlob(@[byte(1), byte(2), byte(0)])])

    let all = db.query("SELECT * FROM items ORDER BY id")
    doAssert all.rows.len == 3
    doAssert all.rows[0][1] .sameValue(dbText("alpha"))
    doAssert all.rows[1][2] .sameValue(dbNullValue())
    doAssert all.rows[2][3] .sameValue(dbBlob(@[byte(1), byte(2), byte(0)]))

    doAssert countRows(db, table, "") == 3
    doAssert countRows(db, table, "bet") == 1
    let page = fetchPage(db, table, 0, 2, "", sortColumn = "name")
    doAssert page.rows.len == 2
    doAssert page.keys.len == 2
    doAssert page.columns == @["id", "name", "price", "data"]
    doAssert page.rows[0][1] .sameValue(dbText("alpha"))
    doAssert page.rows[1][1].sameValue(dbText("beta"))

    discard updateRow(db, table, page.keys[1], "name", dbText("BETA"))
    discard deleteRow(db, table, page.keys[0])
    doAssert countRows(db, table, "") == 2
    doAssert db.query("SELECT name FROM items ORDER BY id").rows[0][0] .sameValue(dbText("BETA"))
    echo "  [OK] parameterized values, paging, filtering and row edits"
  finally:
    db.cleanup()

block transactions_and_maintenance:
  var db = freshDatabase()
  try:
    discard db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)")
    doAssert not db.inTransaction()
    db.beginTransaction()
    doAssert db.inTransaction()
    discard db.execute("INSERT INTO t (name) VALUES (?)", @[dbText("first")])
    discard db.execute("SAVEPOINT sp1")
    discard db.execute("INSERT INTO t (name) VALUES (?)", @[dbText("second")])
    discard db.execute("ROLLBACK TO sp1")
    discard db.execute("RELEASE sp1")
    db.commitTransaction()
    doAssert not db.inTransaction()
    doAssert db.query("SELECT count(*) FROM t").rows[0][0].intVal == 1

    db.beginTransaction()
    discard db.execute("INSERT INTO t (name) VALUES (?)", @[dbText("third")])
    db.rollbackTransaction()
    doAssert db.query("SELECT count(*) FROM t").rows[0][0].intVal == 1

    let integrity = db.query("PRAGMA integrity_check", @[], 10)
    doAssert integrity.rows[0][0].textVal == "ok"
    discard db.execute("VACUUM")
    echo "  [OK] transactions, savepoints, integrity check and vacuum"
  finally:
    db.cleanup()

block errors_and_read_only:
  var db = freshDatabase()
  try:
    discard db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT NOT NULL)")
    var raised = false
    try:
      discard db.execute("INSERT INTO t (name) VALUES (?)", @[dbNullValue()])
    except DbError:
      raised = true
    doAssert raised
    raised = false
    try:
      discard db.query("SELECT * FROM missing_table")
    except DbError:
      raised = true
    doAssert raised
    doAssert db.isReadOnlyStatement("SELECT 1")
    doAssert not db.isReadOnlyStatement("INSERT INTO t VALUES (1, 'a')")
    raised = false
    try:
      discard db.runSql("SELECT 1; SELECT 2", @[], 10)
    except DbError:
      raised = true
    doAssert raised
  finally:
    db.close()

  var ro = newLibSqlDriver()
  try:
    ro.openWithOptions(DbPath, OpenOptions(readOnly: true))
    doAssert ro.readOnly
    doAssert ro.query("SELECT count(*) FROM t").rows[0][0].intVal == 0
    var raised = false
    try:
      discard ro.execute("INSERT INTO t VALUES (1, 'x')")
    except DbError as e:
      raised = e.msg.contains("read-only")
    doAssert raised
    doAssert ro.readSchema().tables.len == 1
    echo "  [OK] explicit errors and read-only enforcement"
  finally:
    ro.cleanup()

block missing_and_unsupported_options:
  var db = newLibSqlDriver()
  var raised = false
  try:
    db.open("tests/tmp/definitely_missing_libsql.db", false)
  except DbError:
    raised = true
  doAssert raised
  raised = false
  try:
    db.openWithOptions(DbPath, OpenOptions(readOnly: true, uri: true))
  except DbError as e:
    raised = e.msg.contains("URI")
  doAssert raised
  echo "  [OK] missing files and unsupported URI filenames are rejected"

echo "[Suite] libSQL local driver passed"
