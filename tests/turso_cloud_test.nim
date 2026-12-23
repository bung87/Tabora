## Real Turso remote capability gate.
##
## `nimble test` skips this test when TURSO_URL / TURSO_TOKEN are unset so the
## default suite stays offline. `nimble testCloud` compiles with
## `-d:requireCloud` and fails when the credentials are missing.
##
## The test can also run against a local `sqld` started with
## `--auth-jwt-key-file` to verify the JWT auth path: set `TURSO_EXPIRED_TOKEN`
## to an expired JWT and `TURSO_READONLY_TOKEN` to a read-only (`a: ro`) JWT to
## include expiry/rejection and read-only write checks, or `TURSO_LOCAL_NOAUTH=1`
## to skip the wrong-token check on an auth-less server.
##
## The token is never printed; error messages are checked to ensure the driver
## redacts it.

import std/[os, strutils, times]
import nimui/core/component
import nimui/core/screen
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/components/label
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/app/turso_credentials
import ../src/database/[driver, types, records, identifiers]
import ../src/database/libsql/driver

const Root = currentSourcePath().parentDir().parentDir()

let TursoUrl = getEnv("TURSO_URL", "").strip()
let TursoToken = getEnv("TURSO_TOKEN", "").strip()
let TursoExpiredToken = getEnv("TURSO_EXPIRED_TOKEN", "").strip()
let TursoReadonlyToken = getEnv("TURSO_READONLY_TOKEN", "").strip()

if TursoUrl.len == 0 or TursoToken.len == 0:
  when defined(requireCloud):
    echo "TURSO_URL and TURSO_TOKEN must be set to run the real Turso cloud gate"
    quit(1)
  else:
    echo "  [SKIP] TURSO_URL/TURSO_TOKEN not set; real Turso cloud gate not run"
    quit(0)

proc expectDbError(label, expected: string, body: proc()): string =
  try:
    body()
  except DbError as e:
    result = e.msg
    doAssert expected in result, label & ": " & result
    doAssert TursoToken notin result, "auth token leaked in error: " & label
    if TursoExpiredToken.len > 0:
      doAssert TursoExpiredToken notin result, "expired token leaked: " & label
    if TursoReadonlyToken.len > 0:
      doAssert TursoReadonlyToken notin result, "read-only token leaked: " & label
    return
  doAssert false, "expected DbError: " & label

let suffix = $getCurrentProcessId() & "_" & $int(epochTime())
let tableName = "tabora_gate_" & suffix
let viewName = "tabora_gate_view_" & suffix
let indexName = "tabora_gate_idx_" & suffix

let work = getTempDir() / ("tabora_turso_cloud_" & suffix)
let cfg = work / "config"
createDir(work)
createDir(cfg)
putEnv("XDG_CONFIG_HOME", cfg)

let quotedTable = quoteIdent(tableName)
let quotedView = quoteIdent(viewName)
let quotedIndex = quoteIdent(indexName)

proc insertRow(db: DatabaseDriver, name: string, amount: float64,
               note: DbValue = DbValue(kind: dbText, textVal: "")) =
  discard db.execute("INSERT INTO " & quotedTable &
    " (name, amount, note) VALUES (?, ?, ?)",
    @[DbValue(kind: dbText, textVal: name),
      DbValue(kind: dbFloat, floatVal: amount), note])

proc countByName(db: DatabaseDriver, name: string): int64 =
  db.query("SELECT count(*) FROM " & quotedTable & " WHERE name = ?",
           @[DbValue(kind: dbText, textVal: name)], 5).rows[0][0].intVal

var db = newTursoDriver()
var app: TaboraApp = nil
var cleaned = false

proc cleanup() =
  if cleaned: return
  cleaned = true
  if not app.isNil:
    discard app.closeDatabase()
  if db.isOpen():
    try:
      discard db.execute("DROP VIEW IF EXISTS " & quotedView)
    except DbError:
      discard
    try:
      discard db.execute("DROP INDEX IF EXISTS " & quotedIndex)
    except DbError:
      discard
    try:
      discard db.execute("DROP TABLE IF EXISTS " & quotedTable)
    except DbError:
      discard
    try:
      db.close()
    except DbError:
      discard

