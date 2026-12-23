## libSQL driver backed by the `libsql` Nimble package
## (https://github.com/nim-community/libsql) and the official libSQL C API
## (tursodatabase/libsql-c v0.3.4). It serves both local libSQL files and
## Turso remote databases (libsql:// URLs with an auth token); remote mode is
## selected by `dkTurso` and never falls back to a local file or SQLite.
## This is a separate driver: it does not link or alias the SQLite C API driver.

import std/[os, strutils, times, tables]
import libsql
import ../[driver, types, identifiers, sqlite_sql]

type
  LibSqlDriver* = ref object of DatabaseDriver
    db: Database
    conn: Connection
    active: bool
    inTx: bool
    remote: bool
    remoteUrl: string
    authToken: string

  TableListEntry = object
    kind: string
    withoutRowid: bool
    strict: bool

proc libsqlCapabilities*(): DriverCapabilities =
  result = sqliteLikeCapabilities()
  # libsql-c 0.3.4 has no interrupt API and no URI filename option.
  result.supportsInterrupt = false
  result.supportsUriFilenames = false

proc tursoCapabilities*(): DriverCapabilities =
  ## Conservative remote capabilities. Operations that cannot be enforced or
  ## are not known to be supported by Turso are disabled until verified against
  ## a real remote database.
  ##
  ## Savepoints are enabled because Tabora only uses them inside an explicit
  ## BEGIN transaction (`performWrite` and import jobs), which works over remote
  ## libSQL; bare top-level SAVEPOINT statements must not be relied on remotely
  ## because sqld can auto-commit them between HTTP requests.
  result = libsqlCapabilities()
  result.supportsRemote = true
  result.supportsReadOnlyOpen = false
  result.supportsVacuum = false
  result.supportsIntegrityCheck = false
  result.supportsDeferForeignKeys = false

proc newLibSqlDriver*(): LibSqlDriver =
  LibSqlDriver(kind: dkLibSQL, busyTimeoutMs: DefaultBusyTimeoutMs,
               queryTimeoutMs: DefaultQueryTimeoutMs,
               capabilities: libsqlCapabilities())

proc newTursoDriver*(): LibSqlDriver =
  LibSqlDriver(kind: dkTurso, busyTimeoutMs: DefaultBusyTimeoutMs,
               queryTimeoutMs: DefaultQueryTimeoutMs,
               capabilities: tursoCapabilities())

proc toDbError(e: ref LibSqlError, statement: string,
               secret = "", remote = false): ref DbError =
  let prefix = if remote: "Turso remote error: " else: "libSQL error: "
  newDbError(prefix & redactSecret(e.msg, secret), 0, statement)

proc toDbValue(value: Value): DbValue =
  case value.kind
  of vkInteger: dbInt(value.intVal)
  of vkReal: dbFloat(value.floatVal)
  of vkText: dbText(value.strVal)
  of vkBlob: dbBlob(value.blobVal)
  of vkNull: dbNullValue()

proc toLibSqlValue(value: DbValue): Value =
  case value.kind
  of dbNull: nullVal()
  of dbInteger: v(value.intVal)
  of dbFloat: v(value.floatVal)
  of dbText: v(value.textVal)
  of dbBlob: v(value.blobVal)

proc isReadOnlySql(statement: string): bool =
  let kw = leadingSqlKeyword(statement)
  case kw
  of "SELECT", "WITH", "VALUES", "EXPLAIN": true
  of "PRAGMA":
    # PRAGMA name = value is a write; read-only PRAGMAs return rows.
    not statement.contains('=')
  else: false

proc resetSession(self: LibSqlDriver) =
  self.active = false
  self.inTx = false
  self.remote = false
  self.remoteUrl = ""
  self.authToken = ""
  self.conn = Connection()
  self.db = Database()
  self.path = ""
  self.readOnly = false

proc openRemote(self: LibSqlDriver, url: string, options: OpenOptions) =
  if options.createNew:
    raise newDbError("Turso remote databases cannot be created locally; create the database in Turso first")
  if options.readOnly:
    raise newDbError("Turso remote connections do not support read-only mode")
  if options.authToken.len == 0:
    raise newDbError("A Turso auth token is required")
  if not isSupportedTursoUrl(url):
    raise newDbError("Unsupported Turso URL (expected libsql://, https://, http://, ws:// or wss://)")

  var database: Database
  var connection: Connection
  try:
    database = libsql.openDatabase(libsql.remoteDbConfig(url, options.authToken))
    connection = libsql.connect(database)
  except LibSqlError as e:
    raise toDbError(e, url, options.authToken, remote = true)

  self.db = database
  self.conn = connection
  self.active = true
  self.inTx = false
  self.remote = true
  self.remoteUrl = url
  self.authToken = options.authToken
  self.path = url
  self.readOnly = false
  self.busyTimeoutMs = options.busyTimeoutMs
  self.queryTimeoutMs = options.queryTimeoutMs

  try:
    # Force a round trip so auth/network/TLS errors surface at open time.
    discard self.runSql("SELECT 1", @[], 1)
  except DbError:
    try: libsql.close(self.conn)
    except LibSqlError: discard
    try: libsql.close(self.db)
    except LibSqlError: discard
    self.resetSession()
    raise

