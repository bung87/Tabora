## SQL highlighter performance regression: large scripts stay linear-time and
## produce sorted, disjoint spans without per-token keyword allocations.

import std/[times, algorithm, strutils, unicode]
import ../src/app/sql_highlight

proc buildSql(statements: int): string =
  result = "SELECT id, name, email, age FROM users WHERE age > 10 ORDER BY name;\n"
  for i in 0 ..< statements:
    result.add "SELECT u.id, COUNT(*) AS n, 'x" & $i &
      "' AS label FROM users u JOIN orders o ON o.user_id = u.id " &
      "WHERE u.age >= " & $i & " AND u.name LIKE '%foo%' " &
      "GROUP BY u.id ORDER BY n DESC; -- comment " & $i & "\n"

proc assertValidSpans(sql: string) =
  let spans = highlightSql(sql)
  doAssert spans.len > 1000, "expected many highlight spans, got " & $spans.len
  var lastFinish = 0
  var keywords = 0
  for sp in spans:
    doAssert sp.start >= lastFinish, "spans must be sorted and disjoint"
    doAssert sp.finish > sp.start and sp.finish <= sql.runeLen
    if sp.kind == shKeyword: inc keywords
    lastFinish = sp.finish
  doAssert keywords > 1000, "expected keyword spans, got " & $keywords

proc medianMs(body: proc(), runs: int): float =
  var samples = newSeq[float](runs)
  for i in 0 ..< runs:
    let t0 = epochTime()
    body()
    samples[i] = (epochTime() - t0) * 1000.0
  samples.sort()
  samples[samples.len div 2]

let smallSql = buildSql(400)   # ~72 KB
let largeSql = buildSql(1600)  # ~288 KB
assertValidSpans(smallSql)
assertValidSpans(largeSql)

# Warm up allocator/caches, then measure median of 15 runs.
for _ in 0 ..< 2: discard highlightSql(smallSql)
let smallMs = medianMs(proc() = discard highlightSql(smallSql), 15)
let largeMs = medianMs(proc() = discard highlightSql(largeSql), 9)
let ratio = largeMs / max(smallMs, 0.001)

echo "sql highlight perf: ", formatFloat(smallMs, ffDecimal, 2), " ms / ",
     $smallSql.len, " bytes, ", formatFloat(largeMs, ffDecimal, 2), " ms / ",
     $largeSql.len, " bytes, ratio ", formatFloat(ratio, ffDecimal, 2)

# Generous absolute ceiling plus linear-scaling check (4x input should stay far
# below quadratic growth).
doAssert smallMs < 25.0, "small SQL highlight too slow: " & $smallMs & " ms"
doAssert largeMs < 100.0, "large SQL highlight too slow: " & $largeMs & " ms"
doAssert ratio < 6.0, "highlight time grows super-linearly: ratio " & $ratio
echo "sql highlight perf test passed"
