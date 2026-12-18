## SQL text helpers shared by the SQL editor and the application controller.
## Pure string processing: no database or UI framework imports.

import std/unicode

type
  RuneSpan = tuple[a, b: int]   # indices into a seq[Rune], b exclusive

proc isWs(r: Rune): bool {.inline.} =
  r == Rune(' ') or r == Rune('\t') or r == Rune('\r') or r == Rune('\n')

proc skipLineComment(r: seq[Rune], i: var int) =
  while i < r.len and r[i] != Rune('\n'): inc i

proc skipBlockComment(r: seq[Rune], i: var int) =
  i += 2
  while i + 1 < r.len and not (r[i] == Rune('*') and r[i + 1] == Rune('/')):
    inc i
  if i + 1 < r.len: i += 2
  else: i = r.len

proc skipQuoted(r: seq[Rune], i: var int, quote: Rune) =
  inc i
  while i < r.len:
    if r[i] == quote:
      if i + 1 < r.len and r[i + 1] == quote:
        i += 2
        continue
      inc i
      return
    inc i

proc skipBracket(r: seq[Rune], i: var int) =
  inc i
  while i < r.len and r[i] != Rune(']'): inc i
  if i < r.len: inc i

proc rawSpans(r: seq[Rune]): seq[RuneSpan] =
  var start = 0
  var i = 0
  while i < r.len:
    let ch = r[i]
    if ch == Rune('\''):
      skipQuoted(r, i, ch)
    elif ch == Rune('"'):
      skipQuoted(r, i, ch)
    elif ch == Rune('`'):
      skipQuoted(r, i, ch)
    elif ch == Rune('['):
      skipBracket(r, i)
    elif ch == Rune('-') and i + 1 < r.len and r[i + 1] == Rune('-'):
      skipLineComment(r, i)
    elif ch == Rune('/') and i + 1 < r.len and r[i + 1] == Rune('*'):
      skipBlockComment(r, i)
    elif ch == Rune(';'):
      result.add (start, i + 1)
      inc i
      start = i
    else:
      inc i
  if start < r.len:
    result.add (start, r.len)

proc hasCode(r: seq[Rune], a, b: int): bool =
  var i = a
  while i < b:
    let ch = r[i]
    if isWs(ch) or ch == Rune(';'):
      inc i
    elif ch == Rune('-') and i + 1 < b and r[i + 1] == Rune('-'):
      while i < b and r[i] != Rune('\n'): inc i
    elif ch == Rune('/') and i + 1 < b and r[i + 1] == Rune('*'):
      i += 2
      while i + 1 < b and not (r[i] == Rune('*') and r[i + 1] == Rune('/')): inc i
      if i + 1 < b: i += 2 else: i = b
    else:
      return true
  false

proc trimSpan(r: seq[Rune], span: RuneSpan): RuneSpan =
  var a = span.a
  var b = span.b
  while a < b and isWs(r[a]): inc a
  while b > a and isWs(r[b - 1]): dec b
  (a, b)

proc sliceRunes(r: seq[Rune], a, b: int): string =
  for i in a ..< b: result.add r[i].toUTF8

