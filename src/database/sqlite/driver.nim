## SQLite driver implementation.
##
## SQLite is the reference driver. libSQL must not reuse this module as a
## substitute: it will get its own driver and its own library loading rules.

import std/[os, strutils, times, tables]
import ./raw
import ../driver
import ../types
import ../identifiers

type
  SqliteDriver* = ref object of DatabaseDriver
    db: Sqlite3
    cache: Table[string, Stmt]
    cacheOrder: seq[string]
    cacheHits: int

  QueryProgress = object
    started: float
    timeoutMs: int
    timedOut: bool

  TableListEntry = object
    kind: string
    withoutRowid: bool
    strict: bool

const
  StatementCacheLimit = 64

proc newSqliteDriver*(): SqliteDriver =
  result = SqliteDriver(kind: dkSQLite, busyTimeoutMs: DefaultBusyTimeoutMs,
                        queryTimeoutMs: DefaultQueryTimeoutMs)

proc lastError(self: SqliteDriver, code: cint, sql: string): ref DbError =
  var message = "SQLite error " & $int(code)
  if not self.db.isNil:
    let p = sqlite3_errmsg(self.db)
    if not p.isNil: message = $p
    let extended = sqlite3_extended_errcode(self.db)
    if extended != code.cint:
      message.add " (extended code " & $int(extended) & ")"
  newDbError(message, int(code), sql)

proc check(self: SqliteDriver, rc: cint, sql: string) =
  if rc != SQLITE_OK:
    raise self.lastError(rc, sql)

proc progressHandler(arg: pointer): cint {.cdecl.} =
  if arg.isNil: return 0
  let p = cast[ptr QueryProgress](arg)
  if p.timeoutMs > 0 and
     (epochTime() - p.started) * 1000.0 >= float(p.timeoutMs):
    p.timedOut = true
    return 1
  0

proc clearCache(self: SqliteDriver) =
  for stmt in self.cache.values:
    discard sqlite3_finalize(stmt)
  self.cache.clear()
  self.cacheOrder.setLen(0)

proc cacheStatement(self: SqliteDriver, statement: string, stmt: Stmt): bool =
  if self.cache.hasKey(statement) or stmt.isNil:
    return false
  if self.cache.len >= StatementCacheLimit:
    let oldest = self.cacheOrder[0]
    self.cacheOrder.delete(0)
    if self.cache.hasKey(oldest):
      let evicted = self.cache[oldest]
      self.cache.del(oldest)
      discard sqlite3_finalize(evicted)
  self.cache[statement] = stmt
  self.cacheOrder.add(statement)
  true

proc onlyWhitespaceAndComments(text: string): bool =
  ## True when a prepared statement's tail contains no second statement.
  var i = 0
  while i < text.len:
    case text[i]
    of ' ', '\t', '\r', '\n', '\f', '\v':
      inc i
    of '-':
      if i + 1 < text.len and text[i + 1] == '-':
        i += 2
        while i < text.len and text[i] notin {'\r', '\n'}: inc i
      else:
        return false
    of '/':
      if i + 1 < text.len and text[i + 1] == '*':
        i += 2
        var closed = false
        while i + 1 < text.len:
          if text[i] == '*' and text[i + 1] == '/':
            i += 2
            closed = true
            break
          inc i
        if not closed: return false
      else:
        return false
    else:
      return false
  true

