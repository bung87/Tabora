## CSV encoding and parsing (RFC 4180 style). Pure functions, no DB or UI imports.

import std/[strutils, math, unicode, sequtils]

type
  CsvColumnType* = enum
    cctText = "TEXT"
    cctInteger = "INTEGER"
    cctReal = "REAL"

  CsvImportOptions* = object
    hasHeader*: bool = true
    inferTypes*: bool = true
    delimiter*: char = ','
    encoding*: string = "utf-8"
    mapping*: string = ""

  CsvExportOptions* = object
    delimiter*: char = ','
    includeHeader*: bool = true
    encoding*: string = "utf-8"

  CsvMappingResult* = object
    columns*: seq[string]
    types*: seq[CsvColumnType]
    sourceIndices*: seq[int]
    error*: string

proc normalizeCsvEncoding*(encoding: string): string =
  let e = encoding.strip().toLowerAscii().replace("_", "-")
  if e in ["", "utf8", "utf-8"]: "utf-8"
  elif e in ["latin1", "latin-1", "iso-8859-1", "iso8859-1"]: "latin-1"
  else: ""

proc decodeCsvBytes*(text, encoding: string): string =
  case normalizeCsvEncoding(encoding)
  of "latin-1":
    result = newStringOfCap(text.len + text.len div 4)
    for ch in text:
      let b = ord(ch)
      if b < 0x80:
        result.add ch
      else:
        result.add char(0xC0 or (b shr 6))
        result.add char(0x80 or (b and 0x3F))
  else:
    result = text
    if result.len >= 3 and result[0] == '\xEF' and result[1] == '\xBB' and
       result[2] == '\xBF':
      result = result[3 .. ^1]

proc encodeCsvText*(text, encoding: string): string =
  if normalizeCsvEncoding(encoding) != "latin-1":
    return text
  for r in text.runes:
    let cp = int(r)
    if cp <= 0xFF: result.add char(cp)
    else: result.add '?'

proc resolveCsvMapping*(mapping: string, sourceColumns: seq[string],
                        sourceTypes: seq[CsvColumnType]): CsvMappingResult =
  if sourceColumns.len != sourceTypes.len:
    return CsvMappingResult(error: "CSV column/type count mismatch")
  if mapping.strip().len == 0:
    return CsvMappingResult(columns: sourceColumns, types: sourceTypes,
                            sourceIndices: toSeq(0 ..< sourceColumns.len))
  let specs = mapping.split(',')
  if specs.len > sourceColumns.len:
    return CsvMappingResult(error: "Column mapping has more entries than source columns")
  var used: seq[string]
  for i, raw in specs:
    let spec = raw.strip()
    if spec.len == 0: continue # skip this source column
    var name = spec
    var colType = sourceTypes[i]
    let colon = spec.find(':')
    if colon >= 0:
      name = spec[0 ..< colon].strip()
      let typeText = spec[colon + 1 .. ^1].strip().toUpperAscii()
      case typeText
      of "TEXT": colType = cctText
      of "INTEGER", "INT": colType = cctInteger
      of "REAL", "FLOAT", "DOUBLE": colType = cctReal
      else:
        return CsvMappingResult(error: "Unknown mapped type for column " & $i & ": " & typeText)
    if name.len == 0:
      return CsvMappingResult(error: "Mapped column name is empty at position " & $i)
    for existing in used:
      if existing.toLowerAscii() == name.toLowerAscii():
        return CsvMappingResult(error: "Duplicate mapped column name: " & name)
    used.add name
    result.columns.add name
    result.types.add colType
    result.sourceIndices.add i

type
  CsvCellClass* = enum
    cccEmpty, cccInteger, cccReal, cccText

proc classifyCsvCell*(cell: string): CsvCellClass =
  let trimmed = cell.strip()
  if trimmed.len == 0: return cccEmpty
  var isInt = false
  try:
    discard parseBiggestInt(trimmed)
    isInt = true
  except ValueError:
    discard
  if isInt:
    if trimmed.len > 1 and trimmed[0] == '0': return cccText
    if trimmed.len > 2 and trimmed[0] == '-' and trimmed[1] == '0': return cccText
    return cccInteger
  try:
    let f = parseFloat(trimmed)
    if classify(f) notin {fcNan, fcInf, fcNegInf}: return cccReal
  except ValueError:
    discard
  cccText

proc inferCsvColumnType*(rows: seq[seq[string]], column: int,
                         startRow: int): CsvColumnType =
  ## Choose TEXT, INTEGER or REAL from the non-empty cells in a column.
  ## Leading-zero integers stay TEXT so codes such as "007" are preserved.
  var sawValue = false
  var sawInt = false
  var sawReal = false
  for r in startRow ..< rows.len:
    if column < 0 or column >= rows[r].len: continue
    let kind = classifyCsvCell(rows[r][column])
    if kind == cccEmpty: continue
    sawValue = true
    case kind
    of cccText: return cctText
    of cccInteger: sawInt = true
    of cccReal: sawReal = true
    of cccEmpty: discard
  if not sawValue: cctText
  elif sawReal: cctReal
  elif sawInt: cctInteger
  else: cctText

