## Per-user application settings: recent databases and browse preferences.
## Recent databases are stored as JSON bookmarks; configuration failures are
## recorded in `error` and surfaced by the app; they never replace a database
## error or silently change a connection.

import std/[os, strutils, json, options]
import ./security_scoped_bookmarks

const
  MaxRecent = 10
  MaxSqlHistory = 20
  DefaultPageSize = 200
  DefaultBusyTimeoutMs = 5000
  DefaultQueryTimeoutMs = 30000
  ConfigDirName = "tabora"
  RecentFileName = "recent_files.json"
  LegacyRecentFileName = "recent.txt"
  SqlHistoryFileName = "sql_history.json"
  PrefsFileName = "preferences.conf"

type
  RecentFilesState* = object
    recentFiles*: seq[string]
    recentFileBookmarks*: seq[FileBookmark]

  RecentOpenStatus* = enum
    rosSuccess
    rosInvalidIndex
    rosBookmarkInvalid
    rosFileNotFound

  OpenRecentFileResult* = object
    status*: RecentOpenStatus
    state*: RecentFilesState
    path*: string
    message*: string

  Settings* = object
    recentFiles*: RecentFilesState
    pageSize*: int
    busyTimeoutMs*: int
    queryTimeoutMs*: int
    openReadOnly*: bool
    sqlHistory*: seq[string]
    error*: string

proc configDir(): string =
  joinPath(getConfigDir(), ConfigDirName)

proc taboraConfigDir*(): string = configDir()

proc recentPath(): string = joinPath(configDir(), RecentFileName)
proc legacyRecentPath(): string = joinPath(configDir(), LegacyRecentFileName)
proc sqlHistoryPath(): string = joinPath(configDir(), SqlHistoryFileName)
proc prefsPath(): string = joinPath(configDir(), PrefsFileName)

proc ensureDir(): bool =
  try:
    createDir(configDir())
    true
  except OSError:
    false

proc parseBookmark(node: JsonNode): Option[FileBookmark] =
  if node.kind != JObject:
    return none(FileBookmark)
  let pathNode = node{"path"}
  let bookmarkNode = node{"bookmark"}
  if pathNode.isNil or bookmarkNode.isNil or
     pathNode.kind != JString or bookmarkNode.kind != JString:
    return none(FileBookmark)
  let path = pathNode.getStr()
  if path.len == 0:
    return none(FileBookmark)
  some(FileBookmark(path: path, bookmarkData: bookmarkNode.getStr()))

proc loadLegacyRecent(error: var string): RecentFilesState =
  let path = legacyRecentPath()
  var lines: seq[string]
  try:
    lines = readFile(path).splitLines()
  except IOError as e:
    error = "Could not read recent databases: " & e.msg
    return RecentFilesState()
  for line in lines:
    let p = line.strip()
    if p.len == 0 or p in result.recentFiles:
      continue
    if result.recentFiles.len >= MaxRecent:
      break
    let bookmark = if fileExists(p):
                     createBookmarkForFile(p)
                   else:
                     none(FileBookmark)
    result.recentFiles.add p
    if bookmark.isSome:
      result.recentFileBookmarks.add bookmark.get()
    else:
      result.recentFileBookmarks.add FileBookmark(path: p, bookmarkData: "")

proc loadRecent(error: var string): RecentFilesState =
  let path = recentPath()
  if not fileExists(path):
    if fileExists(legacyRecentPath()):
      return loadLegacyRecent(error)
    return RecentFilesState()
  var content: string
  try:
    content = readFile(path)
  except IOError as e:
    error = "Could not read recent databases: " & e.msg
    return RecentFilesState()
  var root: JsonNode
  try:
    root = parseJson(content)
  except JsonParsingError as e:
    error = "Could not read recent databases: " & e.msg
    return RecentFilesState()
  if root.kind != JArray:
    error = "Could not read recent databases: expected a JSON list"
    return RecentFilesState()
  for item in root:
    let parsed = parseBookmark(item)
    if parsed.isNone:
      continue
    let bookmark = parsed.get()
    if bookmark.path in result.recentFiles:
      continue
    if resolveBookmark(bookmark).isNone:
      continue
    if result.recentFiles.len >= MaxRecent:
      break
    result.recentFiles.add bookmark.path
    result.recentFileBookmarks.add bookmark
  stopAccessingAllSecurityScopedResources()