proc hasWithoutRowid(sql: string): bool =
  ## Identify the table option outside quotes, comments and the column list.
  var i = 0
  var depth = 0
  var sawWithout = false
  while i < sql.len:
    let ch = sql[i]
    case ch
    of '\'', '"', '`':
      inc i
      while i < sql.len:
        if sql[i] == ch:
          if i + 1 < sql.len and sql[i + 1] == ch: i += 2
          else: inc i; break
        else: inc i
      sawWithout = false
    of '[':
      inc i
      while i < sql.len and sql[i] != ']': inc i
      if i < sql.len: inc i
      sawWithout = false
    of '-':
      if i + 1 < sql.len and sql[i + 1] == '-':
        i += 2
        while i < sql.len and sql[i] notin {'\r', '\n'}: inc i
      else:
        inc i
        sawWithout = false
    of '/':
      if i + 1 < sql.len and sql[i + 1] == '*':
        i += 2
        var closed = false
        while i + 1 < sql.len:
          if sql[i] == '*' and sql[i + 1] == '/':
            i += 2
            closed = true
            break
          inc i
        if not closed: return false
      else:
        inc i
        sawWithout = false
    of '(':
      inc depth
      sawWithout = false
      inc i
    of ')':
      if depth > 0: dec depth
      sawWithout = false
      inc i
    else:
      if ch in {' ', '\t', '\r', '\n', '\f', '\v'}:
        inc i
      elif ch.isAlphaNumeric or ch == '_':
        let start = i
        while i < sql.len and (sql[i].isAlphaNumeric or sql[i] == '_'): inc i
        if depth == 0:
          let word = sql[start ..< i].toUpperAscii()
          if word == "WITHOUT":
            sawWithout = true
          elif word == "ROWID" and sawWithout:
            return true
          else:
            sawWithout = false
      else:
        sawWithout = false
        inc i
  false

