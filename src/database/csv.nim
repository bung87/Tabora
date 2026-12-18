## CSV encoding and parsing (RFC 4180 style). Pure functions, no DB or UI imports.

import std/strutils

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