proc csvField(field: string, delimiter: char = ','): string =
  var needsQuotes = false
  for ch in field:
    if ch == delimiter or ch in {'"', '\r', '\n'}:
      needsQuotes = true
      break
  if not needsQuotes: return field
  result = "\""
  for ch in field:
    if ch == '"': result.add "\"\""
    else: result.add ch
  result.add "\""

proc formatCsvRow*(fields: seq[string], delimiter = ','): string =
  var parts: seq[string]
  for field in fields: parts.add csvField(field, delimiter)
  result = parts.join($delimiter)

proc parseCsv*(text: string, delimiter = ','): seq[seq[string]] =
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
      if ch == delimiter: endField(); inc i
      elif ch == '\r':
        if i + 1 < text.len and text[i + 1] == '\n': inc i
        endRow(); inc i
      elif ch == '\n': endRow(); inc i
      elif ch in {' ', '\t'}: inc i
      else:
        raise newException(ValueError,
          "Unexpected character after closing quote at offset " & $i)
      continue

    if ch == '"':
      if field.len > 0 or fieldStarted:
        raise newException(ValueError, "Unexpected quote in unquoted field at offset " & $i)
      inQuotes = true
      fieldStarted = true
      inc i
    elif ch == delimiter:
      endField()
      inc i
    elif ch == '\r':
      if i + 1 < text.len and text[i + 1] == '\n': inc i
      endRow()
      inc i
    elif ch == '\n':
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


type
  CsvStreamParser* = object
    delimiter: char
    row: seq[string]
    field: string
    inQuotes: bool
    pendingQuote: bool
    afterQuote: bool
    fieldStarted: bool
    lastWasCR: bool

proc initCsvStreamParser*(delimiter = ','): CsvStreamParser =
  CsvStreamParser(delimiter: delimiter)

proc emitField(p: var CsvStreamParser) =
  p.row.add p.field
  p.field = ""
  p.afterQuote = false
  p.fieldStarted = false

proc emitRow(p: var CsvStreamParser, sink: var seq[seq[string]]) =
  p.emitField()
  sink.add p.row
  p.row = @[]

proc feedCsv*(p: var CsvStreamParser, chunk: string,
              sink: var seq[seq[string]]): string =
  ## Incremental RFC4180 parser. Returns an error message or "".
  var i = 0
  while i < chunk.len:
    let ch = chunk[i]
    if p.lastWasCR:
      p.lastWasCR = false
      if ch == '\n':
        inc i
        continue
    if p.pendingQuote:
      p.pendingQuote = false
      if ch == '"':
        p.field.add '"'
        inc i
        continue
      p.inQuotes = false
      p.afterQuote = true
    if p.inQuotes:
      if ch == '"':
        if i + 1 < chunk.len:
          if chunk[i + 1] == '"':
            p.field.add '"'
            i += 2
            continue
          p.inQuotes = false
          p.afterQuote = true
          inc i
          continue
        p.pendingQuote = true
        inc i
        continue
      p.field.add ch
      inc i
      continue
    if p.afterQuote:
      if ch == p.delimiter:
        p.emitField()
        inc i
      elif ch == '\r':
        p.emitRow(sink)
        p.lastWasCR = true
        inc i
      elif ch == '\n':
        p.emitRow(sink)
        inc i
      elif ch in {' ', '\t'}:
        inc i
      else:
        return "Unexpected character after closing quote in streamed CSV"
      continue
    if ch == '"':
      if p.field.len > 0 or p.fieldStarted:
        return "Unexpected quote in unquoted field in streamed CSV"
      p.inQuotes = true
      p.fieldStarted = true
      inc i
    elif ch == p.delimiter:
      p.emitField()
      inc i
    elif ch == '\r':
      p.emitRow(sink)
      p.lastWasCR = true
      inc i
    elif ch == '\n':
      p.emitRow(sink)
      inc i
    else:
      p.field.add ch
      p.fieldStarted = true
      inc i
  ""

proc finishCsv*(p: var CsvStreamParser, sink: var seq[seq[string]]): string =
  if p.pendingQuote:
    p.pendingQuote = false
    p.inQuotes = false
    p.afterQuote = true
  if p.inQuotes:
    return "Unterminated quoted field in streamed CSV"
  if p.field.len > 0 or p.fieldStarted or p.row.len > 0 or p.afterQuote:
    p.emitRow(sink)
  ""