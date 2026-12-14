## SQL identifier and LIKE helpers shared by SQL-family drivers.
## User values are never interpolated here; only object names are quoted.

import std/strutils

proc quoteIdent*(name: string): string =
  "\"" & name.replace("\"", "\"\"") & "\""

proc quoteQualified*(parts: openArray[string]): string =
  var quoted: seq[string]
  for p in parts: quoted.add quoteIdent(p)
  quoted.join(".")

proc escapeLike*(value: string): string =
  ## Treat a user filter as a literal substring, not as user-supplied wildcards.
  result = newStringOfCap(value.len)
  for ch in value:
    case ch
    of '\\', '%', '_':
      result.add '\\'
      result.add ch
    else:
      result.add ch
