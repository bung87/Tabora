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

proc newSqliteDriver*(): SqliteDriver =
  result = SqliteDriver(kind: dkSQLite)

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

proc runInternal(self: SqliteDriver, statement: string, params: seq[DbValue],
                 maxRows: int): SqlResult =
  if self.db.isNil:
    raise newDbError("No SQLite database is open", 0, statement)
  if statement.strip().len == 0:
    raise newDbError("SQL statement is empty", 0, statement)

  let started = epochTime()
  var stmt: Stmt = nil
  var tail: cstring = nil
  let prepared = sqlite3_prepare_v2(self.db, statement.cstring, -1,
                                    addr stmt, addr tail)
  if prepared != SQLITE_OK:
    raise self.lastError(prepared, statement)
  if stmt.isNil:
    raise newDbError("SQL statement is empty", 0, statement)

  var finalizeRc: cint = SQLITE_OK
  try:
    if not tail.isNil and not onlyWhitespaceAndComments($tail):
      raise newDbError("Only one SQL statement can be executed at a time",
                       0, statement)

    let expectedParams = int(sqlite3_bind_parameter_count(stmt))
    if params.len != expectedParams:
      raise newDbError("SQL statement expects " & $expectedParams &
                       " parameter(s) but " & $params.len & " were provided",
                       0, statement)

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
          raise self.lastError(stepRc, statement)
      else:
        if stepRc != SQLITE_DONE:
          raise self.lastError(stepRc, statement)

      result.changes = int(sqlite3_changes(self.db))
      result.lastInsertRowid = sqlite3_last_insert_rowid(self.db)
    result.elapsedMs = (epochTime() - started) * 1000.0
  finally:
    if not stmt.isNil:
      finalizeRc = sqlite3_finalize(stmt)
    if finalizeRc != SQLITE_OK and getCurrentException().isNil:
      raise self.lastError(finalizeRc, statement)

method open*(self: SqliteDriver, path: string, createNew: bool) =
  if not self.db.isNil:
    raise newDbError("A SQLite database is already open: " & self.path)
  if path.len == 0:
    raise newDbError("Database path is empty")
  if createNew:
    if fileExists(path):
      raise newDbError("File already exists: " & path)
  else:
    if not fileExists(path):
      raise newDbError("Database file not found: " & path)

  var db: Sqlite3 = nil
  let flags =
    if createNew: SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE
    else: SQLITE_OPEN_READWRITE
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

  try:
    discard sqlite3_busy_timeout(self.db, 5000)
    discard self.runInternal("PRAGMA foreign_keys = ON", @[], 0)
    # macOS ships SQLite with legacy ALTER TABLE RENAME behavior; use the
    # modern semantics so renaming a table updates views, triggers and FKs.
    discard self.runInternal("PRAGMA legacy_alter_table = OFF", @[], 0)
    # Opening a text file succeeds in SQLite; force a schema read so that
    # "not a database" is reported at open time rather than on the first tab.
    discard self.runInternal("PRAGMA schema_version", @[], 1)
  except DbError:
    self.db = nil
    self.path = ""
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
  let db = self.db
  self.db = nil
  let path = self.path
  self.path = ""
  let rc = sqlite3_close_v2(db)
  if rollbackError != nil:
    raise rollbackError
  if rc != SQLITE_OK:
    raise newDbError("Could not close SQLite database: " & path, int(rc), "")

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
      var table = TableInfo(name: name, isView: kind == "view", sql: sql)
      table.withoutRowid = hasWithoutRowid(sql)

      let safeName = quoteIdent(name)
      let columns = self.runInternal("PRAGMA table_xinfo(" & safeName & ")", @[], 10000)
      for col in columns.rows:
        let hidden = int(col[6].intVal)
        if hidden == 1: continue # hidden virtual-table column, not shown by *
        var info = ColumnInfo()
        info.name = col[1].textVal
        info.declaredType = col[2].textVal
        info.notNull = col[3].intVal != 0
        if not col[4].isNull: info.defaultValue = col[4].display()
        info.primaryKeyOrder = int(col[5].intVal)
        info.generated = hidden == 2 or hidden == 3
        table.columns.add(info)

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
    let safeName = quoteIdent(name)
    let idx = self.runInternal("PRAGMA index_info(" & safeName & ")", @[], 10000)
    for row in idx.rows:
      # seqno, cid, name
      if not row[2].isNull: info.columns.add(row[2].textVal)
    let list = self.runInternal("PRAGMA index_list(" & quoteIdent(tableName) & ")", @[], 10000)
    for row in list.rows:
      if row[1].textVal == name:
        info.unique = row[2].intVal != 0
        info.partial = row[4].intVal != 0
        break
    result.indexes.add(info)

  for (name, tableName, sql) in triggerRows:
    result.triggers.add(TriggerInfo(name: name, tableName: tableName, sql: sql))
