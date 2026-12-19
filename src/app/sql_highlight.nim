## Pure SQL tokenizer for editor syntax highlighting.
## Spans use rune offsets into the normalized editor text, finish exclusive,
## matching NimUI's TextField color-span coordinates.

import std/[sets, strutils, unicode]

type
  SqlHighlightKind* = enum
    shKeyword, shString, shComment, shNumber, shParameter, shOperator

  SqlHighlightSpan* = object
    start*, finish*: int
    kind*: SqlHighlightKind

const
  SqlKeywordList = [
    "ABORT", "ACTION", "ADD", "AFTER", "ALL", "ALTER", "ALWAYS", "ANALYZE",
    "AND", "AS", "ASC", "ATTACH", "AUTOINCREMENT", "BEFORE", "BEGIN", "BETWEEN",
    "BY", "CASCADE", "CASE", "CAST", "CHECK", "COLLATE", "COLUMN", "COMMIT",
    "CONFLICT", "CONSTRAINT", "CREATE", "CROSS", "CURRENT", "CURRENT_DATE",
    "CURRENT_TIME", "CURRENT_TIMESTAMP", "DATABASE", "DEFAULT", "DEFERRABLE",
    "DEFERRED", "DELETE", "DESC", "DETACH", "DISTINCT", "DO", "DROP", "EACH",
    "ELSE", "END", "ESCAPE", "EXCEPT", "EXCLUDE", "EXCLUSIVE", "EXISTS",
    "EXPLAIN", "FAIL", "FILTER", "FIRST", "FOLLOWING", "FOR", "FOREIGN", "FROM",
    "FULL", "GENERATED", "GLOB", "GROUP", "GROUPS", "HAVING", "IF", "IGNORE",
    "IMMEDIATE", "IN", "INDEX", "INDEXED", "INITIALLY", "INNER", "INSERT",
    "INSTEAD", "INTERSECT", "INTO", "IS", "ISNULL", "JOIN", "KEY", "LAST",
    "LEFT", "LIKE", "LIMIT", "MATCH", "MATERIALIZED", "NATURAL", "NO", "NOT",
    "NOTHING", "NOTNULL", "NULL", "NULLS", "OF", "OFFSET", "ON", "OR", "ORDER",
    "OTHERS", "OUTER", "OVER", "PARTITION", "PLAN", "PRAGMA", "PRECEDING",
    "PRIMARY", "QUERY", "RAISE", "RANGE", "RECURSIVE", "REFERENCES", "REGEXP",
    "REINDEX", "RELEASE", "RENAME", "REPLACE", "RESTRICT", "RETURNING", "RIGHT",
    "ROLLBACK", "ROW", "ROWS", "ROWID", "SAVEPOINT", "SELECT", "SET", "STORED",
    "STRICT", "TABLE", "TEMP", "TEMPORARY", "THEN", "TIES", "TO", "TRANSACTION",
    "TRIGGER", "UNBOUNDED", "UNION", "UNIQUE", "UPDATE", "USING", "VACUUM",
    "VALUES", "VIEW", "VIRTUAL", "WHEN", "WHERE", "WINDOW", "WITH", "WITHOUT",
    # Common declared type names.
    "BLOB", "BOOLEAN", "DATE", "DATETIME", "DECIMAL", "DOUBLE", "FLOAT", "INT",
    "INTEGER", "NUMERIC", "REAL", "TEXT", "VARCHAR"
  ]
  SqlKeywords = SqlKeywordList.toHashSet

proc isAsciiLetter(r: Rune): bool {.inline.} =
  let c = int(r)
  (c >= 65 and c <= 90) or (c >= 97 and c <= 122)

proc isIdentStart(r: Rune): bool {.inline.} =
  isAsciiLetter(r) or r == Rune('_') or int(r) >= 128

proc isIdentChar(r: Rune): bool {.inline.} =
  isIdentStart(r) or (int(r) >= 48 and int(r) <= 57)

proc isDigit(r: Rune): bool {.inline.} =
  int(r) >= 48 and int(r) <= 57

proc isHexDigit(r: Rune): bool {.inline.} =
  let c = int(r)
  (c >= 48 and c <= 57) or (c >= 65 and c <= 70) or (c >= 97 and c <= 102)

proc isSpace(r: Rune): bool {.inline.} =
  let c = int(r)
  c == 32 or c == 9 or c == 10 or c == 13 or c == 12 or c == 11

proc runesToString(r: seq[Rune], a, b: int): string =
  for i in a ..< b: result.add r[i].toUTF8

