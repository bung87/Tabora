## Pure SQL text helpers: statement splitting and statement-at-cursor.

import std/[strutils, unicode]
import ../src/app/sql_text

let sql = """
-- first query
SELECT ';' AS semi; -- trailing comment
/* block ; comment */
INSERT INTO t (v) VALUES ('a;b');
SELECT "x;y" FROM t;
"""

let parts = splitSqlStatements(sql)
doAssert parts.len == 3, $parts.len
doAssert parts[0].startsWith("-- first query"), parts[0]
doAssert parts[0].endsWith(";"), parts[0]
doAssert parts[1].contains("INSERT INTO t"), parts[1]
doAssert parts[2].contains("FROM t"), parts[2]

doAssert splitSqlStatements("   -- only a comment\n/* and block */ ; \n").len == 0
doAssert splitSqlStatements("SELECT 1").len == 1

# Caret-based selection in a multi-statement editor.
let multi = "SELECT 1;\nSELECT 2;\nSELECT 3;"
doAssert statementAtCursor(multi, 0) == "SELECT 1;"
doAssert statementAtCursor(multi, 8) == "SELECT 1;"
doAssert statementAtCursor(multi, 10) == "SELECT 2;"
doAssert statementAtCursor(multi, 18) == "SELECT 2;"
doAssert statementAtCursor(multi, 20) == "SELECT 3;"
doAssert statementAtCursor(multi, 25) == "SELECT 3;"
doAssert statementAtCursor(multi, multi.runeLen) == "SELECT 3;"

# Caret in trailing whitespace selects the previous statement.
let trailing = "SELECT 1;\n   \n"
doAssert statementAtCursor(trailing, trailing.runeLen) == "SELECT 1;"
doAssert statementAtCursor(trailing, 11) == "SELECT 1;"

# Strings and comments can contain semicolons without splitting.
let tricky = "SELECT 'a;b'; SELECT 2;"
doAssert splitSqlStatements(tricky) == @["SELECT 'a;b';", "SELECT 2;"]
doAssert statementAtCursor(tricky, 3) == "SELECT 'a;b';"
doAssert statementAtCursor(tricky, 15) == "SELECT 2;"

# Double-quoted and bracket identifiers also protect semicolons.
let idents = "SELECT \"a;b\" FROM [c;d]; SELECT 2;"
doAssert splitSqlStatements(idents).len == 2

# Trigger bodies with internal semicolons and CASE ... END stay one statement.
let triggerSql = """
CREATE TRIGGER trg AFTER INSERT ON t
BEGIN
  UPDATE t SET v = CASE WHEN NEW.v > 0 THEN 1 ELSE 0 END WHERE id = NEW.id;
  DELETE FROM log WHERE id < 0;
END;
SELECT 3;
"""
let triggerParts = splitSqlStatements(triggerSql)
doAssert triggerParts.len == 2, $triggerParts.len
doAssert triggerParts[0].startsWith("CREATE TRIGGER trg")
doAssert triggerParts[0].endsWith("END;")
doAssert triggerParts[1] == "SELECT 3;"
# Caret selection keeps the whole trigger body together as well.
let triggerAtBody = triggerSql.find("DELETE FROM log")
doAssert statementAtCursor(triggerSql, triggerAtBody) == triggerParts[0]
let triggerAtSecond = triggerSql.find("SELECT 3")
doAssert statementAtCursor(triggerSql, triggerAtSecond) == "SELECT 3;"

echo "sql text test passed"
