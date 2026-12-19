## SQL dump formatting helpers. Pure functions shared by export/import paths;
## no driver or UI imports.

import std/strutils
import ./types

type
  SqlDumpMode* = enum
    sdmSchemaAndData
    sdmSchemaOnly
    sdmDataOnly

  SqlExportOptions* = object
    mode*: SqlDumpMode
    tables*: seq[string]  ## empty = all user tables

proc sqlStringLiteral*(value: string): string =
  ## Single-quoted SQLite text literal. Embedded quotes are doubled.
  result = "'"
  for ch in value:
    if ch == '\'': result.add "''"
    else: result.add ch
  result.add "'"

proc sqlLiteral*(value: DbValue): string =
  case value.kind
  of dbNull: result = "NULL"
  of dbInteger: result = $value.intVal
  of dbFloat: result = $value.floatVal
  of dbText: result = sqlStringLiteral(value.textVal)
  of dbBlob:
    result = "X'"
    const Hex = "0123456789ABCDEF"
    for b in value.blobVal:
      result.add Hex[int(b shr 4)]
      result.add Hex[int(b and 0x0F)]
    result.add "'"

proc terminatedSql*(sql: string): string =
  ## Ensure a stored CREATE statement ends with a semicolon for dumps.
  let trimmed = sql.strip()
  if trimmed.len == 0: return ""
  if trimmed.endsWith(";"): result = trimmed
  else: result = trimmed & ";"
