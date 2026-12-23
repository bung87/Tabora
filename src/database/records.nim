## Table browsing and single-row mutation helpers.
##
## All user values are passed through bound parameters. Identifiers come from
## the inspected schema and are quoted; they are never taken from free text.

import std/[strutils, times]
import ./driver
import ./types
import ./identifiers

type
  BrowsePage* = object
    tableName*: string
    columns*: seq[string]
    rows*: seq[seq[DbValue]]
    keys*: seq[DbValue]
    total*: int64
    page*: int
    pageSize*: int
    elapsedMs*: float
    keyExpr*: string
    readOnly*: bool

proc hasColumn(table: TableInfo, name: string): bool =
  for col in table.columns:
    if col.name == name: return true
  false

proc filterClause(table: TableInfo, filter, filterColumn: string): (string, seq[DbValue]) =
  if filter.len == 0 or table.columns.len == 0:
    return ("", @[])
  let param = dbText("%" & escapeLike(filter) & "%")
  if filterColumn.len > 0 and hasColumn(table, filterColumn):
    return (" WHERE (CAST(" & quoteIdent(filterColumn) &
            " AS TEXT) LIKE ? ESCAPE '\\')", @[param])
  var parts: seq[string]
  for col in table.columns:
    parts.add "CAST(" & quoteIdent(col.name) & " AS TEXT) LIKE ? ESCAPE '\\'"
  var params: seq[DbValue]
  for _ in table.columns: params.add param
  (" WHERE (" & parts.join(" OR ") & ")", params)

proc countRows*(db: DatabaseDriver, table: TableInfo, filter: string,
                filterColumn = ""): int64 =
  let (whereSql, params) = filterClause(table, filter, filterColumn)
  let sql = "SELECT COUNT(*) FROM " & quoteIdent(table.name) & whereSql
  let res = db.query(sql, params, 1)
  if res.rows.len == 0: return 0
  res.rows[0][0].intVal

proc orderExpression(table: TableInfo, kind: DriverKind, sortColumn: string,
                     sortDesc: bool): string =
  if sortColumn.len > 0 and hasColumn(table, sortColumn):
    result = quoteIdent(sortColumn) & (if sortDesc: " DESC" else: " ASC")
    return
  let key = keyExpressionFor(table, kind)
  if key.len > 0: return key
  if table.columns.len > 0: return quoteIdent(table.columns[0].name)
  ""

proc fetchPage*(db: DatabaseDriver, table: TableInfo, page, pageSize: int,
                filter: string, countTotal = true, filterColumn = "",
                sortColumn = "", sortDesc = false): BrowsePage =
  result.tableName = table.name
  result.page = page
  result.pageSize = pageSize
  result.keyExpr = keyExpressionFor(table, db.kind)
  result.readOnly = not hasEditableKey(table, db.kind)

  let (whereSql, filterParams) = filterClause(table, filter, filterColumn)
  let key = if result.keyExpr.len > 0: result.keyExpr else: "NULL"
  const keyAlias = "__tabora_key"
  var sql = "SELECT " & key & " AS " & quoteIdent(keyAlias) & ", * FROM " &
            quoteIdent(table.name) & whereSql
  let order = orderExpression(table, db.kind, sortColumn, sortDesc)
  if order.len > 0: sql.add " ORDER BY " & order
  sql.add " LIMIT ? OFFSET ?"

  var params = filterParams
  params.add dbInt(int64(pageSize))
  params.add dbInt(int64(page * pageSize))

  let started = epochTime()
  let pageResult = db.query(sql, params, pageSize)
  result.elapsedMs = (epochTime() - started) * 1000.0
  if pageResult.columns.len == 0:
    raise newDbError("Browse query returned no columns", 0, sql)
  for i in 1 ..< pageResult.columns.len:
    result.columns.add pageResult.columns[i]
  for raw in pageResult.rows:
    if raw.len != pageResult.columns.len:
      raise newDbError("Unexpected column count in browse result", 0, sql)
    result.keys.add raw[0]
    var row: seq[DbValue]
    for i in 1 ..< raw.len: row.add raw[i]
    result.rows.add row
  if countTotal:
    result.total = countRows(db, table, filter, filterColumn)

proc insertRow*(db: DatabaseDriver, table: TableInfo,
                values: seq[(string, DbValue)]): SqlResult =
  if table.isView:
    raise newDbError("Views cannot be edited through the data grid: " & table.name)
  if values.len == 0:
    return db.execute("INSERT INTO " & quoteIdent(table.name) & " DEFAULT VALUES")
  var names, marks: seq[string]
  var params: seq[DbValue]
  for (name, value) in values:
    names.add quoteIdent(name)
    marks.add "?"
    params.add value
  let sql = "INSERT INTO " & quoteIdent(table.name) & " (" & names.join(", ") &
            ") VALUES (" & marks.join(", ") & ")"
  db.execute(sql, params)

proc updateRow*(db: DatabaseDriver, table: TableInfo, rowKey: DbValue,
                columnName: string, value: DbValue): SqlResult =
  if table.isView:
    raise newDbError("Views cannot be edited through the data grid: " & table.name)
  let key = keyExpressionFor(table, db.kind)
  if key.len == 0:
    raise newDbError("Table has no editable row key: " & table.name)
  var known = false
  for col in table.columns:
    if col.name == columnName: known = true
  if not known:
    raise newDbError("Unknown column: " & columnName)
  let sql = "UPDATE " & quoteIdent(table.name) & " SET " & quoteIdent(columnName) &
            " = ? WHERE " & key & " = ?"
  db.execute(sql, @[value, rowKey])

proc deleteRow*(db: DatabaseDriver, table: TableInfo, rowKey: DbValue): SqlResult =
  if table.isView:
    raise newDbError("Views cannot be edited through the data grid: " & table.name)
  let key = keyExpressionFor(table, db.kind)
  if key.len == 0:
    raise newDbError("Table has no editable row key: " & table.name)
  let sql = "DELETE FROM " & quoteIdent(table.name) & " WHERE " & key & " = ?"
  db.execute(sql, @[rowKey])

proc editableColumns*(table: TableInfo): seq[ColumnInfo] =
  for c in table.columns:
    if c.generated: continue
    if c.declaredType.toUpperAscii().contains("BLOB"): continue
    result.add c
