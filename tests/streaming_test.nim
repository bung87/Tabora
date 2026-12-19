## Streaming CSV/SQL parsers and CSV option helpers.

import ../src/database/csv
import ../src/app/sql_text

let csvText = "orig;age;skip;note\r\n" &
  "\"Ann; A\";30;x;\"say \"\"hi\"\"\nnext\"\r\n" &
  "Bob;;y;plain\n"

for chunkSize in [1, 2, 3, 5, 11, 32]:
  var parser = initCsvStreamParser(';')
  var rows: seq[seq[string]]
  var i = 0
  while i < csvText.len:
    let e = min(csvText.len, i + chunkSize)
    let err = parser.feedCsv(csvText[i ..< e], rows)
    doAssert err.len == 0, err
    i = e
  let finishErr = parser.finishCsv(rows)
  doAssert finishErr.len == 0, finishErr
  doAssert rows == parseCsv(csvText, ';'), "chunk " & $chunkSize
  doAssert rows.len == 3
  doAssert rows[1][0] == "Ann; A"
  doAssert rows[1][3] == "say \"hi\"\nnext"

# Encoding round-trip and mapping validation.
let latin = decodeCsvBytes("caf\xE9", "latin-1")
doAssert latin == "café"
doAssert encodeCsvText("café", "latin-1") == "caf\xE9"
doAssert encodeCsvText("héllo ✓", "latin-1") == "h\xE9llo ?"
let mapped = resolveCsvMapping("name,age:INTEGER,,notes",
  @["orig", "years", "skip", "comment"],
  @[cctText, cctReal, cctText, cctText])
doAssert mapped.error.len == 0
doAssert mapped.columns == @["name", "age", "notes"]
doAssert mapped.types == @[cctText, cctInteger, cctText]
doAssert mapped.sourceIndices == @[0, 1, 3]
doAssert resolveCsvMapping("name,age:BOGUS", @["a", "b"], @[cctText, cctText]).error.len > 0
doAssert resolveCsvMapping("same,same", @["a", "b"], @[cctText, cctText]).error.len > 0

# SQL stream splitter must match splitSqlStatements across arbitrary chunk splits.
let scriptText = """
-- header comment
SELECT 'a;''b' AS x; -- trailing
/* block ; comment */
CREATE TRIGGER trg AFTER INSERT ON t BEGIN
  UPDATE t SET v = CASE WHEN NEW.v > 0 THEN 1 ELSE 0 END;
  DELETE FROM log WHERE id < 0;
END;
SELECT "x;y" FROM t;
SELECT `a;b`, [c;d] FROM t;
"""
let expected = splitSqlStatements(scriptText)
for chunkSize in [1, 2, 3, 5, 9, 17, 64]:
  var splitter = initSqlStreamSplitter()
  var statements: seq[string]
  var i = 0
  while i < scriptText.len:
    let e = min(scriptText.len, i + chunkSize)
    statements.add splitter.feedSql(scriptText[i ..< e])
    i = e
  statements.add splitter.finishSql()
  doAssert statements == expected, "sql chunk " & $chunkSize & ": " & $statements

echo "streaming test passed"
