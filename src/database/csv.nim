## CSV encoding and parsing (RFC 4180 style). Pure functions, no DB or UI imports.

import std/[strutils, math]

type
  CsvColumnType* = enum
    cctText = "TEXT"
    cctInteger = "INTEGER"
    cctReal = "REAL"

  CsvImportOptions* = object
    hasHeader*: bool = true
    inferTypes*: bool = true

proc inferCsvColumnType*(rows: seq[seq[string]], column: int,
                         startRow: int): CsvColumnType =
  ## Choose TEXT, INTEGER or REAL from the non-empty cells in a column.
  ## Leading-zero integers stay TEXT so codes such as "007" are preserved.
  var sawValue = false
  var sawInt = false
  var sawReal = false
  for r in startRow ..< rows.len:
    if column < 0 or column >= rows[r].len: continue
    let cell = rows[r][column]
    if cell.strip().len == 0: continue
    sawValue = true
    let trimmed = cell.strip()
    var isInt = false
    try:
      discard parseBiggestInt(trimmed)
      isInt = true
    except ValueError:
      discard
    if isInt:
      if trimmed.len > 1 and trimmed[0] == '0': return cctText
      if trimmed.len > 2 and trimmed[0] == '-' and trimmed[1] == '0': return cctText
      sawInt = true
      continue
    var isReal = false
    try:
      let f = parseFloat(trimmed)
      isReal = classify(f) notin {fcNan, fcInf, fcNegInf}
    except ValueError:
      discard
    if isReal:
      sawReal = true
    else:
      return cctText
  if not sawValue: cctText
  elif sawReal: cctReal
  elif sawInt: cctInteger
  else: cctText

proc csvField(field: string): string =
  var needsQuotes = false
  for ch in field:
    if ch in {',', '"', '\r', '\n'}:
      needsQuotes = true
      break
  if not needsQuotes: return field
  result = "\""
  for ch in field:
    if ch == '"': result.add "\"\""
    else: result.add ch
  result.add "\""

proc formatCsvRow*(fields: seq[string]): string =
  var parts: seq[string]
  for field in fields: parts.add csvField(field)
  result = parts.join(",")

proc parseCsv*(text: string): seq[seq[string]] =
  ## Parse CSV text into rows of fields. Quoted fields may contain commas,
  ## quotes (doubled) and newlines. Raises ValueError on malformed quoting.
  var rows: seq[seq[string]]
  if text.len == 0: return rows
  var row: seq[string]
  var field = ""
  var inQuotes = false
  var afterQuote = false
  var fieldStarted = false
  var i = 0

  proc endField() =
    row.add field
    field = ""
    afterQuote = false
    fieldStarted = false

  proc endRow() =
    endField()
    rows.add row
    row = @[]

  while i < text.len:
    let ch = text[i]
    if inQuotes:
      if ch == '"':
        if i + 1 < text.len and text[i + 1] == '"':
          field.add '"'
          i += 2
          continue
        inQuotes = false
        afterQuote = true
        inc i
        continue
      field.add ch
      inc i
      continue

    if afterQuote:
      if ch == ',': endField(); inc i
      elif ch == '\r':
        if i + 1 < text.len and text[i + 1] == '\n': inc i
        endRow(); inc i
      elif ch == '\n': endRow(); inc i
      elif ch in {' ', '\t'}: inc i
      else:
        raise newException(ValueError,
          "Unexpected character after closing quote at offset " & $i)
      continue

    case ch
    of '"':
      if field.len > 0 or fieldStarted:
        raise newException(ValueError, "Unexpected quote in unquoted field at offset " & $i)
      inQuotes = true
      fieldStarted = true
      inc i
    of ',':
      endField()
      inc i
    of '\r':
      if i + 1 < text.len and text[i + 1] == '\n': inc i
      endRow()
      inc i
    of '\n':
      endRow()
      inc i
    else:
      field.add ch
      fieldStarted = true
      inc i

  if inQuotes:
    raise newException(ValueError, "Unterminated quoted field")
  if field.len > 0 or fieldStarted or row.len > 0 or afterQuote:
    endRow()
  result = rows
