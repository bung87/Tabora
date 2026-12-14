## Per-user application settings: recent databases and browse preferences.
## Configuration failures are recorded in `error` and surfaced by the app;
## they never replace a database error or silently change a connection.

import std/[os, strutils]

const
  MaxRecent = 10
  DefaultPageSize = 200
  ConfigDirName = "tabora"
  RecentFileName = "recent.txt"
  PrefsFileName = "preferences.conf"

type
  Settings* = object
    recent*: seq[string]
    pageSize*: int
    error*: string

proc configDir(): string =
  joinPath(getConfigDir(), ConfigDirName)

proc recentPath(): string = joinPath(configDir(), RecentFileName)
proc prefsPath(): string = joinPath(configDir(), PrefsFileName)

proc ensureDir(): bool =
  try:
    createDir(configDir())
    true
  except OSError:
    false

proc loadRecent(error: var string): seq[string] =
  let path = recentPath()
  if not fileExists(path): return @[]
  try:
    for line in readFile(path).splitLines():
      let p = line.strip()
      if p.len > 0 and p notin result: result.add p
  except IOError as e:
    error = "Could not read recent databases: " & e.msg

proc loadPageSize(error: var string): int =
  result = DefaultPageSize
  let path = prefsPath()
  if not fileExists(path): return
  try:
    for line in readFile(path).splitLines():
      let eq = line.find('=')
      if eq < 0: continue
      let key = line[0 ..< eq].strip()
      let value = line[eq + 1 .. ^1].strip()
      if key == "pageSize":
        try:
          let n = parseInt(value)
          if n >= 25 and n <= 5000: result = n
          else: error = "Preference pageSize is outside 25..5000; using " & $DefaultPageSize
        except ValueError:
          error = "Preference pageSize is not a number; using " & $DefaultPageSize
  except IOError as e:
    error = "Could not read preferences: " & e.msg

proc addRecent(paths: seq[string], path: string): seq[string] =
  result.add path
  for p in paths:
    if p != path and result.len < MaxRecent: result.add p

proc saveRecent(paths: seq[string], error: var string): bool =
  if not ensureDir():
    error = "Could not create the configuration directory: " & configDir()
    return false
  try:
    var lines: seq[string]
    for p in paths: lines.add p
    writeFile(recentPath(), lines.join("\n"))
    true
  except IOError as e:
    error = "Could not save recent databases: " & e.msg
    false

proc savePageSize(pageSize: int, error: var string): bool =
  if not ensureDir():
    error = "Could not create the configuration directory: " & configDir()
    return false
  try:
    writeFile(prefsPath(), "pageSize=" & $pageSize & "\n")
    true
  except IOError as e:
    error = "Could not save preferences: " & e.msg
    false

proc loadSettings*(): Settings =
  result.pageSize = loadPageSize(result.error)
  result.recent = loadRecent(result.error)

proc rememberDatabase*(settings: var Settings, path: string) =
  settings.recent = addRecent(settings.recent, path)
  var saveError = ""
  if not saveRecent(settings.recent, saveError):
    settings.error = saveError

proc setPageSize*(settings: var Settings, pageSize: int): bool =
  if pageSize < 25 or pageSize > 5000:
    settings.error = "Page size must be between 25 and 5000"
    return false
  var saveError = ""
  if not savePageSize(pageSize, saveError):
    settings.error = saveError
    return false
  settings.pageSize = pageSize
  true

proc clearRecent*(settings: var Settings) =
  settings.recent = @[]
  var saveError = ""
  if not saveRecent(settings.recent, saveError):
    settings.error = saveError