proc isSqlWordStart(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z', '_'} or ord(c) >= 128

proc isSqlWordChar(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z', '0'..'9', '_'} or ord(c) >= 128

proc skipSqlQuoted(sql: string, i: var int) =
  if sql[i] == '[':
    inc i
    while i < sql.len and sql[i] != ']': inc i
    if i < sql.len: inc i
    return
  let quote = sql[i]
  inc i
  while i < sql.len:
    if sql[i] == quote:
      if i + 1 < sql.len and sql[i + 1] == quote:
        i += 2
      else:
        inc i
        break
    else:
      inc i

proc skipSqlCommentOrSpace(sql: string, i: var int) =
  while i < sql.len:
    if sql[i] in {' ', '\t', '\r', '\n', '\f', '\v'}:
      inc i
    elif sql[i] == '-' and i + 1 < sql.len and sql[i + 1] == '-':
      i += 2
      while i < sql.len and sql[i] != '\n': inc i
    elif sql[i] == '/' and i + 1 < sql.len and sql[i + 1] == '*':
      i += 2
      while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'):
        inc i
      if i + 1 < sql.len: i += 2 else: i = sql.len
    else:
      break

proc hasStrict(sql: string): bool =
  var i = 0
  var depth = 0
  while i < sql.len:
    let ch = sql[i]
    if ch in {'\'', '"', '`', '['}:
      skipSqlQuoted(sql, i)
    elif ch == '-' and i + 1 < sql.len and sql[i + 1] == '-':
      i += 2
      while i < sql.len and sql[i] != '\n': inc i
    elif ch == '/' and i + 1 < sql.len and sql[i + 1] == '*':
      i += 2
      while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'): inc i
      if i + 1 < sql.len: i += 2 else: i = sql.len
    elif ch == '(':
      inc depth
      inc i
    elif ch == ')':
      if depth > 0: dec depth
      inc i
    elif isSqlWordStart(ch):
      let start = i
      inc i
      while i < sql.len and isSqlWordChar(sql[i]): inc i
      if depth == 0 and sql[start ..< i].toUpperAscii() == "STRICT":
        return true
    else:
      inc i
  false

proc extractCheckExpressions(sql: string): seq[string] =
  var i = 0
  while i < sql.len:
    let ch = sql[i]
    if ch in {'\'', '"', '`', '['}:
      skipSqlQuoted(sql, i)
    elif ch == '-' and i + 1 < sql.len and sql[i + 1] == '-':
      i += 2
      while i < sql.len and sql[i] != '\n': inc i
    elif ch == '/' and i + 1 < sql.len and sql[i + 1] == '*':
      i += 2
      while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'): inc i
      if i + 1 < sql.len: i += 2 else: i = sql.len
    elif isSqlWordStart(ch):
      let start = i
      inc i
      while i < sql.len and isSqlWordChar(sql[i]): inc i
      if sql[start ..< i].toUpperAscii() != "CHECK":
        continue
      var j = i
      skipSqlCommentOrSpace(sql, j)
      if j >= sql.len or sql[j] != '(':
        continue
      let exprStart = j + 1
      var depth = 0
      var k = j
      while k < sql.len:
        if sql[k] in {'\'', '"', '`', '['}:
          skipSqlQuoted(sql, k)
          continue
        if sql[k] == '-' and k + 1 < sql.len and sql[k + 1] == '-':
          k += 2
          while k < sql.len and sql[k] != '\n': inc k
          continue
        if sql[k] == '/' and k + 1 < sql.len and sql[k + 1] == '*':
          k += 2
          while k + 1 < sql.len and not (sql[k] == '*' and sql[k + 1] == '/'): inc k
          if k + 1 < sql.len: k += 2 else: k = sql.len
          continue
        if sql[k] == '(':
          inc depth
        elif sql[k] == ')':
          dec depth
          if depth == 0:
            let expr = sql[exprStart ..< k].strip()
            if expr.len > 0: result.add expr
            i = k + 1
            break
        inc k
      if k >= sql.len:
        i = sql.len
    else:
      inc i

proc extractIndexTerms(sql: string): seq[string] =
  var i = 0
  var open = -1
  while i < sql.len:
    if sql[i] in {'\'', '"', '`', '['}:
      skipSqlQuoted(sql, i)
    elif sql[i] == '-' and i + 1 < sql.len and sql[i + 1] == '-':
      i += 2
      while i < sql.len and sql[i] != '\n': inc i
    elif sql[i] == '/' and i + 1 < sql.len and sql[i + 1] == '*':
      i += 2
      while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'): inc i
      if i + 1 < sql.len: i += 2 else: i = sql.len
    elif sql[i] == '(':
      open = i
      break
    else:
      inc i
  if open < 0: return
  var depth = 0
  var termStart = open + 1
  i = open
  while i < sql.len:
    if sql[i] in {'\'', '"', '`', '['}:
      skipSqlQuoted(sql, i)
      continue
    if sql[i] == '-' and i + 1 < sql.len and sql[i + 1] == '-':
      i += 2
      while i < sql.len and sql[i] != '\n': inc i
      continue
    if sql[i] == '/' and i + 1 < sql.len and sql[i + 1] == '*':
      i += 2
      while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'): inc i
      if i + 1 < sql.len: i += 2 else: i = sql.len
      continue
    if sql[i] == '(':
      inc depth
    elif sql[i] == ')':
      dec depth
      if depth == 0:
        let term = sql[termStart ..< i].strip()
        if term.len > 0: result.add term
        break
    elif sql[i] == ',' and depth == 1:
      let term = sql[termStart ..< i].strip()
      if term.len > 0: result.add term
      termStart = i + 1
    inc i

proc leadingSqlKeyword(sql: string): string =
  var i = 0
  while i < sql.len:
    if sql[i] in {' ', '\t', '\r', '\n', '\f', '\v'}:
      inc i
    elif sql[i] == '-' and i + 1 < sql.len and sql[i + 1] == '-':
      i += 2
      while i < sql.len and sql[i] != '\n': inc i
    elif sql[i] == '/' and i + 1 < sql.len and sql[i + 1] == '*':
      i += 2
      while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'): inc i
      if i + 1 < sql.len: i += 2 else: i = sql.len
    else:
      break
  while i < sql.len and (sql[i].isAlphaNumeric or sql[i] == '_'):
    result.add sql[i].toUpperAscii()
    inc i

proc isSchemaChangingStatement(statement: string): bool =
  leadingSqlKeyword(statement) in ["CREATE", "DROP", "ALTER", "REINDEX",
                                    "VACUUM", "ATTACH", "DETACH"]

proc runInternal(self: SqliteDriver, statement: string, params: seq[DbValue],
                 maxRows: int): SqlResult =
  if self.db.isNil:
    raise newDbError("No SQLite database is open", 0, statement)
  if statement.strip().len == 0:
    raise newDbError("SQL statement is empty", 0, statement)

  let started = epochTime()
  let schemaChanging = isSchemaChangingStatement(statement)
  if schemaChanging:
    self.clearCache()
  var stmt: Stmt = nil
  var tail: cstring = nil
  var fromCache = false
  if self.cache.hasKey(statement):
    stmt = self.cache[statement]
    fromCache = true
    inc self.cacheHits
  else:
    let prepared = sqlite3_prepare_v2(self.db, statement.cstring, -1,
                                      addr stmt, addr tail)
    if prepared != SQLITE_OK:
      raise self.lastError(prepared, statement)
    if stmt.isNil:
      raise newDbError("SQL statement is empty", 0, statement)

  var finalizeRc: cint = SQLITE_OK
  var keepCached = false
  var progress: QueryProgress
  var progressInstalled = false
  try:
    if not fromCache and not tail.isNil and not onlyWhitespaceAndComments($tail):
      raise newDbError("Only one SQL statement can be executed at a time",
                       0, statement)

    let expectedParams = int(sqlite3_bind_parameter_count(stmt))
    if params.len != expectedParams:
      raise newDbError("SQL statement expects " & $expectedParams &
                       " parameter(s) but " & $params.len & " were provided",
                       0, statement)

    if fromCache:
      discard sqlite3_reset(stmt)
      discard sqlite3_clear_bindings(stmt)

    for i, param in params:
      let index = cint(i + 1)
      var rc: cint
      case param.kind
      of dbNull:
        rc = sqlite3_bind_null(stmt, index)
      of dbInteger:
        rc = sqlite3_bind_int64(stmt, index, param.intVal)
      of dbFloat:
        rc = sqlite3_bind_double(stmt, index, param.floatVal)
      of dbText:
        rc = sqlite3_bind_text(stmt, index, param.textVal.cstring,
                               cint(param.textVal.len), SQLITE_TRANSIENT)
      of dbBlob:
        let data = if param.blobVal.len > 0: param.blobVal[0].addr else: nil
        rc = sqlite3_bind_blob(stmt, index, data, cint(param.blobVal.len),
                               SQLITE_TRANSIENT)
      if rc != SQLITE_OK:
        raise self.lastError(rc, statement)

    let columnCount = sqlite3_column_count(stmt)
    for i in 0 ..< columnCount:
      let name = sqlite3_column_name(stmt, i)
      result.columns.add(if name.isNil: "" else: $name)

    if columnCount > 0 and maxRows <= 0:
      # Never step a row-returning statement when the caller asked for zero
      # rows: INSERT/UPDATE/DELETE ... RETURNING would otherwise apply changes
      # before execute() rejects the result columns.
      result.truncated = true
    else:
      if self.queryTimeoutMs > 0:
        progress.started = epochTime()
        progress.timeoutMs = self.queryTimeoutMs
        progress.timedOut = false
        sqlite3_progress_handler(self.db, 10000, progressHandler, addr progress)
        progressInstalled = true
      var stepRc = sqlite3_step(stmt)
      if columnCount > 0:
        var collected = 0
        while stepRc == SQLITE_ROW:
          if collected >= maxRows:
            result.truncated = true
            break
          var row: seq[DbValue]
          row.setLen(int(columnCount))
          for i in 0 ..< columnCount:
            case sqlite3_column_type(stmt, i)
            of SQLITE_NULL:
              row[i] = dbNullValue()
            of SQLITE_INTEGER:
              row[i] = dbInt(sqlite3_column_int64(stmt, i))
            of SQLITE_FLOAT:
              row[i] = dbFloat(sqlite3_column_double(stmt, i))
            of SQLITE_TEXT:
              let p = sqlite3_column_text(stmt, i)
              let n = int(sqlite3_column_bytes(stmt, i))
              var text = newString(n)
              if n > 0 and not p.isNil:
                copyMem(text[0].addr, p, n)
              row[i] = dbText(text)
            of SQLITE_BLOB:
              let p = sqlite3_column_blob(stmt, i)
              let n = int(sqlite3_column_bytes(stmt, i))
              var bytes = newSeq[byte](n)
              if n > 0 and not p.isNil:
                copyMem(bytes[0].addr, p, n)
              row[i] = dbBlob(bytes)
            else:
              row[i] = dbNullValue()
          result.rows.add(row)
          inc collected
          stepRc = sqlite3_step(stmt)
        if stepRc != SQLITE_DONE and not result.truncated:
          if stepRc == SQLITE_INTERRUPT and progress.timedOut:
            raise newDbError("Query timed out after " & $progress.timeoutMs & " ms",
                             int(stepRc), statement)
          raise self.lastError(stepRc, statement)
      else:
        if stepRc != SQLITE_DONE:
          if stepRc == SQLITE_INTERRUPT and progress.timedOut:
            raise newDbError("Query timed out after " & $progress.timeoutMs & " ms",
                             int(stepRc), statement)
          raise self.lastError(stepRc, statement)

      result.changes = int(sqlite3_changes(self.db))
      result.lastInsertRowid = sqlite3_last_insert_rowid(self.db)
    result.elapsedMs = (epochTime() - started) * 1000.0
    if not fromCache and not schemaChanging:
      keepCached = self.cacheStatement(statement, stmt)
  finally:
    if progressInstalled and not self.db.isNil:
      sqlite3_progress_handler(self.db, 0, cast[ProgressHandler](nil), nil)
    if not stmt.isNil:
      if fromCache:
        discard sqlite3_reset(stmt)
      elif not keepCached:
        finalizeRc = sqlite3_finalize(stmt)
    if finalizeRc != SQLITE_OK and getCurrentException().isNil:
      raise self.lastError(finalizeRc, statement)

method open*(self: SqliteDriver, path: string, createNew: bool) =
  self.openWithOptions(path, OpenOptions(createNew: createNew))

method openWithOptions*(self: SqliteDriver, path: string, options: OpenOptions) =
  if not self.db.isNil:
    raise newDbError("A SQLite database is already open: " & self.path)
  if path.len == 0:
    raise newDbError("Database path is empty")
  if options.createNew and options.readOnly:
    raise newDbError("Cannot create a new database in read-only mode")
  if options.busyTimeoutMs < 0:
    raise newDbError("Busy timeout must be zero or greater")
  if options.queryTimeoutMs < 0:
    raise newDbError("Query timeout must be zero or greater")
  if not options.uri:
    if options.createNew:
      if fileExists(path):
        raise newDbError("File already exists: " & path)
    else:
      if not fileExists(path):
        raise newDbError("Database file not found: " & path)

  var flags: cint
  if options.readOnly:
    flags = SQLITE_OPEN_READONLY
  else:
    flags = SQLITE_OPEN_READWRITE
    if options.createNew: flags = flags or SQLITE_OPEN_CREATE
  if options.uri: flags = flags or SQLITE_OPEN_URI

  var db: Sqlite3 = nil
  let rc = sqlite3_open_v2(path.cstring, addr db, flags, nil)
  if rc != SQLITE_OK:
    var message = "Could not open database: " & path
    if not db.isNil:
      let p = sqlite3_errmsg(db)
      if not p.isNil: message = $p
      discard sqlite3_close_v2(db)
    raise newDbError(message, int(rc), path)

  self.db = db
  self.path = path
  self.readOnly = options.readOnly
  self.busyTimeoutMs = options.busyTimeoutMs
  self.queryTimeoutMs = options.queryTimeoutMs
  self.cache.clear()
  self.cacheOrder.setLen(0)
  self.cacheHits = 0

  try:
    let busyRc = sqlite3_busy_timeout(self.db, cint(options.busyTimeoutMs))
    if busyRc != SQLITE_OK:
      raise self.lastError(busyRc, "PRAGMA busy_timeout")
    self.readOnly = options.readOnly or
                    sqlite3_db_readonly(self.db, "main".cstring) == 1
    discard self.runInternal("PRAGMA foreign_keys = ON", @[], 0)
    # macOS ships SQLite with legacy ALTER TABLE RENAME behavior; use the
    # modern semantics so renaming a table updates views, triggers and FKs.
    discard self.runInternal("PRAGMA legacy_alter_table = OFF", @[], 0)
    # Opening a text file succeeds in SQLite; force a schema read so that
    # "not a database" is reported at open time rather than on the first tab.
    discard self.runInternal("PRAGMA schema_version", @[], 1)
  except DbError:
    self.clearCache()
    self.db = nil
    self.path = ""
    self.readOnly = false
    discard sqlite3_close_v2(db)
    raise

method close*(self: SqliteDriver) =
  if self.db.isNil: return
  var rollbackError: ref DbError = nil
  if self.inTransaction():
    try:
      discard self.runInternal("ROLLBACK", @[], 0)
    except DbError as e:
      rollbackError = e
  self.clearCache()
  let db = self.db
  self.db = nil
  let path = self.path
  self.path = ""
  self.readOnly = false
  let rc = sqlite3_close_v2(db)
  if rollbackError != nil:
    raise rollbackError
  if rc != SQLITE_OK:
    raise newDbError("Could not close SQLite database: " & path, int(rc), "")

proc setBusyTimeout*(self: SqliteDriver, ms: int) =
  if ms < 0:
    raise newDbError("Busy timeout must be zero or greater")
  if not self.db.isNil:
    let rc = sqlite3_busy_timeout(self.db, cint(ms))
    if rc != SQLITE_OK:
      raise self.lastError(rc, "PRAGMA busy_timeout")
  self.busyTimeoutMs = ms

proc setQueryTimeout*(self: SqliteDriver, ms: int) =
  if ms < 0:
    raise newDbError("Query timeout must be zero or greater")
  self.queryTimeoutMs = ms

method interrupt*(self: SqliteDriver) =
  if not self.db.isNil:
    sqlite3_interrupt(self.db)

method setTimeouts*(self: SqliteDriver, busyTimeoutMs, queryTimeoutMs: int) =
  if busyTimeoutMs >= 0:
    self.setBusyTimeout(busyTimeoutMs)
  if queryTimeoutMs >= 0:
    self.setQueryTimeout(queryTimeoutMs)

proc preparedCacheHits*(self: SqliteDriver): int = self.cacheHits
proc preparedCacheSize*(self: SqliteDriver): int = self.cache.len

method isOpen*(self: SqliteDriver): bool = not self.db.isNil

method inTransaction*(self: SqliteDriver): bool =
  not self.db.isNil and sqlite3_get_autocommit(self.db) == 0

method beginTransaction*(self: SqliteDriver) =
  if not self.isOpen():
    raise newDbError("No database is open")
  if self.inTransaction():
    raise newDbError("A transaction is already active")
  discard self.runInternal("BEGIN", @[], 0)

method commitTransaction*(self: SqliteDriver) =
  if not self.isOpen():
    raise newDbError("No database is open")
  if not self.inTransaction():
    raise newDbError("There is no active transaction to commit")
  discard self.runInternal("COMMIT", @[], 0)

method rollbackTransaction*(self: SqliteDriver) =
  if not self.isOpen():
    raise newDbError("No database is open")
  if not self.inTransaction():
    raise newDbError("There is no active transaction to roll back")
  discard self.runInternal("ROLLBACK", @[], 0)

method runSql*(self: SqliteDriver, statement: string, params: seq[DbValue],
               maxRows: int): SqlResult =
  self.runInternal(statement, params, maxRows)

method isReadOnlyStatement*(self: SqliteDriver, statement: string): bool =
  if not self.isOpen():
    raise newDbError("No database is open", 0, statement)
  if statement.strip().len == 0:
    raise newDbError("SQL statement is empty", 0, statement)
  var stmt: Stmt = nil
  var tail: cstring = nil
  let rc = sqlite3_prepare_v2(self.db, statement.cstring, -1, addr stmt, addr tail)
  if rc != SQLITE_OK:
    raise self.lastError(rc, statement)
  if stmt.isNil:
    raise newDbError("SQL statement is empty", 0, statement)
  try:
    if not tail.isNil and not onlyWhitespaceAndComments($tail):
      raise newDbError("Only one SQL statement can be executed at a time",
                       0, statement)
    result = sqlite3_stmt_readonly(stmt) != 0
  finally:
    let finalRc = sqlite3_finalize(stmt)
    if finalRc != SQLITE_OK and getCurrentException().isNil:
      raise self.lastError(finalRc, statement)

method version*(self: SqliteDriver): string =
  "SQLite " & $sqlite3_libversion()

method readSchema*(self: SqliteDriver): Schema =
  if not self.isOpen():
    raise newDbError("No database is open")

  var tableList = initTable[string, TableListEntry]()
  let listed = self.runInternal("PRAGMA table_list", @[], 100000)
  for row in listed.rows:
    if row.len >= 6 and row[0].textVal == "main":
      tableList[row[1].textVal] = TableListEntry(
        kind: row[2].textVal,
        withoutRowid: row[4].intVal != 0,
        strict: row[5].intVal != 0)

  var indexSql = initTable[string, string]()
  let objects = self.runInternal("""
    SELECT type, name, tbl_name, COALESCE(sql, '')
    FROM sqlite_master
    WHERE type IN ('table', 'view', 'index', 'trigger')
      AND name NOT LIKE 'sqlite_%'
    ORDER BY name
  """, @[], 100000)

  var indexNames: seq[(string, string)] # name, table
  var triggerRows: seq[(string, string, string)]
  for row in objects.rows:
    let kind = row[0].textVal
    let name = row[1].textVal
    let tableName = row[2].textVal
    let sql = row[3].textVal
    case kind
    of "table", "view":
      if kind == "table" and tableList.hasKey(name) and tableList[name].kind == "shadow":
        continue # FTS/virtual-table shadow storage is not a user table
      var table = TableInfo(name: name, isView: kind == "view", sql: sql)
      if tableList.hasKey(name):
        let meta = tableList[name]
        table.withoutRowid = meta.withoutRowid
        table.strict = meta.strict
        table.virtual = meta.kind == "virtual"
      else:
        table.withoutRowid = hasWithoutRowid(sql)
        table.strict = hasStrict(sql)
        table.virtual = sql.strip().toUpperAscii().startsWith("CREATE VIRTUAL TABLE")
      if not table.isView:
        table.checks = extractCheckExpressions(sql)

      let safeName = quoteIdent(name)
      let columns = self.runInternal("PRAGMA table_xinfo(" & safeName & ")", @[], 10000)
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
        if not table.isView:
          var dataType: cstring
          var collSeq: cstring
          let metaRc = sqlite3_table_column_metadata(
            self.db, "main".cstring, name.cstring, info.name.cstring,
            addr dataType, addr collSeq, nil, nil, nil)
          if metaRc == SQLITE_OK and not collSeq.isNil:
            info.collation = $collSeq
        if info.hidden: table.hiddenColumns.add(info)
        else: table.columns.add(info)

      let fks = self.runInternal("PRAGMA foreign_key_list(" & safeName & ")", @[], 10000)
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
      if table.isView: result.views.add(table) else: result.tables.add(table)
    of "index":
      indexNames.add((name, tableName))
      indexSql[name] = sql
    of "trigger":
      triggerRows.add((name, tableName, sql))
    else: discard

  for (name, tableName) in indexNames:
    var info = IndexInfo(name: name, tableName: tableName)
    info.sql = indexSql.getOrDefault(name, "")
    info.columns = @[]
    info.expressions = @[]
    let terms = extractIndexTerms(info.sql)
    let safeName = quoteIdent(name)
    let idx = self.runInternal("PRAGMA index_info(" & safeName & ")", @[], 10000)
    for row in idx.rows:
      # seqno, cid, name (name is NULL for expression-index terms)
      let seqno = int(row[0].intVal)
      if row[2].isNull:
        if seqno >= 0 and seqno < terms.len: info.expressions.add terms[seqno]
        else: info.expressions.add "<expression>"
      else:
        info.columns.add row[2].textVal
    let list = self.runInternal("PRAGMA index_list(" & quoteIdent(tableName) & ")", @[], 10000)
    for row in list.rows:
      if row[1].textVal == name:
        info.unique = row[2].intVal != 0
        info.partial = row[4].intVal != 0
        break
    result.indexes.add(info)

  for (name, tableName, sql) in triggerRows:
    result.triggers.add(TriggerInfo(name: name, tableName: tableName, sql: sql))