try:
  # --- Connection and capabilities -----------------------------------------
  db.openWithOptions(TursoUrl, OpenOptions(kind: dkTurso, authToken: TursoToken))
  doAssert db.kind == dkTurso
  doAssert db.isOpen()
  doAssert db.version().contains("Turso")
  doAssert db.capabilities.supportsRemote
  doAssert not db.capabilities.supportsInterrupt
  doAssert not db.capabilities.supportsReadOnlyOpen
  doAssert not db.capabilities.supportsVacuum
  doAssert not db.capabilities.supportsIntegrityCheck
  doAssert not db.capabilities.supportsDeferForeignKeys
  echo "  [OK] connect: ", db.version()

  # --- DDL and schema inspection -------------------------------------------
  discard db.execute("CREATE TABLE " & quotedTable & """ (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    amount REAL DEFAULT 0,
    payload BLOB,
    note TEXT
  )""")
  discard db.execute("CREATE VIEW " & quotedView & " AS SELECT * FROM " &
    quotedTable & " WHERE amount > 10")
  discard db.execute("CREATE INDEX " & quotedIndex & " ON " & quotedTable & " (name)")

  let schema = db.readSchema()
  let table = schemaTable(schema, tableName)
  doAssert table.name == tableName
  doAssert not table.isView
  doAssert table.columns.len == 5
  doAssert schemaTable(schema, viewName).isView
  var foundIndex = false
  for idx in schema.indexes:
    if idx.name == indexName: foundIndex = true
  doAssert foundIndex
  doAssert hasEditableKey(table, dkTurso)
  echo "  [OK] schema inspection (table, columns, view, index)"

  # --- Parameterized values ------------------------------------------------
  let specialName = "café-测试-" & suffix
  discard db.execute("INSERT INTO " & quotedTable &
    " (name, amount, payload, note) VALUES (?, ?, ?, ?)",
    @[DbValue(kind: dbText, textVal: specialName),
      DbValue(kind: dbFloat, floatVal: 12.5),
      DbValue(kind: dbBlob, blobVal: @[byte(0x01), byte(0x02), byte(0xFE)]),
      DbValue(kind: dbNull)])
  let special = db.query("SELECT name, amount, payload, note FROM " & quotedTable &
    " WHERE name = ?", @[DbValue(kind: dbText, textVal: specialName)], 10)
  doAssert special.rows.len == 1
  doAssert special.rows[0][0].textVal == specialName
  doAssert special.rows[0][1].floatVal == 12.5
  doAssert special.rows[0][2].blobVal == @[byte(0x01), byte(0x02), byte(0xFE)]
  doAssert special.rows[0][3].kind == dbNull
  echo "  [OK] parameterized values (unicode text, real, blob, null)"

  # --- Transaction commit for bulk insert ----------------------------------
  db.beginTransaction()
  doAssert db.inTransaction()
  for i in 1 .. 23:
    insertRow(db, "row" & $i, float64(i), DbValue(kind: dbText, textVal: "note" & $i))
  db.commitTransaction()
  doAssert not db.inTransaction()
  doAssert countByName(db, specialName) == 1
  doAssert db.query("SELECT count(*) FROM " & quotedTable, @[], 5).rows[0][0].intVal == 24
  echo "  [OK] transaction commit with bulk insert"

  # --- Browse, paging, filtering, sorting ----------------------------------
  let page0 = fetchPage(db, table, 0, 10, "", true)
  doAssert page0.rows.len == 10
  doAssert page0.total == 24
  doAssert not page0.readOnly
  let page2 = fetchPage(db, table, 2, 10, "", true)
  doAssert page2.rows.len == 4
  let filtered = fetchPage(db, table, 0, 10, "row2", true, "name")
  doAssert filtered.total == 5
  doAssert filtered.rows.len == 5
  let sorted = fetchPage(db, table, 0, 5, "", true, "", "amount", true)
  doAssert sorted.rows.len == 5
  doAssert sorted.rows[0][2].floatVal == 23.0
  echo "  [OK] browse/paging/filter/sort"

  # --- Driver-aware key update/delete --------------------------------------
  let key = page0.keys[0]
  discard updateRow(db, table, key, "note", DbValue(kind: dbText, textVal: "edited"))
  doAssert db.query("SELECT note FROM " & quotedTable & " WHERE rowid = ?",
                    @[key], 5).rows[0][0].textVal == "edited"
  let specialKey = db.query("SELECT rowid FROM " & quotedTable & " WHERE name = ?",
                            @[DbValue(kind: dbText, textVal: specialName)], 5)
  doAssert specialKey.rows.len == 1
  discard deleteRow(db, table, specialKey.rows[0][0])
  doAssert countByName(db, specialName) == 0
  echo "  [OK] row update/delete via driver key expression"

  # --- Explicit transaction rollback ---------------------------------------
  db.beginTransaction()
  insertRow(db, "rolled-back", 1.0)
  db.rollbackTransaction()
  doAssert not db.inTransaction()
  doAssert countByName(db, "rolled-back") == 0
  echo "  [OK] transaction rollback"

  # --- Savepoints inside an explicit transaction (performWrite pattern) ----
  db.beginTransaction()
  discard db.execute("SAVEPOINT tabora_write")
  insertRow(db, "sp-rolled", 2.0)
  discard db.execute("ROLLBACK TO tabora_write")
  discard db.execute("RELEASE tabora_write")
  db.commitTransaction()
  doAssert countByName(db, "sp-rolled") == 0

  db.beginTransaction()
  discard db.execute("SAVEPOINT tabora_write")
  insertRow(db, "sp-kept", 3.0)
  discard db.execute("RELEASE tabora_write")
  db.commitTransaction()
  doAssert countByName(db, "sp-kept") == 1
  echo "  [OK] savepoint rollback/release inside explicit transaction"

  # --- Explicit remote errors, token redaction, no fallback ----------------
  discard expectDbError("missing table", "Turso remote error") do ():
    discard db.query("SELECT * FROM " & quoteIdent("tabora_missing_" & suffix))

  # Turso cloud and `sqld --auth-jwt-key-file` both reject bad tokens; only a
  # local auth-less dev server needs `TURSO_LOCAL_NOAUTH=1` to skip this check.
  if getEnv("TURSO_LOCAL_NOAUTH", "") == "1":
    echo "  [NOTE] TURSO_LOCAL_NOAUTH=1 (local server without auth); skipping wrong-token rejection check"
  else:
    var wrong = newTursoDriver()
    discard expectDbError("wrong token", "Turso remote error") do ():
      wrong.openWithOptions(TursoUrl,
        OpenOptions(kind: dkTurso, authToken: TursoToken & "-invalid"))
    doAssert not wrong.isOpen()
    echo "  [OK] wrong token rejected at open time"

  if TursoExpiredToken.len > 0:
    var expired = newTursoDriver()
    discard expectDbError("expired token", "Turso remote error") do ():
      expired.openWithOptions(TursoUrl,
        OpenOptions(kind: dkTurso, authToken: TursoExpiredToken))
    doAssert not expired.isOpen()
    echo "  [OK] expired token rejected at open time"

  if TursoReadonlyToken.len > 0:
    var ro = newTursoDriver()
    ro.openWithOptions(TursoUrl,
      OpenOptions(kind: dkTurso, authToken: TursoReadonlyToken))
    let roCount = ro.query("SELECT count(*) FROM " & quotedTable, @[], 5)
    doAssert roCount.rows.len == 1
    doAssert roCount.rows[0][0].intVal > 0
    discard expectDbError("read-only token write", "Turso remote error") do ():
      discard ro.execute("INSERT INTO " & quotedTable &
        " (name, amount) VALUES (?, ?)",
        @[DbValue(kind: dbText, textVal: "ro-denied"),
          DbValue(kind: dbFloat, floatVal: 1.0)])
    ro.close()
    doAssert not ro.isOpen()
    doAssert countByName(db, "ro-denied") == 0
    echo "  [OK] read-only token reads but is rejected on write"

  var offline = newTursoDriver()
  discard expectDbError("unreachable endpoint", "Turso remote error") do ():
    offline.openWithOptions("http://127.0.0.1:9",
      OpenOptions(kind: dkTurso, authToken: TursoToken))
  doAssert not offline.isOpen()
  echo "  [OK] explicit remote errors, unreachable endpoint, no fallback"

  # --- Headless application connection and browse --------------------------
  addAssetRoot(Root / "resources")
  applyTaboraTheme()
  let scr = screen.instance()
  scr.width = 1200
  scr.height = 800
  app = newTaboraApp()
  app.install()
  settle()

  app.openTursoDatabase(TursoUrl, TursoToken, rememberToken = false)
  settle()
  doAssert app.state.isOpen(), "headless app failed to open the Turso database"
  doAssert app.state.driver.kind == dkTurso
  doAssert app.state.dbPath == TursoUrl
  doAssert not fileExists(credentialsPath()), "rememberToken=false must not save credentials"

  let mainComp = scr.rootComponents[0]
  let statusConn = findComponent[Label](mainComp, "statusConnection")
  let statusDb = findComponent[Label](mainComp, "statusDb")
  doAssert statusConn != nil and statusDb != nil
  doAssert statusConn.text.contains("Turso remote"), statusConn.text
  doAssert statusDb.text.len > 0

  app.refreshSchema()
  settle()
  app.selectTable(tableName, true)
  settle()
  doAssert app.state.currentTable == tableName
  doAssert app.state.browse.total > 0
  doAssert app.state.browse.rows.len > 0
  doAssert not app.state.browse.readOnly
  echo "  [OK] headless app connection, status bar and table browse"
finally:
  cleanup()

echo "Turso remote capability gate passed"
