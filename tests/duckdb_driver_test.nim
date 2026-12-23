## Real DuckDB database integration test.
## Requires libduckdb 1.5.2 and the `duckdb` Nimble package.

import std/[os, strutils, algorithm]
import ../src/database/[driver, types, records, identifiers]
import ../src/database/duckdb/driver

const DbPath = "tests/tmp/duckdb_driver.duckdb"

proc sameValue(a, b: DbValue): bool =
  if a.kind != b.kind: return false
  case a.kind
  of dbNull: true
  of dbInteger: a.intVal == b.intVal
  of dbFloat: a.floatVal == b.floatVal
  of dbText: a.textVal == b.textVal
  of dbBlob: a.blobVal == b.blobVal

proc freshDatabase(): DuckDbDriver =
  if fileExists(DbPath): removeFile(DbPath)
  let db = newDuckDbDriver()
  db.openWithOptions(DbPath, OpenOptions(createNew: true))
  db

proc cleanup(db: var DuckDbDriver) =
  if db.isOpen(): db.close()
  if fileExists(DbPath): removeFile(DbPath)

block create_schema_and_inspect:
  var db = freshDatabase()
  try:
    doAssert db.kind == dkDuckDB
    doAssert db.isOpen()
    doAssert db.version().startsWith("DuckDB ")
    doAssert not db.capabilities.supportsIntegrityCheck
    doAssert not db.capabilities.supportsSavepoints
    doAssert db.capabilities.supportsVacuum
    doAssert not db.capabilities.supportsRowid

    discard db.execute("""
      CREATE TABLE departments (id INTEGER PRIMARY KEY, name VARCHAR NOT NULL)
    """)
    discard db.execute("""
      CREATE TABLE employees (
        id INTEGER PRIMARY KEY,
        name VARCHAR NOT NULL DEFAULT 'unknown',
        department_id INTEGER REFERENCES departments(id),
        salary DECIMAL(10,2),
        CHECK (salary >= 0)
      )
    """)
    discard db.execute("CREATE VIEW rich AS SELECT * FROM employees WHERE salary > 100")
    discard db.execute("CREATE INDEX idx_emp_name ON employees(name)")

    let schema = db.readSchema()
    doAssert schema.tables.len == 2
    doAssert schema.views.len == 1 and schema.views[0].name == "rich"
    doAssert schema.indexes.len == 1 and schema.indexes[0].name == "idx_emp_name"
    doAssert schema.triggers.len == 0
    let emp = schema.schemaTable("employees")
    doAssert emp.columns.len == 4
    doAssert emp.columns[0].primaryKeyOrder == 1
    doAssert emp.columns[1].notNull
    doAssert emp.columns[1].defaultValue.len > 0
    doAssert emp.columns[2].foreignKey == "departments(id)"
    doAssert emp.checks.len >= 1
    doAssert emp.hasEditableKey(dkDuckDB)
    echo "  [OK] create real .duckdb file and inspect schema"
  finally:
    db.cleanup()

block values_browse_and_analytics:
  var db = freshDatabase()
  try:
    discard db.execute("""
      CREATE TABLE sales (id INTEGER PRIMARY KEY, region VARCHAR, amount DOUBLE, payload BLOB)
    """)
    let table = db.readSchema().tables[0]
    discard insertRow(db, table, @[
      ("id", dbInt(1)), ("region", dbText("north")), ("amount", dbFloat(10.5)),
      ("payload", dbBlob(@[byte(0), byte(9)]))])
    discard insertRow(db, table, @[
      ("id", dbInt(2)), ("region", dbText("south")), ("amount", dbFloat(20.0)),
      ("payload", dbNullValue())])
    discard insertRow(db, table, @[
      ("id", dbInt(3)), ("region", dbText("north")), ("amount", dbFloat(4.5))])

    let raw = db.query("SELECT * FROM sales ORDER BY id")
    doAssert raw.rows.len == 3
    doAssert raw.rows[0][3].sameValue(dbBlob(@[byte(0), byte(9)]))
    doAssert raw.rows[1][3].sameValue(dbNullValue())
    doAssert raw.rows[2][3].sameValue(dbNullValue())

    let agg = db.query("""
      SELECT region, SUM(amount) AS total, COUNT(*) AS n
      FROM sales GROUP BY region ORDER BY total DESC
    """)
    doAssert agg.columns == @["region", "total", "n"]
    doAssert agg.rows.len == 2
    doAssert agg.rows[0][0].sameValue(dbText("south"))
    doAssert agg.rows[0][1].floatVal == 20.0
    doAssert agg.rows[0][2].intVal == 1
    doAssert agg.rows[1][0].sameValue(dbText("north"))
    doAssert agg.rows[1][1].floatVal == 15.0

    let win = db.query("""
      SELECT region, amount, ROW_NUMBER() OVER (PARTITION BY region ORDER BY amount) AS rn
      FROM sales ORDER BY id
    """)
    doAssert win.rows.len == 3
    doAssert win.rows[0][2].intVal == 2
    doAssert win.rows[2][2].intVal == 1

    doAssert countRows(db, table, "") == 3
    doAssert countRows(db, table, "south") == 1
    let page = fetchPage(db, table, 0, 2, "north", sortColumn = "amount")
    doAssert page.rows.len == 2
    doAssert page.keys.len == 2
    doAssert page.rows[0][1].sameValue(dbText("north"))
    doAssert page.rows[0][2].sameValue(dbFloat(4.5))
    doAssert page.rows[1][2].sameValue(dbFloat(10.5))

    discard updateRow(db, table, page.keys[1], "amount", dbFloat(12.0))
    discard deleteRow(db, table, page.keys[0])
    doAssert countRows(db, table, "") == 2
    echo "  [OK] analytical queries, parameterized values and row edits"
  finally:
    db.cleanup()

