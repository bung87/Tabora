## Pure SQL tokenizer for editor syntax highlighting.
## Spans use rune offsets into the normalized editor text, finish exclusive,
## matching NimUI's TextField color-span coordinates.
##
## The scanner walks UTF-8 bytes directly and matches keywords in place, so a
## re-highlight is one linear pass without per-token string allocations.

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

proc buildKeywordBuckets(): array[26, seq[string]] =
  for k in SqlKeywordList:
    result[ord(k[0]) - ord('A')].add k

let SqlKeywordBuckets = buildKeywordBuckets()

proc isAsciiLetter(c: char): bool {.inline.} = c in {'a'..'z', 'A'..'Z'}

proc isIdentStart(c: char): bool {.inline.} =
  isAsciiLetter(c) or c == '_' or ord(c) >= 128

proc isIdentChar(c: char): bool {.inline.} =
  isIdentStart(c) or c in {'0'..'9'}

proc isDigit(c: char): bool {.inline.} = c in {'0'..'9'}

proc isHexDigit(c: char): bool {.inline.} =
  c in {'0'..'9', 'a'..'f', 'A'..'F'}

proc isSpaceByte(c: char): bool {.inline.} =
  c in {' ', '\t', '\n', '\r', '\f', '\v'}

proc runeLenAt(s: string, p: int): int {.inline.} =
  let b = ord(s[p])
  if b < 0x80: 1
  elif (b and 0xE0) == 0xC0: 2
  elif (b and 0xF0) == 0xE0: 3
  elif (b and 0xF8) == 0xF0: 4
  else: 1

type
  Lexer = object
    s: string
    p: int      # byte offset
    r: int      # rune (character) offset

proc advance(l: var Lexer) {.inline.} =
  let n = runeLenAt(l.s, l.p)
  let remaining = l.s.len - l.p
  l.p += (if n <= remaining: n else: remaining)
  inc l.r

proc at(l: Lexer, k: int): char {.inline.} =
  if l.p + k < l.s.len: l.s[l.p + k] else: '\0'

proc isKeyword(s: string, a, b: int): bool =
  ## Case-insensitive keyword check on s[a ..< b] without allocating a string.
  let n = b - a
  if n < 2 or n > 22: return false
  let c0 = s[a]
  if not isAsciiLetter(c0): return false
  let bucket = if c0 <= 'Z': ord(c0) - ord('A') else: ord(c0) - ord('a')
  for k in SqlKeywordBuckets[bucket]:
    if k.len != n: continue
    var same = true
    for j in 1 ..< n:
      let ch = s[a + j]
      let up = if ch in {'a'..'z'}: char(ord(ch) - 32) else: ch
      if up != k[j]:
        same = false
        break
    if same: return true
  false

proc highlightSql*(sql: string): seq[SqlHighlightSpan] =
  ## Tokenize SQL into non-overlapping, sorted color spans. Text outside
  ## returned spans keeps the editor's normal color.
  var l = Lexer(s: sql, p: 0, r: 0)
  let s = sql
  template addSpan(a, b: int, k: SqlHighlightKind) =
    if b > a:
      result.add SqlHighlightSpan(start: a, finish: b, kind: k)

  while l.p < s.len:
    let start = l.r
    let ch = s[l.p]

    if isSpaceByte(ch):
      l.advance()
      continue

    if ch == '-' and l.at(1) == '-':
      l.advance()
      l.advance()
      while l.p < s.len:
        let c = s[l.p]
        if c == '\r' or c == '\n': break
        l.advance()
      addSpan(start, l.r, shComment)
      continue

    if ch == '/' and l.at(1) == '*':
      l.advance()
      l.advance()
      while l.p < s.len:
        if s[l.p] == '*' and l.at(1) == '/':
          l.advance()
          l.advance()
          break
        l.advance()
      addSpan(start, l.r, shComment)
      continue

    if ch == '\'' or ch == '"' or ch == '`':
      let quote = ch
      l.advance()
      while l.p < s.len:
        if s[l.p] == quote:
          if l.at(1) == quote:
            l.advance()
            l.advance()
            continue
          l.advance()
          break
        l.advance()
      if quote == '\'':
        addSpan(start, l.r, shString)
      continue

    if ch == '[':
      l.advance()
      while l.p < s.len:
        let c = s[l.p]
        l.advance()
        if c == ']': break
      continue

    if ch == '?':
      l.advance()
      while l.p < s.len and isDigit(s[l.p]): l.advance()
      addSpan(start, l.r, shParameter)
      continue

    if (ch == ':' or ch == '@' or ch == '$') and l.p + 1 < s.len and
       isIdentStart(s[l.p + 1]):
      l.advance()
      while l.p < s.len and isIdentChar(s[l.p]): l.advance()
      addSpan(start, l.r, shParameter)
      continue

    if isDigit(ch) or (ch == '.' and l.p + 1 < s.len and isDigit(s[l.p + 1])):
      if ch == '0' and l.p + 1 < s.len and (s[l.p + 1] == 'x' or s[l.p + 1] == 'X'):
        l.advance()
        l.advance()
        while l.p < s.len and isHexDigit(s[l.p]): l.advance()
      else:
        while l.p < s.len and isDigit(s[l.p]): l.advance()
        if l.p < s.len and s[l.p] == '.':
          l.advance()
          while l.p < s.len and isDigit(s[l.p]): l.advance()
        if l.p < s.len and (s[l.p] == 'e' or s[l.p] == 'E'):
          var j = l.p + 1
          if j < s.len and (s[j] == '+' or s[j] == '-'): inc j
          if j < s.len and isDigit(s[j]):
            l.advance()
            if l.p < s.len and (s[l.p] == '+' or s[l.p] == '-'): l.advance()
            while l.p < s.len and isDigit(s[l.p]): l.advance()
      addSpan(start, l.r, shNumber)
      continue

    if isIdentStart(ch):
      let byteStart = l.p
      l.advance()
      while l.p < s.len and isIdentChar(s[l.p]): l.advance()
      if isKeyword(s, byteStart, l.p):
        addSpan(start, l.r, shKeyword)
      continue

    if ch in {'+', '-', '*', '/', '%', '=', '<', '>', '!', '&', '|', '~', '^'}:
      if ch == '-' and l.at(1) == '>' and l.at(2) == '>':
        l.advance()
        l.advance()
        l.advance()
      elif (ch == '|' or ch == '<' or ch == '>' or ch == '!' or ch == '-') and
          ((l.at(1) == '|') or (l.at(1) == '=') or (l.at(1) == '<') or
           (l.at(1) == '>') or (l.at(1) == '-')):
        l.advance()
        l.advance()
      else:
        l.advance()
      addSpan(start, l.r, shOperator)
      continue

    l.advance()

proc sqlHighlightRgb*(kind: SqlHighlightKind): int =
  ## RGB colors tuned for the light editor background.
  case kind
  of shKeyword: 0x0000CC
  of shString: 0xA31515
  of shComment: 0x008000
  of shNumber: 0x098658
  of shParameter: 0x8250DF
  of shOperator: 0x666666