method openWithOptions*(self: LibSqlDriver, path: string, options: OpenOptions) =
  if self.active:
    raise newDbError("A libSQL database is already open: " & self.path)
  if path.len == 0:
    raise newDbError("Database path is empty")
  if options.busyTimeoutMs < 0 or options.queryTimeoutMs < 0:
    raise newDbError("Busy and query timeouts must be zero or greater")
  if options.uri:
    raise newDbError("libSQL does not support URI filenames")

  if self.kind == dkTurso:
    self.openRemote(path, options)
    return

  if options.createNew and options.readOnly:
    raise newDbError("Cannot create a new database in read-only mode")

  if options.createNew:
    if fileExists(path):
      raise newDbError("File already exists: " & path)
  elif not fileExists(path):
    raise newDbError("Database file not found: " & path)

  var database: Database
  var connection: Connection
  try:
    database = libsql.openDatabase(libsql.defaultDbConfig(path))
    connection = libsql.connect(database)
  except LibSqlError as e:
    raise toDbError(e, path)

  self.db = database
  self.conn = connection
  self.active = true
  self.inTx = false
  self.remote = false
  self.path = path
  self.readOnly = false
  self.busyTimeoutMs = options.busyTimeoutMs
  self.queryTimeoutMs = options.queryTimeoutMs

  try:
    if options.readOnly:
      discard self.runSql("PRAGMA query_only = ON", @[], 0)
    # Force a schema read so a non-database file is rejected at open time.
    discard self.runSql("SELECT count(*) FROM sqlite_master", @[], 1)
    self.readOnly = options.readOnly
  except DbError:
    try: libsql.close(self.conn)
    except LibSqlError: discard
    try: libsql.close(self.db)
    except LibSqlError: discard
    self.resetSession()
    raise

method open*(self: LibSqlDriver, path: string, createNew: bool) =
  self.openWithOptions(path, OpenOptions(createNew: createNew))

method isOpen*(self: LibSqlDriver): bool = self.active

method close*(self: LibSqlDriver) =
  if not self.active: return
  var rollbackError: ref DbError = nil
  if self.inTx:
    try:
      discard self.runSql("ROLLBACK", @[], 0)
    except DbError as e:
      rollbackError = e
  var closeError: ref DbError = nil
  let isRemote = self.kind == dkTurso
  let secret = self.authToken
  try:
    libsql.close(self.conn)
  except LibSqlError as e:
    closeError = toDbError(e, "", secret, isRemote)
  try:
    libsql.close(self.db)
  except LibSqlError as e:
    if closeError.isNil: closeError = toDbError(e, "", secret, isRemote)
  self.resetSession()
  if rollbackError != nil: raise rollbackError
  if closeError != nil: raise closeError

method inTransaction*(self: LibSqlDriver): bool = self.inTx

method beginTransaction*(self: LibSqlDriver) =
  discard self.runSql("BEGIN", @[], 0)
  self.inTx = true

method commitTransaction*(self: LibSqlDriver) =
  discard self.runSql("COMMIT", @[], 0)
  self.inTx = false

method rollbackTransaction*(self: LibSqlDriver) =
  discard self.runSql("ROLLBACK", @[], 0)
  self.inTx = false

method isReadOnlyStatement*(self: LibSqlDriver, statement: string): bool =
  isReadOnlySql(statement)

method version*(self: LibSqlDriver): string =
  if self.kind == dkTurso: "Turso remote (libsql-c 0.3.4)"
  else: "libSQL (libsql-c 0.3.4)"

method runSql*(self: LibSqlDriver, statement: string, params: seq[DbValue],
               maxRows: int): SqlResult =
  if not self.active:
    raise newDbError("No libSQL database is open", 0, statement)
  if statement.strip().len == 0:
    raise newDbError("SQL statement is empty", 0, statement)
  if hasMultipleStatements(statement):
    raise newDbError("Only one statement is accepted at a time", 0, statement)
  if self.readOnly and not isReadOnlySql(statement):
    raise newDbError("The libSQL database is open read-only", 0, statement)

  let started = epochTime()
  let kw = leadingSqlKeyword(statement)
  let wantRows = kw in ["SELECT", "WITH", "VALUES", "EXPLAIN"] or
                 kw == "PRAGMA" or
                 statement.toUpperAscii().contains(" RETURNING ")

  try:
    var stmt = libsql.prepare(self.conn, statement)
    try:
      for param in params:
        stmt.bindParam(toLibSqlValue(param))
      if wantRows:
        var rows = stmt.query()
        try:
          for name in rows.columnNames:
            result.columns.add name
          for row in rows:
            if maxRows > 0 and result.rows.len >= maxRows:
              result.truncated = true
              break
            var values: seq[DbValue]
            for value in row.values:
              values.add toDbValue(value)
            result.rows.add values
        finally:
          rows.close()
      else:
        let info = stmt.execute()
        result.changes = int(info.rowsChanged)
        result.lastInsertRowid = info.lastInsertRowid
        case kw
        of "BEGIN": self.inTx = true
        of "COMMIT", "END", "ROLLBACK": self.inTx = false
        else: discard
    finally:
      stmt.finalize()
  except LibSqlError as e:
    raise toDbError(e, statement, self.authToken, self.kind == dkTurso)

  result.elapsedMs = (epochTime() - started) * 1000.0