proc highlightSql*(sql: string): seq[SqlHighlightSpan] =
  ## Tokenize SQL into non-overlapping, sorted color spans. Text outside
  ## returned spans keeps the editor's normal color.
  let r = sql.toRunes
  var i = 0
  template addSpan(a, b: int, k: SqlHighlightKind) =
    if b > a:
      result.add SqlHighlightSpan(start: a, finish: b, kind: k)

  while i < r.len:
    let ch = r[i]
    if isSpace(ch):
      inc i
      continue

    if ch == Rune('-') and i + 1 < r.len and r[i + 1] == Rune('-'):
      let start = i
      i += 2
      while i < r.len and r[i] != Rune('\r') and r[i] != Rune('\n'): inc i
      addSpan(start, i, shComment)
      continue

    if ch == Rune('/') and i + 1 < r.len and r[i + 1] == Rune('*'):
      let start = i
      i += 2
      while i + 1 < r.len and not (r[i] == Rune('*') and r[i + 1] == Rune('/')):
        inc i
      if i + 1 < r.len: i += 2 else: i = r.len
      addSpan(start, i, shComment)
      continue

    if ch == Rune('\'') or ch == Rune('"') or ch == Rune('`'):
      let start = i
      let quote = ch
      inc i
      while i < r.len:
        if r[i] == quote:
          if i + 1 < r.len and r[i + 1] == quote:
            i += 2
            continue
          inc i
          break
        inc i
      if quote == Rune('\''):
        addSpan(start, i, shString)
      continue

    if ch == Rune('['):
      inc i
      while i < r.len and r[i] != Rune(']'): inc i
      if i < r.len: inc i
      continue

    if ch == Rune('?'):
      let start = i
      inc i
      while i < r.len and isDigit(r[i]): inc i
      addSpan(start, i, shParameter)
      continue

    if (ch == Rune(':') or ch == Rune('@') or ch == Rune('$')) and
       i + 1 < r.len and isIdentStart(r[i + 1]):
      let start = i
      i += 2
      while i < r.len and isIdentChar(r[i]): inc i
      addSpan(start, i, shParameter)
      continue

    if isDigit(ch) or (ch == Rune('.') and i + 1 < r.len and isDigit(r[i + 1])):
      let start = i
      if ch == Rune('0') and i + 1 < r.len and
         (r[i + 1] == Rune('x') or r[i + 1] == Rune('X')):
        i += 2
        while i < r.len and isHexDigit(r[i]): inc i
      else:
        while i < r.len and isDigit(r[i]): inc i
        if i < r.len and r[i] == Rune('.'):
          inc i
          while i < r.len and isDigit(r[i]): inc i
        if i < r.len and (r[i] == Rune('e') or r[i] == Rune('E')):
          var j = i + 1
          if j < r.len and (r[j] == Rune('+') or r[j] == Rune('-')):
            inc j
          if j < r.len and isDigit(r[j]):
            i = j
            while i < r.len and isDigit(r[i]): inc i
      addSpan(start, i, shNumber)
      continue

    if isIdentStart(ch):
      let start = i
      inc i
      while i < r.len and isIdentChar(r[i]): inc i
      let word = runesToString(r, start, i).toUpperAscii()
      if word in SqlKeywords:
        addSpan(start, i, shKeyword)
      continue

    if ch == Rune('+') or ch == Rune('-') or ch == Rune('*') or
       ch == Rune('/') or ch == Rune('%') or ch == Rune('=') or
       ch == Rune('<') or ch == Rune('>') or ch == Rune('!') or
       ch == Rune('&') or ch == Rune('|') or ch == Rune('~') or
       ch == Rune('^'):
      let start = i
      if i + 2 < r.len and r[i] == Rune('-') and r[i + 1] == Rune('>') and
         r[i + 2] == Rune('>'):
        i += 3
      elif i + 1 < r.len and
          (r[i] == Rune('|') or r[i] == Rune('<') or r[i] == Rune('>') or
           r[i] == Rune('!') or r[i] == Rune('-')) and
          (r[i + 1] == Rune('|') or r[i + 1] == Rune('=') or
           r[i + 1] == Rune('<') or r[i + 1] == Rune('>') or
           r[i + 1] == Rune('-')):
        i += 2
      else:
        inc i
      addSpan(start, i, shOperator)
      continue

    inc i

proc sqlHighlightRgb*(kind: SqlHighlightKind): int =
  ## RGB colors tuned for the light editor background.
  case kind
  of shKeyword: 0x0000CC
  of shString: 0xA31515
  of shComment: 0x008000
  of shNumber: 0x098658
  of shParameter: 0x8250DF
  of shOperator: 0x666666
