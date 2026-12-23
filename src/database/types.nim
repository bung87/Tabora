## Domain types shared by every database driver and the presentation layer.
## No driver or UI framework types are imported here.

import std/[algorithm, strutils]

type
  DriverKind* = enum
    dkSQLite = "SQLite"
    dkLibSQL = "libSQL"
    dkDuckDB = "DuckDB"
    dkTurso = "Turso"

  DbValueKind* = enum
    dbNull, dbInteger, dbFloat, dbText, dbBlob

  DbValue* = object
    case kind*: DbValueKind
    of dbNull:
      discard
    of dbInteger:
      intVal*: int64
    of dbFloat:
      floatVal*: float64
    of dbText:
      textVal*: string
    of dbBlob:
      blobVal*: seq[byte]

  DbError* = object of CatchableError
    code*: int
    sql*: string

  ColumnInfo* = object
    name*: string
    declaredType*: string
    notNull*: bool
    defaultValue*: string
    primaryKeyOrder*: int       ## 0 = not part of the primary key, 1..n = key order
    foreignKey*: string         ## display form, e.g. "orders.user_id"
    generated*: bool            ## computed by SQLite; shown but never written directly
    collation*: string          ## explicit/default collation sequence name
    hidden*: bool               ## hidden virtual-table column (not returned by *)

  ForeignKeyInfo* = object
    fromColumn*: string
    toTable*: string
    toColumn*: string
    onUpdate*: string
    onDelete*: string

  TableInfo* = object
    name*: string
    isView*: bool
    sql*: string
    withoutRowid*: bool
    strict*: bool
    virtual*: bool
    columns*: seq[ColumnInfo]
    hiddenColumns*: seq[ColumnInfo]  ## hidden virtual-table columns
    checks*: seq[string]             ## CHECK constraint expressions
    foreignKeys*: seq[ForeignKeyInfo]

  IndexInfo* = object
    name*: string
    tableName*: string
    unique*: bool
    partial*: bool
    columns*: seq[string]
    expressions*: seq[string]    ## expression-index terms (columns with NULL name)
    sql*: string

  TriggerInfo* = object
    name*: string
    tableName*: string
    sql*: string

  Schema* = object
    tables*: seq[TableInfo]
    views*: seq[TableInfo]
    indexes*: seq[IndexInfo]
    triggers*: seq[TriggerInfo]

  SqlResult* = object
    columns*: seq[string]
    rows*: seq[seq[DbValue]]
    elapsedMs*: float
    truncated*: bool
    changes*: int
    lastInsertRowid*: int64

proc `$`*(value: DbValue): string =
  case value.kind
  of dbNull: "NULL"
  of dbInteger: $value.intVal
  of dbFloat: $value.floatVal
  of dbText: value.textVal
  of dbBlob: "<BLOB " & $value.blobVal.len & " bytes>"

proc display*(value: DbValue): string =
  ## Single-line text for dense grids. The underlying value is never modified.
  case value.kind
  of dbNull: result = "NULL"
  of dbInteger: result = $value.intVal
  of dbFloat: result = $value.floatVal
  of dbText:
    result = value.textVal
    result = result.replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
  of dbBlob: result = "<BLOB " & $value.blobVal.len & " bytes>"

proc dbNullValue*(): DbValue = DbValue(kind: dbNull)
proc dbInt*(value: int64): DbValue = DbValue(kind: dbInteger, intVal: value)
proc dbFloat*(value: float64): DbValue = DbValue(kind: dbFloat, floatVal: value)
proc dbText*(value: string): DbValue = DbValue(kind: dbText, textVal: value)
proc dbBlob*(value: seq[byte]): DbValue = DbValue(kind: dbBlob, blobVal: value)

proc isNull*(value: DbValue): bool {.inline.} = value.kind == dbNull

proc parseDbValue*(column: ColumnInfo, text: string, explicitNull: bool,
                   kind: DriverKind = dkSQLite): DbValue =
  ## Convert editor text using the column's declared affinity. Raises ValueError
  ## for malformed input; callers present that as a validation error.
  if explicitNull or text.len == 0:
    return dbNullValue()

  let t = column.declaredType.toUpperAscii()
  if kind == dkDuckDB:
    # DuckDB has exact decimal, hugeint and boolean types that do not fit the
    # 64-bit integer / float64 value model without losing precision.
    if "HUGEINT" in t or "DECIMAL" in t or "NUMERIC" in t or
       "BOOL" in t or "DATE" in t or "TIME" in t or "UUID" in t or
       "INTERVAL" in t or "LIST" in t or "STRUCT" in t or "MAP" in t:
      return dbText(text)
    if "UTINYINT" in t or "USMALLINT" in t or "UINTEGER" in t or "UBIGINT" in t:
      let u = parseBiggestUInt(text)
      if u <= uint64(high(int64)):
        return dbInt(int64(u))
      return dbText(text)
  if "INT" in t:
    return dbInt(int64(parseBiggestInt(text)))
  if "REAL" in t or "FLOA" in t or "DOUB" in t or "NUMERIC" in t or "DECIMAL" in t:
    return dbFloat(parseFloat(text))
  dbText(text)

proc elapsedMs*(started: float, ended: float): float =
  (ended - started) * 1000.0

proc newDbError*(message: string, code: int = 0, sql: string = ""): ref DbError =
  var e = newException(DbError, message)
  e.code = code
  e.sql = sql
  e

proc redactSecret*(message, secret: string): string =
  ## Keep credentials out of messages shown or logged by the application.
  if message.len == 0 or secret.len == 0: return message
  message.replace(secret, "[redacted]")

proc isSupportedTursoUrl*(url: string): bool =
  ## Remote libSQL URLs accepted by libsql-c: libsql://, http(s):// and ws(s)://.
  let value = url.strip()
  for scheme in ["libsql://", "https://", "http://", "ws://", "wss://"]:
    if value.len > scheme.len and value[0 ..< scheme.len].toLowerAscii() == scheme:
      return true
  false

proc schemaTable*(schema: Schema, name: string): TableInfo =
  for t in schema.tables:
    if t.name == name: return t
  for v in schema.views:
    if v.name == name: return v
  TableInfo()

proc primaryKeyColumns*(table: TableInfo): seq[string] =
  var keys: seq[(int, string)]
  for c in table.columns:
    if c.primaryKeyOrder > 0:
      keys.add((c.primaryKeyOrder, c.name))
  keys.sort(proc(a, b: (int, string)): int = cmp(a[0], b[0]))
  for k in keys: result.add k[1]

proc keyExpressionFor*(table: TableInfo, kind: DriverKind): string =
  ## SQL expression used to address a row. Empty means the table cannot be edited
  ## safely through this UI. Rowid is a SQLite/libSQL concept; DuckDB has no
  ## stable rowid, so only a single-column primary key is editable there.
  if table.isView: return ""
  case kind
  of dkSQLite, dkLibSQL, dkTurso:
    if not table.withoutRowid:
      return "rowid"
  of dkDuckDB:
    discard
  let pks = table.primaryKeyColumns()
  if pks.len == 1:
    return "\"" & pks[0].replace("\"", "\"\"") & "\""
  ""

proc keyExpression*(table: TableInfo): string =
  ## SQLite-compatible default kept for the shared browse helpers.
  keyExpressionFor(table, dkSQLite)

proc hasEditableKey*(table: TableInfo): bool = keyExpression(table).len > 0
proc hasEditableKey*(table: TableInfo, kind: DriverKind): bool =
  keyExpressionFor(table, kind).len > 0
