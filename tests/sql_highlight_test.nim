## Pure SQL syntax-highlighting tokenizer tests.

import std/unicode
import ../src/app/sql_highlight

proc textOf(sql: string, span: SqlHighlightSpan): string =
  let runes = sql.toRunes
  for i in span.start ..< span.finish:
    result.add runes[i].toUTF8

proc kindsOf(sql: string): seq[SqlHighlightKind] =
  for span in highlightSql(sql):
    result.add span.kind

proc textsOf(sql: string, kind: SqlHighlightKind): seq[string] =
  for span in highlightSql(sql):
    if span.kind == kind:
      result.add textOf(sql, span)

let sql = "-- header\nSELECT 'a;''b' AS x, 42, 0xFF, ?1, :name\n" &
          "/* block\ncomment */ FROM t WHERE id >= 4.5 AND v != \"select\";"

let spans = highlightSql(sql)
doAssert spans.len > 0
for i in 1 ..< spans.len:
  doAssert spans[i].start >= spans[i - 1].finish, "spans must be sorted and disjoint"
doAssert textsOf(sql, shComment) == @["-- header", "/* block\ncomment */"]
doAssert textsOf(sql, shString) == @["'a;''b'"]
doAssert textsOf(sql, shNumber) == @["42", "0xFF", "4.5"]
doAssert textsOf(sql, shParameter) == @["?1", ":name"]
doAssert "SELECT" in textsOf(sql, shKeyword)
doAssert "FROM" in textsOf(sql, shKeyword)
doAssert "WHERE" in textsOf(sql, shKeyword)
doAssert "AS" in textsOf(sql, shKeyword)
doAssert "AND" in textsOf(sql, shKeyword)
doAssert "select" notin textsOf(sql, shKeyword), "quoted identifiers are not keywords"
doAssert ">=" in textsOf(sql, shOperator)
doAssert "!=" in textsOf(sql, shOperator)

# Unicode characters before tokens keep rune offsets aligned.
let unicodeSql = "SELECT 'héllo', 7"
let unicodeSpans = highlightSql(unicodeSql)
doAssert textOf(unicodeSql, unicodeSpans[0]) == "SELECT"
doAssert unicodeSpans[0].kind == shKeyword
doAssert textOf(unicodeSql, unicodeSpans[1]) == "'héllo'"
doAssert unicodeSpans[1].kind == shString
doAssert textOf(unicodeSql, unicodeSpans[2]) == "7"
doAssert unicodeSpans[2].kind == shNumber

# Keywords are case-insensitive; parameters, hex and exponent numbers work.
doAssert kindsOf("select") == @[shKeyword]
doAssert textsOf("values(1e-3, @p, $q)", shNumber) == @["1e-3"]
doAssert textsOf("values(1e-3, @p, $q)", shParameter) == @["@p", "$q"]

# Unterminated comments and strings still produce spans to end of text.
let openComment = highlightSql("SELECT 1 /* open")
doAssert openComment[^1].kind == shComment
doAssert textOf("SELECT 1 /* open", openComment[^1]) == "/* open"
let openString = highlightSql("SELECT 'open")
doAssert openString[^1].kind == shString
doAssert textOf("SELECT 'open", openString[^1]) == "'open"

# Bracket identifiers and backticks hide embedded keywords.
doAssert kindsOf("[select] `from` \"where\"") == @[]
doAssert kindsOf("a ->> b || c") == @[shOperator, shOperator]

# Color values are distinct for each category.
var seen: seq[int]
for kind in SqlHighlightKind:
  let rgb = sqlHighlightRgb(kind)
  doAssert rgb notin seen
  seen.add rgb

echo "sql highlight test passed"