block transactions_and_maintenance:
  var db = freshDatabase()
  try:
    discard db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v INTEGER)")
    doAssert not db.inTransaction()
    db.beginTransaction()
    doAssert db.inTransaction()
    discard db.execute("INSERT INTO t VALUES (?, ?)", @[dbInt(1), dbInt(10)])
    db.commitTransaction()
    doAssert not db.inTransaction()

    db.beginTransaction()
    discard db.execute("UPDATE t SET v = ? WHERE id = ?", @[dbInt(99), dbInt(1)])
    db.rollbackTransaction()
    doAssert db.query("SELECT v FROM t").rows[0][0].intVal == 10

    discard db.execute("VACUUM")
    var raised = false
    try:
      discard db.query("PRAGMA integrity_check")
    except DbError as e:
      raised = e.msg.contains("integrity_check")
    doAssert raised
    raised = false
    try:
      discard db.execute("SAVEPOINT sp1")
    except DbError:
      raised = true
    doAssert raised
    echo "  [OK] transactions, VACUUM and explicit unsupported-operation errors"
  finally:
    db.cleanup()

block errors_and_read_only:
  var db = freshDatabase()
  try:
    discard db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v INTEGER)")
    var raised = false
    try:
      discard db.execute("INSERT INTO t VALUES (?, ?)", @[dbInt(1), dbInt(2), dbInt(3)])
    except DbError:
      raised = true
    doAssert raised
    raised = false
    try:
      discard db.query("SELECT * FROM missing_table")
    except DbError:
      raised = true
    doAssert raised
    raised = false
    try:
      discard db.runSql("SELECT 1; SELECT 2", @[], 10)
    except DbError:
      raised = true
    doAssert raised
    doAssert db.isReadOnlyStatement("SELECT 1")
    doAssert not db.isReadOnlyStatement("DELETE FROM t")
    echo "  [OK] explicit errors and statement classification"
  finally:
    db.close()

  var ro = newDuckDbDriver()
  try:
    ro.openWithOptions(DbPath, OpenOptions(readOnly: true))
    doAssert ro.readOnly
    doAssert ro.query("SELECT count(*) FROM t").rows[0][0].intVal == 0
    var raised = false
    try:
      discard ro.execute("INSERT INTO t VALUES (1, 2)")
    except DbError as e:
      raised = e.msg.contains("read-only")
    doAssert raised
    doAssert ro.readSchema().tables.len == 1
    echo "  [OK] read-only DuckDB connection"
  finally:
    ro.cleanup()

block missing_file_and_result_cap:
  var db = newDuckDbDriver()
  var raised = false
  try:
    db.open("tests/tmp/missing.duckdb", false)
  except DbError:
    raised = true
  doAssert raised
  db.open(":memory:", false)
  discard db.execute("CREATE TABLE n (i INTEGER)")
  for i in 0 ..< 25:
    discard db.execute("INSERT INTO n VALUES (?)", @[dbInt(int64(i))])
  let capped = db.query("SELECT * FROM n ORDER BY i", @[], 10)
  doAssert capped.rows.len == 10
  doAssert capped.truncated
  db.close()
  echo "  [OK] missing files and result row cap"

echo "[Suite] DuckDB driver passed"
