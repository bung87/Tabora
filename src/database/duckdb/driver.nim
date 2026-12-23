## DuckDB driver backed by the `duckdb` Nimble package's C API bindings
## (https://github.com/nimbase/duckdb-nim, MIT) and libduckdb 1.5.2.
## DuckDB has its own transaction/model semantics; no SQLite calls are used here.

import std/[os, strutils, times, tables, algorithm, sequtils]
import duckdb/bindings
import ../[driver, types, sqlite_sql]

type
  DuckDbDriver* = ref object of DatabaseDriver
    db: duckdb_database
    conn: duckdb_connection
    active: bool
    inTx: bool

proc newDuckDbDriver*(): DuckDbDriver =
  DuckDbDriver(kind: dkDuckDB, busyTimeoutMs: DefaultBusyTimeoutMs,
               queryTimeoutMs: DefaultQueryTimeoutMs,
               capabilities: duckdbCapabilities())

proc errorResult(res: ptr duckdb_result, statement: string): ref DbError =
  var message = "DuckDB query failed"
  let p = duckdb_result_error(res)
  if not p.isNil and p[0] != '\0':
    message = "DuckDB error: " & $p
  newDbError(message.strip(), 0, statement)

proc errorPrepare(stmt: duckdb_prepared_statement, statement: string): ref DbError =
  var message = "DuckDB prepare failed"
  let p = duckdb_prepare_error(stmt)
  if not p.isNil and p[0] != '\0':
    message = "DuckDB error: " & $p
  newDbError(message.strip(), 0, statement)

proc textAt(res: ptr duckdb_result, col, row: idx_t): string =
  let p = duckdb_value_varchar(res, col, row)
  if p.isNil: return ""
  result = $p
  duckdb_free(cast[pointer](p))

proc valueAt(res: ptr duckdb_result, col, row: idx_t): DbValue =
  if duckdb_value_is_null(res, col, row):
    return dbNullValue()
  case duckdb_column_type(res, col)
  of DUCKDB_TYPE_BOOLEAN:
    dbText(if duckdb_value_boolean(res, col, row): "true" else: "false")
  of DUCKDB_TYPE_TINYINT: dbInt(int64(duckdb_value_int8(res, col, row)))
  of DUCKDB_TYPE_SMALLINT: dbInt(int64(duckdb_value_int16(res, col, row)))
  of DUCKDB_TYPE_INTEGER: dbInt(int64(duckdb_value_int32(res, col, row)))
  of DUCKDB_TYPE_BIGINT: dbInt(duckdb_value_int64(res, col, row))
  of DUCKDB_TYPE_UTINYINT: dbInt(int64(duckdb_value_uint8(res, col, row)))
  of DUCKDB_TYPE_USMALLINT: dbInt(int64(duckdb_value_uint16(res, col, row)))
  of DUCKDB_TYPE_UINTEGER: dbInt(int64(duckdb_value_uint32(res, col, row)))
  of DUCKDB_TYPE_UBIGINT:
    let u = duckdb_value_uint64(res, col, row)
    if u <= uint64(high(int64)): dbInt(int64(u))
    else: dbText(textAt(res, col, row))
  of DUCKDB_TYPE_FLOAT: dbFloat(float64(duckdb_value_float(res, col, row)))
  of DUCKDB_TYPE_DOUBLE: dbFloat(duckdb_value_double(res, col, row))
  of DUCKDB_TYPE_BLOB:
    let blob = duckdb_value_blob(res, col, row)
    var bytes = newSeq[byte](blob.size)
    if blob.size > 0 and not blob.data.isNil:
      copyMem(addr bytes[0], blob.data, blob.size)
    dbBlob(bytes)
  else:
    # DECIMAL, HUGEINT, DATE, TIME, TIMESTAMP, UUID, LIST, STRUCT ...
    # duckdb_value_varchar renders the exact DuckDB value without precision loss.
    dbText(textAt(res, col, row))

proc isReadOnlySql(statement: string): bool =
  leadingSqlKeyword(statement) in ["SELECT", "WITH", "VALUES", "EXPLAIN",
                                   "PRAGMA", "DESCRIBE", "SHOW"]

