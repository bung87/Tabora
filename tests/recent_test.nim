## Recent-database persistence: JSON bookmarks, ordering, stale-entry pruning,
## clear, reload, and legacy recent.txt migration.

import std/[os, json]
import ../src/app/recent

let root = getTempDir() / ("tabora_recent_test_" & $getCurrentProcessId())
let cfg = root / "config"
let files = root / "files"
createDir(cfg)
createDir(files)
putEnv("XDG_CONFIG_HOME", cfg)
putEnv("APPDATA", cfg)

proc makeDb(name: string): string =
  result = files / name
  writeFile(result, "sqlite placeholder")

let db1 = makeDb("one.db")
let db2 = makeDb("two.db")

var settings = loadSettings()
doAssert settings.error.len == 0, settings.error
doAssert settings.recentPaths.len == 0
doAssert settings.pageSize == 200

settings.rememberDatabase(db1)
doAssert settings.recentPaths == @[db1]
settings.rememberDatabase(db2)
doAssert settings.recentPaths == @[db2, db1]
settings.rememberDatabase(db1)
doAssert settings.recentPaths == @[db1, db2]

let recentFile = cfg / "tabora" / "recent_files.json"
doAssert fileExists(recentFile)
let stored = parseFile(recentFile)
doAssert stored.kind == JArray
doAssert stored.len == 2
doAssert stored[0]["path"].getStr() == db1
doAssert stored[0].hasKey("bookmark")

settings = loadSettings()
doAssert settings.error.len == 0, settings.error
doAssert settings.recentPaths == @[db1, db2]

let opened = settings.openRecent(1)
doAssert opened.status == rosSuccess, opened.message
doAssert opened.path == db2
doAssert settings.recentPaths == @[db1, db2]

removeFile(db2)
let missing = settings.openRecent(1)
doAssert missing.status in {rosFileNotFound, rosBookmarkInvalid}, $missing.status
doAssert settings.recentPaths == @[db1]
doAssert parseFile(recentFile).len == 1

let badIndex = settings.openRecent(99)
doAssert badIndex.status == rosInvalidIndex

for i in 0 ..< 12:
  settings.rememberDatabase(makeDb("extra" & $i & ".db"))
doAssert settings.recentPaths.len == 10
doAssert settings.recentPaths[0] == files / "extra11.db"
doAssert settings.recentPaths[9] == files / "extra2.db"

settings.clearRecent()
doAssert settings.recentPaths.len == 0
doAssert parseFile(recentFile).kind == JArray
doAssert parseFile(recentFile).len == 0

let legacyDb = makeDb("legacy.db")
removeFile(recentFile)
writeFile(cfg / "tabora" / "recent.txt", legacyDb & "\n\n" & files / "missing_legacy.db" & "\n")
settings = loadSettings()
doAssert settings.error.len == 0, settings.error
doAssert settings.recentPaths == @[legacyDb, files / "missing_legacy.db"]

# SQL history is JSON-backed, newest first, deduplicated and capped.
doAssert settings.sqlHistory.len == 0
settings.addSqlHistory("SELECT 1")
settings.addSqlHistory("  SELECT 1  ")
settings.addSqlHistory("SELECT 2")
doAssert settings.sqlHistory == @["SELECT 2", "SELECT 1"]
for i in 0 ..< 25:
  settings.addSqlHistory("SELECT " & $i)
doAssert settings.sqlHistory.len == 20
doAssert settings.sqlHistory[0] == "SELECT 24"
settings = loadSettings()
doAssert settings.error.len == 0, settings.error
doAssert settings.sqlHistory.len == 20
doAssert settings.sqlHistory[0] == "SELECT 24"
doAssert settings.sqlHistory[19] == "SELECT 5"
settings.clearSqlHistory()
doAssert settings.sqlHistory.len == 0
settings = loadSettings()
doAssert settings.sqlHistory.len == 0

# Preferences: timeouts and default read-only persist.
settings = loadSettings()
doAssert settings.busyTimeoutMs == 5000
doAssert settings.queryTimeoutMs == 30000
doAssert not settings.openReadOnly
doAssert settings.setPreferences(300, 1234, 4500, true)
settings = loadSettings()
doAssert settings.error.len == 0, settings.error
doAssert settings.pageSize == 300
doAssert settings.busyTimeoutMs == 1234
doAssert settings.queryTimeoutMs == 4500
doAssert settings.openReadOnly
settings.clearRecent()
doAssert not settings.setPreferences(10, 1234, 4500, true)
doAssert settings.pageSize == 300
settings = loadSettings()
doAssert settings.pageSize == 300

removeDir(root)
echo "recent test passed"