proc loadPreferences(settings: var Settings, error: var string) =
  settings.pageSize = DefaultPageSize
  settings.busyTimeoutMs = DefaultBusyTimeoutMs
  settings.queryTimeoutMs = DefaultQueryTimeoutMs
  settings.openReadOnly = false
  let path = prefsPath()
  if not fileExists(path): return
  var content: string
  try:
    content = readFile(path)
  except IOError as e:
    error = "Could not read preferences: " & e.msg
    return
  for line in content.splitLines():
    let eq = line.find('=')
    if eq < 0: continue
    let key = line[0 ..< eq].strip()
    let value = line[eq + 1 .. ^1].strip()
    case key
    of "pageSize":
      try:
        let n = parseInt(value)
        if n >= 25 and n <= 5000: settings.pageSize = n
        else: error = "Preference pageSize is outside 25..5000; using " & $DefaultPageSize
      except ValueError:
        error = "Preference pageSize is not a number; using " & $DefaultPageSize
    of "busyTimeoutMs":
      try:
        let n = parseInt(value)
        if n >= 0 and n <= 3600000: settings.busyTimeoutMs = n
        else: error = "Preference busyTimeoutMs is outside 0..3600000; using " & $DefaultBusyTimeoutMs
      except ValueError:
        error = "Preference busyTimeoutMs is not a number; using " & $DefaultBusyTimeoutMs
    of "queryTimeoutMs":
      try:
        let n = parseInt(value)
        if n >= 0 and n <= 3600000: settings.queryTimeoutMs = n
        else: error = "Preference queryTimeoutMs is outside 0..3600000; using " & $DefaultQueryTimeoutMs
      except ValueError:
        error = "Preference queryTimeoutMs is not a number; using " & $DefaultQueryTimeoutMs
    of "openReadOnly":
      let lower = value.toLowerAscii()
      if lower in ["true", "yes", "1", "on"]: settings.openReadOnly = true
      elif lower in ["false", "no", "0", "off"]: settings.openReadOnly = false
      else: error = "Preference openReadOnly must be true or false; using false"

proc loadSqlHistory(error: var string): seq[string] =
  let path = sqlHistoryPath()
  if not fileExists(path): return
  var content: string
  try:
    content = readFile(path)
  except IOError as e:
    error = "Could not read SQL history: " & e.msg
    return
  var root: JsonNode
  try:
    root = parseJson(content)
  except JsonParsingError as e:
    error = "Could not read SQL history: " & e.msg
    return
  if root.kind != JArray:
    error = "Could not read SQL history: expected a JSON list"
    return
  for item in root:
    if item.kind == JString and item.getStr().strip().len > 0 and
       result.len < MaxSqlHistory and item.getStr() notin result:
      result.add item.getStr()

proc saveSqlHistory(history: seq[string], error: var string): bool =
  if not ensureDir():
    error = "Could not create the configuration directory: " & configDir()
    return false
  var jsonArray = newJArray()
  for sql in history: jsonArray.add newJString(sql)
  try:
    writeFile(sqlHistoryPath(), $jsonArray)
    true
  except IOError as e:
    error = "Could not save SQL history: " & e.msg
    false

proc addSqlHistory*(settings: var Settings, sql: string) =
  let statement = sql.strip()
  if statement.len == 0: return
  var updated: seq[string] = @[statement]
  for existing in settings.sqlHistory:
    if existing != statement and updated.len < MaxSqlHistory:
      updated.add existing
  settings.sqlHistory = updated
  var saveError = ""
  if not saveSqlHistory(settings.sqlHistory, saveError):
    settings.error = saveError

proc clearSqlHistory*(settings: var Settings) =
  settings.sqlHistory = @[]
  var saveError = ""
  if not saveSqlHistory(settings.sqlHistory, saveError):
    settings.error = saveError

proc bookmarkToJson(bookmark: FileBookmark): JsonNode =
  result = newJObject()
  result["path"] = newJString(bookmark.path)
  result["bookmark"] = newJString(bookmark.bookmarkData)

proc saveRecentFiles(state: RecentFilesState, error: var string): bool =
  if not ensureDir():
    error = "Could not create the configuration directory: " & configDir()
    return false
  var jsonArray = newJArray()
  for bookmark in state.recentFileBookmarks:
    jsonArray.add bookmarkToJson(bookmark)
  try:
    writeFile(recentPath(), $jsonArray)
    true
  except IOError as e:
    error = "Could not save recent databases: " & e.msg
    false

proc addRecentFile(state: RecentFilesState, filePath: string,
                   error: var string): RecentFilesState =
  if filePath.len == 0 or not fileExists(filePath):
    return state
  let bookmarkOpt = createBookmarkForFile(filePath)
  if bookmarkOpt.isNone:
    return state
  let bookmark = bookmarkOpt.get()
  var newPaths: seq[string] = @[filePath]
  var newBookmarks: seq[FileBookmark] = @[bookmark]
  for i, existing in state.recentFiles:
    if existing != filePath and newPaths.len < MaxRecent:
      newPaths.add existing
      if i < state.recentFileBookmarks.len:
        newBookmarks.add state.recentFileBookmarks[i]
  result = RecentFilesState(recentFiles: newPaths, recentFileBookmarks: newBookmarks)
  discard saveRecentFiles(result, error)