method openWithOptions*(self: DuckDbDriver, path: string, options: OpenOptions) =
  if self.active:
    raise newDbError("A DuckDB database is already open: " & self.path)
  if path.len == 0:
    raise newDbError("Database path is empty")
  if options.createNew and options.readOnly:
    raise newDbError("Cannot create a new database in read-only mode")
  if options.busyTimeoutMs < 0 or options.queryTimeoutMs < 0:
    raise newDbError("Busy and query timeouts must be zero or greater")
  if options.uri:
    raise newDbError("DuckDB driver does not support SQLite URI filenames")

  let memory = path == ":memory:"
  if not memory:
    if options.createNew:
      if fileExists(path):
        raise newDbError("File already exists: " & path)
    elif not fileExists(path):
      raise newDbError("Database file not found: " & path)

  var config: duckdb_config
  var configCreated = false
  var database: duckdb_database
  var connection: duckdb_connection
  var outError: cstring = nil
  try:
    if options.readOnly:
      if duckdb_create_config(addr config) != 0:
        raise newDbError("Could not create DuckDB configuration")
      configCreated = true
      if duckdb_set_config(config, "access_mode", "READ_ONLY") != 0:
        raise newDbError("Could not set DuckDB read-only access mode")
    if duckdb_open_ext(path.cstring, addr database, config, addr outError) != 0:
      var message = "Could not open DuckDB database: " & path
      if not outError.isNil and outError[0] != '\0':
        message = "DuckDB error: " & $outError
      raise newDbError(message.strip(), 0, path)
    if duckdb_connect(database, addr connection) != 0:
      raise newDbError("Could not connect to DuckDB database: " & path)
  finally:
    if not outError.isNil: duckdb_free(cast[pointer](outError))
    if configCreated: duckdb_destroy_config(addr config)

  self.db = database
  self.conn = connection
  self.active = true
  self.inTx = false
  self.path = path
  self.readOnly = options.readOnly
  self.busyTimeoutMs = options.busyTimeoutMs
  self.queryTimeoutMs = options.queryTimeoutMs

method open*(self: DuckDbDriver, path: string, createNew: bool) =
  self.openWithOptions(path, OpenOptions(createNew: createNew))

method isOpen*(self: DuckDbDriver): bool = self.active

method close*(self: DuckDbDriver) =
  if not self.active: return
  var rollbackError: ref DbError = nil
  if self.inTx:
    try:
      discard self.runSql("ROLLBACK", @[], 0)
    except DbError as e:
      rollbackError = e
  duckdb_disconnect(addr self.conn)
  duckdb_close(addr self.db)
  self.conn = duckdb_connection()
  self.db = duckdb_database()
  self.active = false
  self.inTx = false
  self.path = ""
  self.readOnly = false
  if rollbackError != nil: raise rollbackError

method inTransaction*(self: DuckDbDriver): bool = self.inTx

method beginTransaction*(self: DuckDbDriver) =
  discard self.runSql("BEGIN TRANSACTION", @[], 0)
  self.inTx = true

method commitTransaction*(self: DuckDbDriver) =
  discard self.runSql("COMMIT", @[], 0)
  self.inTx = false

method rollbackTransaction*(self: DuckDbDriver) =
  discard self.runSql("ROLLBACK", @[], 0)
  self.inTx = false

method interrupt*(self: DuckDbDriver) =
  if self.active:
    duckdb_interrupt(self.conn)

method isReadOnlyStatement*(self: DuckDbDriver, statement: string): bool =
  isReadOnlySql(statement)

method version*(self: DuckDbDriver): string =
  if self.active:
    return "DuckDB " & $duckdb_library_version()
  "DuckDB"