method readSchema*(self: LibSqlDriver): Schema =
  if not self.active:
    raise newDbError("No libSQL database is open")

  proc read(sql: string, maxRows = 100000): SqlResult =
    self.runSql(sql, @[], maxRows)

  var tableList = initTable[string, TableListEntry]()
  let listed = read("PRAGMA table_list")
  for row in listed.rows:
    if row.len >= 6 and row[0].textVal == "main":
      tableList[row[1].textVal] = TableListEntry(
        kind: row[2].textVal,
        withoutRowid: row[4].intVal != 0,
        strict: row[5].intVal != 0)

  let objects = read("""
    SELECT type, name, tbl_name, COALESCE(sql, '')
    FROM sqlite_master
    WHERE type IN ('table', 'view', 'index', 'trigger')
      AND name NOT LIKE 'sqlite_%'
    ORDER BY name
  """)

  var indexNames: seq[(string, string)]
  var indexSql = initTable[string, string]()
  var triggerRows: seq[(string, string, string)]
  for row in objects.rows:
    let kind = row[0].textVal
    let name = row[1].textVal
    let tableName = row[2].textVal
    let objSql = row[3].textVal
    case kind
    of "table", "view":
      if kind == "table" and tableList.hasKey(name) and tableList[name].kind == "shadow":
        continue
      var table = TableInfo(name: name, isView: kind == "view", sql: objSql)
      if tableList.hasKey(name):
        let meta = tableList[name]
        table.withoutRowid = meta.withoutRowid
        table.strict = meta.strict
        table.virtual = meta.kind == "virtual"
      else:
        table.withoutRowid = hasWithoutRowid(objSql)
        table.strict = hasStrict(objSql)
        table.virtual = objSql.strip().toUpperAscii().startsWith("CREATE VIRTUAL TABLE")
      if not table.isView:
        table.checks = extractCheckExpressions(objSql)

      let safeName = quoteIdent(name)
      let columns = read("PRAGMA table_xinfo(" & safeName & ")", 10000)
      for col in columns.rows:
        let hidden = int(col[6].intVal)
        var info = ColumnInfo()
        info.name = col[1].textVal
        info.declaredType = col[2].textVal
        info.notNull = col[3].intVal != 0
        if not col[4].isNull: info.defaultValue = col[4].display()
        info.primaryKeyOrder = int(col[5].intVal)
        info.hidden = hidden == 1
        info.generated = hidden == 2 or hidden == 3
        if info.hidden: table.hiddenColumns.add(info)
        else: table.columns.add(info)

      let fks = read("PRAGMA foreign_key_list(" & safeName & ")", 10000)
      for fk in fks.rows:
        var info = ForeignKeyInfo()
        info.fromColumn = fk[3].textVal
        info.toTable = fk[2].textVal
        info.toColumn = fk[4].textVal
        info.onUpdate = fk[5].textVal
        info.onDelete = fk[6].textVal
        table.foreignKeys.add(info)
        for col in table.columns.mitems:
          if col.name == info.fromColumn:
            col.foreignKey = info.toTable & "(" &
              (if info.toColumn.len > 0: info.toColumn else: "PK") & ")"
      if table.isView: result.views.add(table)
      else: result.tables.add(table)
    of "index":
      indexNames.add((name, tableName))
      indexSql[name] = objSql
    of "trigger":
      triggerRows.add((name, tableName, objSql))
    else: discard

  for (name, tableName) in indexNames:
    var info = IndexInfo(name: name, tableName: tableName)
    info.sql = indexSql.getOrDefault(name, "")
    let terms = extractIndexTerms(info.sql)
    let idx = read("PRAGMA index_info(" & quoteIdent(name) & ")", 10000)
    for row in idx.rows:
      let seqno = int(row[0].intVal)
      if row[2].isNull:
        if seqno >= 0 and seqno < terms.len: info.expressions.add terms[seqno]
        else: info.expressions.add "<expression>"
      else:
        info.columns.add row[2].textVal
    let list = read("PRAGMA index_list(" & quoteIdent(tableName) & ")", 10000)
    for row in list.rows:
      if row[1].textVal == name:
        info.unique = row[2].intVal != 0
        info.partial = row[4].intVal != 0
        break
    result.indexes.add(info)

  for (name, tableName, objSql) in triggerRows:
    result.triggers.add(TriggerInfo(name: name, tableName: tableName, sql: objSql))