proc clearRecentFiles(state: RecentFilesState, error: var string): RecentFilesState =
  result = RecentFilesState()
  discard saveRecentFiles(result, error)

proc withoutIndex(state: RecentFilesState, index: int): RecentFilesState =
  for i, path in state.recentFiles:
    if i == index:
      continue
    result.recentFiles.add path
    if i < state.recentFileBookmarks.len:
      result.recentFileBookmarks.add state.recentFileBookmarks[i]

proc openRecentFile*(state: RecentFilesState, fileIndex: int,
                     error: var string): OpenRecentFileResult =
  if fileIndex < 0 or fileIndex >= state.recentFileBookmarks.len:
    return OpenRecentFileResult(status: rosInvalidIndex, state: state,
                                message: "Invalid recent database index")
  let bookmark = state.recentFileBookmarks[fileIndex]
  if resolveBookmark(bookmark).isNone:
    let newState = withoutIndex(state, fileIndex)
    discard saveRecentFiles(newState, error)
    return OpenRecentFileResult(
      status: rosBookmarkInvalid,
      state: newState,
      message: "The recent database is no longer accessible:\n" & bookmark.path)
  if not fileExists(bookmark.path):
    let newState = withoutIndex(state, fileIndex)
    discard saveRecentFiles(newState, error)
    return OpenRecentFileResult(
      status: rosFileNotFound,
      state: newState,
      message: "The recent database no longer exists at:\n" & bookmark.path)
  OpenRecentFileResult(status: rosSuccess, state: state,
                       path: bookmark.path, message: "")

proc savePreferences(settings: Settings, error: var string): bool =
  if not ensureDir():
    error = "Could not create the configuration directory: " & configDir()
    return false
  try:
    writeFile(prefsPath(),
      "pageSize=" & $settings.pageSize & "\n" &
      "busyTimeoutMs=" & $settings.busyTimeoutMs & "\n" &
      "queryTimeoutMs=" & $settings.queryTimeoutMs & "\n" &
      "openReadOnly=" & (if settings.openReadOnly: "true" else: "false") & "\n")
    true
  except IOError as e:
    error = "Could not save preferences: " & e.msg
    false

proc recentPaths*(settings: Settings): seq[string] =
  settings.recentFiles.recentFiles

proc recentIndex*(settings: Settings, path: string): int =
  for i, p in settings.recentFiles.recentFiles:
    if p == path:
      return i
  -1

proc loadSettings*(): Settings =
  loadPreferences(result, result.error)
  result.recentFiles = loadRecent(result.error)
  result.sqlHistory = loadSqlHistory(result.error)

proc rememberDatabase*(settings: var Settings, path: string) =
  var saveError = ""
  settings.recentFiles = addRecentFile(settings.recentFiles, path, saveError)
  if saveError.len > 0:
    settings.error = saveError

proc clearRecent*(settings: var Settings) =
  var saveError = ""
  settings.recentFiles = clearRecentFiles(settings.recentFiles, saveError)
  if saveError.len > 0:
    settings.error = saveError

proc openRecent*(settings: var Settings, index: int): OpenRecentFileResult =
  var saveError = ""
  result = openRecentFile(settings.recentFiles, index, saveError)
  settings.recentFiles = result.state
  if saveError.len > 0:
    settings.error = saveError

proc setPreferences*(settings: var Settings, pageSize, busyTimeoutMs,
                    queryTimeoutMs: int, openReadOnly: bool): bool =
  if pageSize < 25 or pageSize > 5000:
    settings.error = "Page size must be between 25 and 5000"
    return false
  if busyTimeoutMs < 0 or busyTimeoutMs > 3600000:
    settings.error = "Busy timeout must be between 0 and 3600000 ms"
    return false
  if queryTimeoutMs < 0 or queryTimeoutMs > 3600000:
    settings.error = "Query timeout must be between 0 and 3600000 ms"
    return false
  var updated = settings
  updated.pageSize = pageSize
  updated.busyTimeoutMs = busyTimeoutMs
  updated.queryTimeoutMs = queryTimeoutMs
  updated.openReadOnly = openReadOnly
  var saveError = ""
  if not savePreferences(updated, saveError):
    settings.error = saveError
    return false
  settings = updated
  true

proc setPageSize*(settings: var Settings, pageSize: int): bool =
  settings.setPreferences(pageSize, settings.busyTimeoutMs,
                          settings.queryTimeoutMs, settings.openReadOnly)