method runSql*(self: DuckDbDriver, statement: string, params: seq[DbValue],
               maxRows: int): SqlResult =
  if not self.active:
    raise newDbError("No DuckDB database is open", 0, statement)
  if statement.strip().len == 0:
    raise newDbError("SQL statement is empty", 0, statement)
  if hasMultipleStatements(statement):
    raise newDbError("Only one statement is accepted at a time", 0, statement)
  if self.readOnly and not isReadOnlySql(statement):
    raise newDbError("The DuckDB database is open read-only", 0, statement)

  let started = epochTime()
  let kw = leadingSqlKeyword(statement)
  let wantRows = kw in ["SELECT", "WITH", "VALUES", "EXPLAIN", "PRAGMA",
                        "DESCRIBE", "SHOW"] or
                 statement.toUpperAscii().contains(" RETURNING ")
  var stmt: duckdb_prepared_statement
  var hasStmt = false
  var res: duckdb_result
  try:
    if duckdb_prepare(self.conn, statement.cstring, addr stmt) != 0:
      let err = errorPrepare(stmt, statement)
      if hasStmt: duckdb_destroy_prepare(addr stmt)
      raise err
    hasStmt = true
    let expected = int(duckdb_nparams(stmt))
    if expected != params.len:
      duckdb_destroy_prepare(addr stmt)
      raise newDbError("Expected " & $expected & " parameters, got " &
                       $params.len, 0, statement)
    for i, param in params:
      let idx = idx_t(i + 1)
      let st = case param.kind
        of dbNull: duckdb_bind_null(stmt, idx)
        of dbInteger: duckdb_bind_int64(stmt, idx, param.intVal)
        of dbFloat: duckdb_bind_double(stmt, idx, param.floatVal)
        of dbText: duckdb_bind_varchar_length(stmt, idx, param.textVal.cstring,
                                              idx_t(param.textVal.len))
        of dbBlob:
          if param.blobVal.len > 0:
            duckdb_bind_blob(stmt, idx, unsafeAddr param.blobVal[0],
                             idx_t(param.blobVal.len))
          else:
            duckdb_bind_blob(stmt, idx, nil, 0)
      if st != 0:
        let msg = if not duckdb_prepare_error(stmt).isNil:
                    $duckdb_prepare_error(stmt)
                  else: "DuckDB parameter binding failed"
        duckdb_destroy_prepare(addr stmt)
        raise newDbError(msg.strip(), 0, statement)

    if duckdb_execute_prepared(stmt, addr res) != 0:
      let err = errorResult(addr res, statement)
      duckdb_destroy_result(addr res)
      duckdb_destroy_prepare(addr stmt)
      raise err

    # DuckDB returns a 1-column "Count" result for DDL/DML; expose rows only
    # for row-returning statements so execute() keeps its contract.
    if wantRows:
      let colCount = int(duckdb_column_count(addr res))
      let rowCount = int(duckdb_row_count(addr res))
      for c in 0 ..< colCount:
        result.columns.add $duckdb_column_name(addr res, idx_t(c))
      let limit = if maxRows > 0: min(rowCount, maxRows) else: rowCount
      result.truncated = limit < rowCount
      for r in 0 ..< limit:
        var row: seq[DbValue]
        for c in 0 ..< colCount:
          row.add valueAt(addr res, idx_t(c), idx_t(r))
        result.rows.add row
    result.changes = int(duckdb_rows_changed(addr res))
    case kw
    of "BEGIN": self.inTx = true
    of "COMMIT", "ROLLBACK", "END": self.inTx = false
    else: discard
  finally:
    duckdb_destroy_result(addr res)
    if hasStmt: duckdb_destroy_prepare(addr stmt)

  result.elapsedMs = (epochTime() - started) * 1000.0

proc parseParenthesized(text: string): seq[string] =
  ## Split the first parenthesized list in a CREATE/PRAGMA constraint text.
  let open = text.find('(')
  if open < 0: return
  var depth = 0
  var start = open + 1
  for i in open ..< text.len:
    if text[i] == '(': inc depth
    elif text[i] == ')':
      dec depth
      if depth == 0:
        let inner = text[start ..< i].strip()
        if inner.len > 0:
          for part in inner.split(','):
            result.add part.strip()
        return

proc parseConstraintColumns(constraintText: string): seq[string] =
  ## Extract column names from PRIMARY KEY(...) / FOREIGN KEY (...) texts.
  let paren = parseParenthesized(constraintText)
  for item in paren:
    var name = item
    let ascPos = name.toUpperAscii().find(" ASC")
    if ascPos > 0: name = name[0 ..< ascPos]
    let descPos = name.toUpperAscii().find(" DESC")
    if descPos > 0: name = name[0 ..< descPos]
    result.add name.strip().replace("\"", "")

