## Pure-SQL helpers for inspecting SQLite-compatible CREATE TABLE / INDEX SQL.
## Shared by the SQLite and libSQL drivers; no C API or library types here.

import std/strutils

proc hasWithoutRowid*(sql: string): bool =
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

proc hasStrict*(sql: string): bool =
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

proc extractCheckExpressions*(sql: string): seq[string] =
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

proc extractIndexTerms*(sql: string): seq[string] =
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


proc leadingSqlKeyword*(sql: string): string =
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


proc onlyWhitespaceAndComments*(text: string): bool =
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


proc hasMultipleStatements*(sql: string): bool =
  ## True when SQL contains a second statement outside quotes, comments and
  ## CREATE TRIGGER BEGIN...END bodies. Used by drivers whose C API does not
  ## expose a prepared-statement tail pointer.
  var i = 0
  var inTrigger = false
  var triggerBody = false
  var lastWord = ""
  while i < sql.len:
    let ch = sql[i]
    case ch
    of '\'', '"', '`':
      skipSqlQuoted(sql, i)
      continue
    of '[':
      inc i
      while i < sql.len and sql[i] != ']': inc i
      if i < sql.len: inc i
      continue
    of '-':
      if i + 1 < sql.len and sql[i + 1] == '-':
        i += 2
        while i < sql.len and sql[i] != '\n': inc i
        continue
    of '/':
      if i + 1 < sql.len and sql[i + 1] == '*':
        i += 2
        while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'):
          inc i
        if i + 1 < sql.len: i += 2 else: i = sql.len
        continue
    of ';':
      if not triggerBody and not onlyWhitespaceAndComments(sql[i + 1 .. ^1]):
        return true
      inc i
      continue
    else: discard
    if isSqlWordStart(ch):
      let start = i
      inc i
      while i < sql.len and isSqlWordChar(sql[i]): inc i
      let word = sql[start ..< i].toUpperAscii()
      if word == "TRIGGER" and lastWord in ["CREATE", "TEMP", "TEMPORARY"]:
        inTrigger = true
      elif inTrigger and word == "BEGIN":
        triggerBody = true
      elif triggerBody and word == "END":
        triggerBody = false
        inTrigger = false
      lastWord = word
    else:
      inc i
  false
