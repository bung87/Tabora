import std/[os, strutils, unittest, typedthreads]
import ../src/database/[types, driver, records]
import ../src/database/sqlite/[driver, raw]

proc removeIfExists(path: string) =
  if fileExists(path): removeFile(path)
  let wal = path & "-wal"
  let shm = path & "-shm"
  if fileExists(wal): removeFile(wal)
  if fileExists(shm): removeFile(shm)


type
  InterruptArgs = object
    db: SqliteDriver
    delayMs: int

proc interruptWorker(args: InterruptArgs) {.thread.} =
  sleep(args.delayMs)
  args.db.interrupt()

suite "SQLite driver integration":
  let dbPath = getTempDir() / ("tabora_db_test_" & $getCurrentProcessId() & ".db")
  removeIfExists(dbPath)
  let db = newSqliteDriver()

  test "create a new database and schema":
    db.open(dbPath, createNew = true)
    check db.isOpen()
    discard db.execute("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL, email TEXT UNIQUE, age INTEGER, note BLOB)")
    discard db.execute("CREATE TABLE products (id INTEGER PRIMARY KEY, title TEXT NOT NULL, price REAL NOT NULL DEFAULT 0)")
    discard db.execute("CREATE TABLE orders (id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, product_id INTEGER REFERENCES products(id), qty INTEGER NOT NULL DEFAULT 1)")
    discard db.execute("CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT) WITHOUT ROWID")
    discard db.execute("CREATE INDEX idx_users_name ON users(name)")
    discard db.execute("CREATE VIEW adult_users AS SELECT id, name FROM users WHERE age >= 18")
    discard db.execute("CREATE TRIGGER trg_users_default_age AFTER INSERT ON users BEGIN UPDATE users SET age = 0 WHERE id = NEW.id AND age IS NULL; END")

  test "schema inspection":
    let schema = db.readSchema()
    check schema.tables.len == 4
    check schema.views.len == 1
    check schema.indexes.len == 1
    check schema.triggers.len == 1
    let users = schema.schemaTable("users")
    check users.name == "users"
    check users.columns.len == 5
    check users.primaryKeyColumns() == @["id"]
    let orders = schema.schemaTable("orders")
    check orders.foreignKeys.len == 2
    check orders.columns[1].foreignKey == "users(id)"
    let settings = schema.schemaTable("settings")
    check settings.withoutRowid
    check settings.keyExpression() == "\"key\""
    check schema.views[0].isView

  test "parameterized insert, query and value types":
    let r = db.execute("INSERT INTO users (name, email, age, note) VALUES (?, ?, ?, ?)",
                       @[dbText("Ann"), dbText("ann@example.com"), dbInt(31), dbBlob(@[byte 1, 2, 3])])
    check r.changes == 1
    check r.lastInsertRowid == 1
    let res = db.query("SELECT id, name, age, email, note FROM users WHERE name = ?", @[dbText("Ann")], 10)
    check res.columns == @["id", "name", "age", "email", "note"]
    check res.rows.len == 1
    check res.rows[0][0].intVal == 1
    check res.rows[0][1].textVal == "Ann"
    check res.rows[0][2].kind == dbInteger
    check res.rows[0][4].kind == dbBlob
    check res.rows[0][4].blobVal.len == 3

  test "constraint errors are explicit":
    var raised = false
    try:
      discard db.execute("INSERT INTO users (name, email) VALUES (?, ?)", @[dbText("Who"), dbText("ann@example.com")])
    except DbError as e:
      raised = true
      check e.code != 0
      check e.msg.len > 0
    check raised

  test "invalid SQL is explicit":
    var raised = false
    try:
      discard db.query("SELEC nope", @[], 1)
    except DbError as e:
      raised = true
      check e.sql == "SELEC nope"
    check raised

  test "only one statement is accepted at a time":
    var raised = false
    try:
      discard db.execute("DELETE FROM users; DELETE FROM products")
    except DbError as e:
      raised = true
      check "Only one SQL statement" in e.msg
    check raised

  test "paging, filtering and row keys":
    for i in 2 .. 25:
      discard db.execute("INSERT INTO users (name, age) VALUES (?, ?)",
                         @[dbText("User " & $i), dbInt(18 + i mod 20)])
    let schema = db.readSchema()
    let users = schema.schemaTable("users")
    let page0 = fetchPage(db, users, 0, 10, "")
    check page0.total == 25
    check page0.rows.len == 10
    check page0.columns[0] == "id"
    check page0.keys.len == 10
    check not page0.readOnly
    let page2 = fetchPage(db, users, 2, 10, "")
    check page2.rows.len == 5
    check page2.total == 25
    let filtered = fetchPage(db, users, 0, 10, "Ann")
    check filtered.total == 1
    check filtered.rows.len == 1

  test "update and delete use the row key":
    let schema = db.readSchema()
    let users = schema.schemaTable("users")
    let page = fetchPage(db, users, 0, 5, "Ann")
    check page.keys.len == 1
    let key = page.keys[0]
    let upd = updateRow(db, users, key, "name", dbText("Anna"))
    check upd.changes == 1
    let checkRow = db.query("SELECT name FROM users WHERE id = ?", @[key], 1)
    check checkRow.rows[0][0].textVal == "Anna"
    let del = deleteRow(db, users, key)
    check del.changes == 1
    let count = db.query("SELECT COUNT(*) FROM users", @[], 1)
    check count.rows[0][0].intVal == 24

  test "insert helper and default values":
    let schema = db.readSchema()
    let products = schema.schemaTable("products")
    let r = insertRow(db, products, @[("title", dbText("Widget"))])
    check r.changes == 1
    let row = db.query("SELECT price FROM products WHERE title = ?", @[dbText("Widget")], 1)
    check row.rows[0][0].kind == dbInteger or row.rows[0][0].kind == dbFloat

  test "WITHOUT ROWID single primary key is editable":
    let schema = db.readSchema()
    let settings = schema.schemaTable("settings")
    discard insertRow(db, settings, @[("key", dbText("theme")), ("value", dbText("light"))])
    let page = fetchPage(db, settings, 0, 10, "")
    check page.total == 1
    check not page.readOnly
    check page.keyExpr == "\"key\""
    discard updateRow(db, settings, dbText("theme"), "value", dbText("dark"))
    let val = db.query("SELECT value FROM settings WHERE key = ?", @[dbText("theme")], 1)
    check val.rows[0][0].textVal == "dark"

  test "transaction rollback and commit":
    check not db.inTransaction()
    db.beginTransaction()
    check db.inTransaction()
    discard db.execute("INSERT INTO products (title, price) VALUES (?, ?)", @[dbText("Rollback"), dbFloat(1.0)])
    check db.inTransaction()
    db.rollbackTransaction()
    check not db.inTransaction()
    check db.query("SELECT COUNT(*) FROM products WHERE title = ?", @[dbText("Rollback")], 1).rows[0][0].intVal == 0

    db.beginTransaction()
    discard db.execute("INSERT INTO products (title, price) VALUES (?, ?)", @[dbText("Commit"), dbFloat(2.0)])
    db.commitTransaction()
    check not db.inTransaction()
    check db.query("SELECT COUNT(*) FROM products WHERE title = ?", @[dbText("Commit")], 1).rows[0][0].intVal == 1

  test "query result cap":
    let res = db.query("SELECT * FROM users", @[], 5)
    check res.rows.len == 5
    check res.truncated
    let none = db.query("SELECT * FROM users", @[], 0)
    check none.columns.len == 5
    check none.rows.len == 0
    check none.truncated

  test "trailing comments are allowed and parameters must match":
    check db.query("SELECT 1; -- trailing comment", @[], 1).rows[0][0].intVal == 1
    check db.query("SELECT 2 /* trailing comment */;", @[], 1).rows[0][0].intVal == 2
    var missingParam = false
    try:
      discard db.query("SELECT ?", @[], 1)
    except DbError as e:
      missingParam = true
      check "parameter" in e.msg
    check missingParam
    var extraParam = false
    try:
      discard db.execute("INSERT INTO users (name) VALUES ('never')", @[dbInt(1)])
    except DbError as e:
      extraParam = true
      check "parameter" in e.msg
    check extraParam
    check db.query("SELECT COUNT(*) FROM users WHERE name = 'never'", @[], 1)
      .rows[0][0].intVal == 0

  test "execute rejects RETURNING without applying changes":
    discard db.execute("CREATE TABLE returning_probe (id INTEGER PRIMARY KEY, v TEXT)")
    var rejected = false
    try:
      discard db.execute("INSERT INTO returning_probe (v) VALUES ('x') RETURNING id")
    except DbError as e:
      rejected = true
      check "returns rows" in e.msg
    check rejected
    check db.query("SELECT COUNT(*) FROM returning_probe", @[], 1)
      .rows[0][0].intVal == 0
    discard db.execute("DROP TABLE returning_probe")

  test "generated columns and literal WITHOUT ROWID defaults":
    discard db.execute("CREATE TABLE generated_probe (id INTEGER PRIMARY KEY, " &
                       "base INTEGER, doubled INTEGER GENERATED ALWAYS AS (base * 2) STORED)")
    discard db.execute("CREATE TABLE literal_without_rowid (id INTEGER PRIMARY KEY, " &
                       "note TEXT DEFAULT 'WITHOUT ROWID')")
    let schema = db.readSchema()
    let generated = schema.schemaTable("generated_probe")
    check generated.columns.len == 3
    check not generated.columns[0].generated
    check generated.columns[2].generated
    var editableNames: seq[string]
    for col in editableColumns(generated): editableNames.add col.name
    check editableNames == @["id", "base"]
    discard db.execute("INSERT INTO generated_probe (base) VALUES (3)")
    let computed = db.query("SELECT doubled FROM generated_probe", @[], 1)
    check computed.rows[0][0].intVal == 6
    check not schema.schemaTable("literal_without_rowid").withoutRowid
    check schema.schemaTable("settings").withoutRowid
    discard db.execute("DROP TABLE generated_probe")
    discard db.execute("DROP TABLE literal_without_rowid")

  test "text with embedded NUL and binary blobs round-trip":
    discard db.execute("CREATE TABLE value_probe (id INTEGER PRIMARY KEY, t TEXT, b BLOB)")
    discard db.execute("INSERT INTO value_probe (id, t, b) VALUES (?, ?, ?)",
                       @[dbInt(1), dbText("a\0b"), dbBlob(@[byte 0, 255, 1])])
    let row = db.query("SELECT t, b FROM value_probe WHERE id = 1", @[], 1)
    check row.rows[0][0].kind == dbText
    check row.rows[0][0].textVal.len == 3
    check row.rows[0][0].textVal[1] == '\0'
    check row.rows[0][1].kind == dbBlob
    check row.rows[0][1].blobVal == @[byte 0, 255, 1]
    discard db.execute("DROP TABLE value_probe")

  test "reopen an existing database":
    db.close()
    check not db.isOpen()
    db.open(dbPath, createNew = false)
    check db.isOpen()
    let schema = db.readSchema()
    check schema.tables.len == 4
    db.close()

  test "missing files and non-database files are rejected":
    var missing = false
    try:
      db.open(dbPath & ".missing", createNew = false)
    except DbError:
      missing = true
    check missing

    let bogus = getTempDir() / ("tabora_bogus_" & $getCurrentProcessId() & ".txt")
    writeFile(bogus, "this is not a sqlite database")
    var notDb = false
    try:
      db.open(bogus, createNew = false)
    except DbError:
      notDb = true
    check notDb
    removeFile(bogus)

  test "prepared statements are cached and reused":
    let cachePath = getTempDir() / ("tabora_cache_" & $getCurrentProcessId() & ".db")
    removeIfExists(cachePath)
    let cached = newSqliteDriver()
    cached.open(cachePath, createNew = true)
    discard cached.execute("CREATE TABLE c (id INTEGER PRIMARY KEY, v TEXT)")
    let insertSql = "INSERT INTO c (v) VALUES (?)"
    discard cached.execute(insertSql, @[dbText("one")])
    discard cached.execute(insertSql, @[dbText("two")])
    check cached.preparedCacheHits() >= 1
    check cached.preparedCacheSize() > 0
    let rows = cached.query("SELECT v FROM c ORDER BY id", @[], 10)
    check rows.rows.len == 2
    check rows.rows[0][0].textVal == "one"
    check rows.rows[1][0].textVal == "two"
    discard cached.query("SELECT * FROM c", @[], 10)
    discard cached.execute("ALTER TABLE c ADD COLUMN extra TEXT")
    let afterAlter = cached.query("SELECT * FROM c", @[], 10)
    check afterAlter.columns == @["id", "v", "extra"]
    cached.close()
    removeIfExists(cachePath)

  test "read-only, URI and busy timeout options":
    let roPath = getTempDir() / ("tabora_ro_" & $getCurrentProcessId() & ".db")
    removeIfExists(roPath)
    let writer = newSqliteDriver()
    writer.open(roPath, createNew = true)
    discard writer.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
    discard writer.execute("INSERT INTO t (v) VALUES ('seed')")
    writer.close()

    let ro = newSqliteDriver()
    ro.openWithOptions(roPath, OpenOptions(readOnly: true, busyTimeoutMs: 1234))
    check ro.readOnly
    check ro.busyTimeoutMs == 1234
    check ro.query("SELECT v FROM t", @[], 1).rows[0][0].textVal == "seed"
    var writeFailed = false
    try:
      discard ro.execute("INSERT INTO t (v) VALUES ('nope')")
    except DbError as e:
      writeFailed = e.code != 0
    check writeFailed
    ro.close()

    let uri = newSqliteDriver()
    uri.openWithOptions("file:" & roPath & "?mode=ro", OpenOptions(uri: true))
    check uri.readOnly
    check uri.query("SELECT COUNT(*) FROM t", @[], 1).rows[0][0].intVal == 1
    uri.close()

    # A short busy timeout makes a locked writer fail promptly instead of hanging.
    let locker = newSqliteDriver()
    locker.open(roPath, createNew = false)
    locker.beginTransaction()
    discard locker.execute("INSERT INTO t (v) VALUES ('lock')")
    let contender = newSqliteDriver()
    contender.openWithOptions(roPath, OpenOptions(busyTimeoutMs: 10))
    check contender.busyTimeoutMs == 10
    var busy = false
    try:
      discard contender.execute("INSERT INTO t (v) VALUES ('blocked')")
    except DbError as e:
      busy = e.code == int(SQLITE_BUSY) or e.msg.toLowerAscii().contains("locked") or
             e.msg.toLowerAscii().contains("busy")
    check busy
    contender.close()
    locker.rollbackTransaction()
    locker.close()
    removeIfExists(roPath)

  test "query timeout interrupts runaway statements":
    let timeoutPath = getTempDir() / ("tabora_timeout_" & $getCurrentProcessId() & ".db")
    removeIfExists(timeoutPath)
    let timed = newSqliteDriver()
    timed.openWithOptions(timeoutPath, OpenOptions(createNew: true, queryTimeoutMs: 30))
    check timed.queryTimeoutMs == 30
    var interrupted = false
    try:
      discard timed.query("WITH RECURSIVE cnt(x) AS (VALUES(0) UNION ALL " &
                          "SELECT x + 1 FROM cnt) SELECT count(*) FROM cnt", @[], 1)
    except DbError as e:
      interrupted = e.code == int(SQLITE_INTERRUPT) and e.msg.contains("timed out")
    check interrupted
    # The connection remains usable after the interrupt.
    check timed.query("SELECT 1", @[], 1).rows[0][0].intVal == 1
    timed.setQueryTimeout(0)
    check timed.queryTimeoutMs == 0
    timed.close()
    removeIfExists(timeoutPath)

  test "sqlite3_interrupt from a separate thread cancels a running query":
    let interruptPath = getTempDir() / ("tabora_interrupt_" & $getCurrentProcessId() & ".db")
    removeIfExists(interruptPath)
    let db = newSqliteDriver()
    db.openWithOptions(interruptPath, OpenOptions(createNew: true, queryTimeoutMs: 0))
    var th: Thread[InterruptArgs]
    var args = InterruptArgs(db: db, delayMs: 40)
    createThread(th, interruptWorker, args)
    var cancelled = false
    try:
      discard db.query("WITH RECURSIVE cnt(x) AS (VALUES(0) UNION ALL " &
                       "SELECT x + 1 FROM cnt) SELECT count(*) FROM cnt", @[], 1)
    except DbError as e:
      cancelled = e.code == int(SQLITE_INTERRUPT) or
                  e.msg.toLowerAscii().contains("interrupted")
    joinThread(th)
    check cancelled
    check db.query("SELECT 1", @[], 1).rows[0][0].intVal == 1
    db.close()
    removeIfExists(interruptPath)

  test "schema metadata includes strict, checks, collations, expression indexes and virtual tables":
    let metaPath = getTempDir() / ("tabora_meta_" & $getCurrentProcessId() & ".db")
    removeIfExists(metaPath)
    let meta = newSqliteDriver()
    meta.open(metaPath, createNew = true)
    discard meta.execute("CREATE TABLE strict_items (" &
      "id INTEGER PRIMARY KEY, " &
      "name TEXT COLLATE NOCASE CHECK(length(name) > 0), " &
      "qty INTEGER CONSTRAINT qty_nonneg CHECK (qty >= 0)) STRICT")
    discard meta.execute("CREATE INDEX idx_expr ON strict_items (lower(name)) WHERE qty > 0")
    discard meta.execute("CREATE VIRTUAL TABLE docs USING fts5(title, body)")
    let schema = meta.readSchema()
    let strictTable = schema.schemaTable("strict_items")
    check strictTable.strict
    check not strictTable.withoutRowid
    check not strictTable.virtual
    check strictTable.checks.len == 2
    check "length(name) > 0" in strictTable.checks
    check "qty >= 0" in strictTable.checks
    check strictTable.columns.len == 3
    check strictTable.columns[1].collation.toUpperAscii() == "NOCASE"
    check strictTable.columns[2].collation.toUpperAscii() == "BINARY"
    var exprIndex: IndexInfo
    for idx in schema.indexes:
      if idx.name == "idx_expr": exprIndex = idx
    check exprIndex.name == "idx_expr"
    check exprIndex.partial
    check exprIndex.columns.len == 0
    check exprIndex.expressions == @["lower(name)"]
    let docs = schema.schemaTable("docs")
    check docs.virtual
    check docs.columns.len == 2
    var hiddenNames: seq[string]
    for col in docs.hiddenColumns: hiddenNames.add col.name
    check "rank" in hiddenNames
    meta.close()
    removeIfExists(metaPath)

  test "single-statement classification stays explicit":
    db.open(dbPath, createNew = false)
    check db.isReadOnlyStatement("SELECT 1")
    check not db.isReadOnlyStatement("INSERT INTO users (name) VALUES ('x')")
    var raised = false
    try:
      discard db.isReadOnlyStatement("SELECT 1; SELECT 2")
    except DbError:
      raised = true
    check raised
    db.close()

  removeIfExists(dbPath)
