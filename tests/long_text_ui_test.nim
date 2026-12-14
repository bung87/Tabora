## Regression: long cell values must not blow up row heights or scrolling.
## The assignment database from a real project exposed this: full JSON documents
## were wrapped into multi-line grid cells and scrolling became unusable.

import std/[os, strutils]
import pixie
import ui/core/[component, item_renderer]
import ui/core/screen
import ui/containers/table_view
import ui/containers/scroll_view
import ui/components/label
import ui/backend/screen_impl
import ui/backend/embedded_assets
import ../src/ui/theme
import ../src/ui/grid
import ../src/app/application
import ../src/app/state
import ../src/ui/main_window
import ../src/database/[types, driver]
import ../src/database/sqlite/driver

const Root = currentSourcePath().parentDir().parentDir()

let cfg = getTempDir() / ("tabora_long_cfg_" & $getCurrentProcessId())
let dbPath = getTempDir() / ("tabora_long_" & $getCurrentProcessId() & ".db")
createDir(cfg)
putEnv("XDG_CONFIG_HOME", cfg)
if fileExists(dbPath): removeFile(dbPath)

block createData:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = true)
  discard db.execute("CREATE TABLE long_text (id INTEGER PRIMARY KEY, body TEXT)")
  db.beginTransaction()
  let body = "{\"prompt\":\"" & repeat("lorem ipsum dolor sit amet ", 600) & "\"}"
  for i in 1 .. 300:
    discard db.execute("INSERT INTO long_text (body) VALUES (?)", @[dbText(body & $i)])
  db.commitTransaction()
  db.close()

applyTaboraTheme()
addAssetRoot(Root / "resources")
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()
app.openDatabase(dbPath)
app.selectTable("long_text", true)
settle()

doAssert app.state.browse.total == 300
doAssert app.state.browse.rows.len == 200
let tv = findComponent[TableView](app.window.rootComponent(), "browseGrid")
for row in findComponents[ItemRenderer](tv):
  if row.itemIndex < 0: continue
  doAssert row.height() < 40.0, "row " & $row.itemIndex & " height=" & $row.height()
  for lbl in findComponents[Label](row):
    if lbl.text.len > 20:
      doAssert lbl.text.len <= MaxCellChars + 3, $lbl.text.len
      doAssert not lbl.getTextDisplay().displayData.wordWrap

var img = newImage(1200, 800)
renderScreen(img)
img.writeFile("/tmp/tabora_long_text.png")

# Scrolling must stay cheap and must not create giant wrapped rows.
for pos in [500.0, 5000.0, 20000.0, 50000.0]:
  tv.vscrollPos = pos
  settle()
  renderScreen(img)

discard app.closeDatabase()
removeFile(dbPath)
if fileExists(dbPath & "-wal"): removeFile(dbPath & "-wal")
if fileExists(dbPath & "-shm"): removeFile(dbPath & "-shm")
removeDir(cfg)
echo "long-text scroll test passed"