proc isWordChar(r: Rune): bool {.inline.} =
  let c = int(r)
  (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95

proc skipTrivia(r: seq[Rune], i: var int, b: int) =
  while i < b:
    if isWs(r[i]): inc i
    elif r[i] == Rune('-') and i + 1 < b and r[i + 1] == Rune('-'):
      while i < b and r[i] != Rune('\n'): inc i
    elif r[i] == Rune('/') and i + 1 < b and r[i + 1] == Rune('*'):
      i += 2
      while i + 1 < b and not (r[i] == Rune('*') and r[i + 1] == Rune('/')): inc i
      if i + 1 < b: i += 2 else: i = b
    else: break

proc nextWord(r: seq[Rune], i: var int, b: int): string =
  skipTrivia(r, i, b)
  if i >= b: return ""
  if isWordChar(r[i]):
    while i < b and isWordChar(r[i]):
      let c = int(r[i])
      result.add(if c >= 97 and c <= 122: char(c - 32) else: char(c))
      inc i
  else:
    result.add char(int(r[i]) and 0xFF)
    inc i

proc startsCreateTrigger(r: seq[Rune], a, b: int): bool =
  var i = a
  var w = nextWord(r, i, b)
  if w != "CREATE": return false
  w = nextWord(r, i, b)
  if w == "TEMP" or w == "TEMPORARY":
    w = nextWord(r, i, b)
  w == "TRIGGER"

proc updateTriggerDepth(r: seq[Rune], a, b: int,
                        depth: var int, seenBegin: var bool) =
  var i = a
  while i < b:
    let ch = r[i]
    if ch == Rune('\''):
      skipQuoted(r, i, ch)
    elif ch == Rune('"'):
      skipQuoted(r, i, ch)
    elif ch == Rune('`'):
      skipQuoted(r, i, ch)
    elif ch == Rune('['):
      skipBracket(r, i)
    elif ch == Rune('-') and i + 1 < b and r[i + 1] == Rune('-'):
      skipLineComment(r, i)
    elif ch == Rune('/') and i + 1 < b and r[i + 1] == Rune('*'):
      skipBlockComment(r, i)
    elif isWordChar(ch):
      var w = ""
      while i < b and isWordChar(r[i]):
        let c = int(r[i])
        w.add(if c >= 97 and c <= 122: char(c - 32) else: char(c))
        inc i
      if w == "BEGIN":
        inc depth
        seenBegin = true
      elif w == "CASE":
        inc depth
      elif w == "END":
        if depth > 0: dec depth
    else:
      inc i

proc statementSpans(r: seq[Rune]): seq[RuneSpan] =
  ## Raw slices covering each executable statement (including surrounding
  ## whitespace/comments), with CREATE TRIGGER bodies kept whole.
  var inTrigger = false
  var triggerStart = 0
  var triggerDepth = 0
  var triggerSeenBegin = false
  for raw in rawSpans(r):
    if not inTrigger and hasCode(r, raw.a, raw.b) and
       startsCreateTrigger(r, raw.a, raw.b):
      inTrigger = true
      triggerStart = raw.a
      triggerDepth = 0
      triggerSeenBegin = false
    if inTrigger:
      updateTriggerDepth(r, raw.a, raw.b, triggerDepth, triggerSeenBegin)
      if triggerSeenBegin and triggerDepth == 0:
        result.add (a: triggerStart, b: raw.b)
        inTrigger = false
    elif hasCode(r, raw.a, raw.b):
      result.add raw
  if inTrigger:
    result.add (a: triggerStart, b: r.len)

proc splitSqlStatements*(sql: string): seq[string] =
  ## Split on semicolons outside strings, identifiers and comments. Whitespace
  ## and comment-only fragments are omitted; statements keep their semicolon.
  ## CREATE TRIGGER bodies are kept as one statement even though they contain
  ## internal semicolons and CASE ... END expressions.
  let r = sql.toRunes
  for span in statementSpans(r):
    let t = trimSpan(r, span)
    result.add sliceRunes(r, t.a, t.b)

proc statementAtCursor*(sql: string, caretRuneIndex: int): string =
  ## Return the SQL statement containing the caret (rune index). When the
  ## caret sits on a trailing whitespace/comment-only fragment, fall back to
  ## the preceding executable statement, or the next one if none precedes.
  let r = sql.toRunes
  let spans = statementSpans(r)
  if spans.len == 0: return ""

  var caret = clamp(caretRuneIndex, 0, r.len)
  var chosen = -1
  if caret >= r.len:
    chosen = spans.high
  else:
    for i, raw in spans:
      if caret >= raw.a and caret < raw.b:
        chosen = i
        break
    if chosen < 0:
      # Before the first statement.
      if caret < spans[0].a: chosen = 0
      else: chosen = spans.high
  if chosen < 0: chosen = 0
  let t = trimSpan(r, spans[chosen])
  sliceRunes(r, t.a, t.b)