method readSchema*(self: DuckDbDriver): Schema =
  if not self.active:
    raise newDbError("No DuckDB database is open")

  proc read(sql: string, maxRows = 100000): SqlResult =
    self.runSql(sql, @[], maxRows)

  var tables = initTable[string, TableInfo]()
  var views = initTable[string, TableInfo]()

  for row in read("""
    SELECT table_name, COALESCE(sql, '')
    FROM duckdb_tables()
    WHERE schema_name = 'main' AND NOT internal AND NOT temporary
    ORDER BY table_name
  """).rows:
    tables[row[0].textVal] = TableInfo(name: row[0].textVal, sql: row[1].textVal)

  for row in read("""
    SELECT view_name, COALESCE(sql, '')
    FROM duckdb_views()
    WHERE schema_name = 'main' AND NOT internal AND NOT temporary
    ORDER BY view_name
  """).rows:
    views[row[0].textVal] = TableInfo(name: row[0].textVal, isView: true,
                                      sql: row[1].textVal)

  for row in read("""
    SELECT table_name, column_name, data_type, is_nullable, column_default
    FROM information_schema.columns
    WHERE table_schema = 'main'
    ORDER BY table_name, ordinal_position
  """).rows:
    let tableName = row[0].textVal
    var info = ColumnInfo(
      name: row[1].textVal,
      declaredType: row[2].textVal,
      notNull: row[3].textVal.toUpperAscii() == "NO")
    if row.len > 4 and not row[4].isNull:
      info.defaultValue = row[4].textVal
    if tables.hasKey(tableName):
      tables[tableName].columns.add info
    elif views.hasKey(tableName):
      views[tableName].columns.add info

  for row in read("""
    SELECT table_name, constraint_type, constraint_text, expression,
           referenced_table
    FROM duckdb_constraints()
    WHERE schema_name = 'main'
    ORDER BY table_name, constraint_index
  """).rows:
    let tableName = row[0].textVal
    if not tables.hasKey(tableName): continue
    let constraintType = row[1].textVal.toUpperAscii()
    let constraintText = row[2].textVal
    case constraintType
    of "PRIMARY KEY":
      var order = 1
      for colName in parseConstraintColumns(constraintText):
        for col in tables[tableName].columns.mitems:
          if col.name == colName:
            col.primaryKeyOrder = order
            col.notNull = true
        inc order
    of "FOREIGN KEY":
      let cols = parseConstraintColumns(constraintText)
      let toTable = row[4].textVal
      let refNames: seq[string] =
        if toTable.len > 0 and "REFERENCES " in constraintText:
          let tail = constraintText[constraintText.find("REFERENCES ") + 11 .. ^1]
          parseParenthesized(tail)
        else: @[]
      for i, colName in cols:
        var fk = ForeignKeyInfo(fromColumn: colName, toTable: toTable,
                                toColumn: if i < refNames.len: refNames[i] else: "")
        tables[tableName].foreignKeys.add fk
        for col in tables[tableName].columns.mitems:
          if col.name == colName:
            col.foreignKey = toTable & "(" &
              (if fk.toColumn.len > 0: fk.toColumn else: "PK") & ")"
    of "CHECK":
      let expr = if not row[3].isNull and row[3].textVal.len > 0:
                   row[3].textVal
                 else: constraintText
      tables[tableName].checks.add expr
    else: discard

  for row in read("""
    SELECT index_name, table_name, is_unique, expressions, COALESCE(sql, '')
    FROM duckdb_indexes()
    WHERE schema_name = 'main'
    ORDER BY index_name
  """).rows:
    var info = IndexInfo(
      name: row[0].textVal,
      tableName: row[1].textVal,
      unique: row[2].textVal == "true")
    let expr = row[3].textVal.strip()
    if expr.len > 0:
      for part in parseParenthesized("(" & expr & ")"):
        info.expressions.add part
    info.sql = row[4].textVal
    result.indexes.add info

  for name in sorted(tables.keys.toSeq()): result.tables.add tables[name]
  for name in sorted(views.keys.toSeq()): result.views.add views[name]
