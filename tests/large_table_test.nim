## Milestone 5 scale check: a 100,000-row table must stay bounded in memory and
## render only the visible page/window. Thresholds are deliberately loose so
## the test catches accidental full-table loads rather than normal jitter.

import std/[os, strutils, times, osproc, math]
import nimui/core/component
import nimui/core/screen
import nimui/containers/table_view
import nimui/containers/scroll_view
import nimui/data/data_source
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import ../src/database/[types, driver, records]
import ../src/database/sqlite/driver
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/app/recent
import ../src/ui/main_window

const Root = currentSourcePath().parentDir().parentDir()
const RowCount = 100_000
const UiPageSize = 100

let work = getTempDir() / ("tabora_large_test_" & $getCurrentProcessId())
let cfg = work / "config"
let dbPath = work / "large.db"
createDir(cfg)
createDir(work)
putEnv("XDG_CONFIG_HOME", cfg)

proc rssKb(): int =
  let raw = execProcess("ps -o rss= -p " & $getCurrentProcessId())
  parseInt(raw.strip())

proc elapsedLabel(started: float): string =
  $(round((epochTime() - started) * 1000.0, 1)) & " ms"

block buildDatabase:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = true)
  discard db.execute("CREATE TABLE big (id INTEGER PRIMARY KEY, name TEXT, payload TEXT, category TEXT)")
  let started = epochTime()
  discard db.execute(
    "WITH RECURSIVE cnt(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM cnt WHERE x < " & $RowCount & ") " &
    "INSERT INTO big (id, name, payload, category) " &
    "SELECT x, 'row-' || x, printf('payload-%06d-%s', x, 'abcdefghijklmnopqrstuvwxyz0123456789'), " &
    "'cat-' || (x % 10) FROM cnt")
  echo "inserted ", RowCount, " rows in ", elapsedLabel(started)
  db.close()

let rssBefore = rssKb()
block dataLayer:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = false)
  let schema = db.readSchema()
  let big = schema.schemaTable("big")
  doAssert big.name == "big"
  doAssert big.columns.len == 4

  let started = epochTime()
  let first = fetchPage(db, big, 0, 100, "")
  let firstMs = (epochTime() - started) * 1000.0
  doAssert first.total == RowCount, $first.total
  doAssert first.rows.len == 100, $first.rows.len
  doAssert first.rows[0][1].textVal == "row-1"
  doAssert not first.readOnly

  let middle = fetchPage(db, big, 500, 100, "")
  doAssert middle.total == RowCount
  doAssert middle.rows.len == 100
  doAssert middle.rows[0][1].textVal == "row-50001", middle.rows[0][1].textVal
  doAssert middle.rows[99][1].textVal == "row-50100"

  let lastStart = epochTime()
  let last = fetchPage(db, big, 999, 100, "")
  let lastMs = (epochTime() - lastStart) * 1000.0
  doAssert last.rows.len == 100
  doAssert last.rows[0][1].textVal == "row-99901", last.rows[0][1].textVal
  doAssert last.rows[99][1].textVal == "row-100000"
  doAssert last.rows[99][3].textVal == "cat-0"

  let filtered = fetchPage(db, big, 0, 100, "row-99999")
  doAssert filtered.total == 1, $filtered.total
  doAssert filtered.rows.len == 1
  doAssert filtered.rows[0][3].textVal == "cat-9", filtered.rows[0][3].textVal

  # Repeated page walks must not accumulate rows or blow up the process.
  let walkStart = epochTime()
  for page in [0, 123, 456, 789, 999]:
    for _ in 0 ..< 4:
      let p = fetchPage(db, big, page, 100, "")
      doAssert p.rows.len == 100
  let walkMs = (epochTime() - walkStart) * 1000.0
  let rssAfterPages = rssKb()
  echo "first page ", round(firstMs, 2), " ms, last page ", round(lastMs, 2), " ms, ",
    "20 paged fetches ", round(walkMs, 2), " ms, RSS ", rssBefore, " -> ", rssAfterPages, " KB"
  doAssert firstMs < 2000.0, "first page too slow: " & $firstMs
  doAssert lastMs < 2000.0, "last page too slow: " & $lastMs
  doAssert walkMs < 10_000.0, "page walk too slow: " & $walkMs
  doAssert rssAfterPages - rssBefore < 100_000,
    "paged browsing grew RSS by " & $(rssAfterPages - rssBefore) & " KB"
  db.close()

applyTaboraTheme()
addAssetRoot(Root / "resources")
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()
doAssert app.state.settings.setPageSize(UiPageSize), app.state.settings.error
let rssBeforeUi = rssKb()
let uiStart = epochTime()
app.openDatabase(dbPath)
app.selectTable("big", true)
settle()
let uiMs = (epochTime() - uiStart) * 1000.0

doAssert app.state.browse.total == RowCount, $app.state.browse.total
doAssert app.state.browse.rows.len == UiPageSize, $app.state.browse.rows.len
let grid = findComponent[TableView](app.window.rootComponent(), "browseGrid")
doAssert grid != nil
doAssert grid.dataSource.size() == UiPageSize, $grid.dataSource.size()
let contents = findComponent[Component](grid, "scrollview-contents", recursive = false)
doAssert contents != nil and contents.childComponents.len > 0
doAssert contents.childComponents.len < UiPageSize,
  "grid should realize only visible rows, got " & $contents.childComponents.len
let firstRow = contents.childComponents[0]
doAssert abs(firstRow.height() - 24.0) < 0.5, "row height=" & $firstRow.height()
let rssAfterUi = rssKb()
echo "UI opened 100k table in ", round(uiMs, 1), " ms, realized ",
  contents.childComponents.len, " rows, RSS ", rssBeforeUi, " -> ", rssAfterUi, " KB"
doAssert uiMs < 5000.0, "UI initial browse too slow: " & $uiMs & " ms"
doAssert rssAfterUi - rssBeforeUi < 150_000,
  "UI browse grew RSS by " & $(rssAfterUi - rssBeforeUi) & " KB"

# The pager reports 1000 pages and only the first page is loaded.
let pageLabel = findComponent[Component](app.window.rootComponent(), "browsePageLabel")
doAssert pageLabel.text == "Page 1 of 1000", pageLabel.text
doAssert app.state.browseLoadedThrough == 0

doAssert app.closeDatabase()
removeDir(work)
echo "large table test passed"
