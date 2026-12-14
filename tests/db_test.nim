import std/[os, strutils, unittest]
import ../src/database/[types, driver, records]
import ../src/database/sqlite/driver

proc removeIfExists(path: string) =
  if fileExists(path): removeFile(path)
  let wal = path & "-wal"
  let shm = path & "-shm"
  if fileExists(wal): removeFile(wal)
  if fileExists(shm): removeFile(shm)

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

  removeIfExists(dbPath)
