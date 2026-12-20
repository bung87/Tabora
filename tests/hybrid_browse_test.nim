## Hybrid browse regression: pager buttons plus scroll-triggered incremental
## loading. Uses the 240-row `events` table in the sample database with a
## 50-row page size (5 pages).

import std/os
import pixie
import nimui/core/component
import nimui/core/item_renderer
import nimui/core/screen
import nimui/containers/table_view
import nimui/containers/scroll_view
import nimui/data/data_source
import nimui/layouts/vertical_virtual_layout
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/app/recent
import ../src/ui/main_window

const Root = currentSourcePath().parentDir().parentDir()
const SampleDb = Root / "examples" / "shop.db"

let cfg = getTempDir() / ("tabora_hybrid_cfg_" & $getCurrentProcessId())
createDir(cfg)
putEnv("XDG_CONFIG_HOME", cfg)

applyTaboraTheme()
addAssetRoot(Root / "resources")
let scr = screen.instance()
scr.width = 1200
scr.height = 800

let app = newTaboraApp()
app.install()
doAssert app.state.settings.setPageSize(50), app.state.settings.error
app.openDatabase(SampleDb)
app.selectTable("events", true)
settle()

proc currentGrid(): TableView =
  findComponent[TableView](app.window.rootComponent(), "browseGrid")
let pageLabel = findComponent[Component](app.window.rootComponent(), "browsePageLabel")
let prevButton = findComponent[Component](app.window.rootComponent(), "browsePrev")
let nextButton = findComponent[Component](app.window.rootComponent(), "browseNext")

proc scrollToBottom() =
  let grid = currentGrid()
  grid.syncComponentValidation()
  grid.vscrollPos = grid.vscrollMax()
  settle()

proc rowsLoaded(): int = app.state.browse.rows.len
proc dataRows(): int = currentGrid().dataSource.size()

proc assertContinuousRows() =
  let grid = currentGrid()
  let layout = VerticalVirtualLayout(grid.layout)
  let contents = findComponent[Component](grid, "scrollview-contents", recursive = false)
  doAssert contents != nil and contents.childComponents.len > 0
  doAssert contents.componentClipRect != nil
  doAssert abs(contents.componentClipRect.top) < 0.5,
    "virtual rows are already offset by the scroll position; clip top=" & $contents.componentClipRect.top
  let rowHeight = layout.itemHeight()
  for i, child in contents.childComponents:
    let row = ItemRenderer(child)
    doAssert abs(row.height() - rowHeight) < 0.5,
      "row height=" & $row.height() & " layout height=" & $rowHeight
    for cell in row.childComponents:
      if cell of ItemRenderer:
        doAssert abs(cell.height() - row.height()) < 0.5,
          "cell height=" & $cell.height() & " row height=" & $row.height()
    if i > 0:
      let previous = ItemRenderer(contents.childComponents[i - 1])
      doAssert row.itemIndex == previous.itemIndex + 1
    let expectedTop = float(row.itemIndex) * (rowHeight + layout.verticalSpacing()) - grid.vscrollPos()
    doAssert abs(row.top - expectedTop) < 0.5,
      "row=" & $row.itemIndex & " top=" & $row.top & " expected=" & $expectedTop

proc assertLastRowAtBottom() =
  let grid = currentGrid()
  let contents = findComponent[Component](grid, "scrollview-contents", recursive = false)
  let last = ItemRenderer(contents.childComponents[^1])
  doAssert last.itemIndex == dataRows() - 1
  let viewportBottom = grid.height() - grid.header.height()
  doAssert abs(last.top + last.height() - viewportBottom) <= 1.0,
    "last bottom=" & $(last.top + last.height()) & " viewport=" & $viewportBottom

# Initial load: only page 1 of 5.
doAssert app.state.browse.total == 240
doAssert rowsLoaded() == 50
doAssert dataRows() == 50
doAssert app.state.browseLoadedThrough == 0
doAssert app.state.browsePageIndex == 0
doAssert pageLabel.text == "Page 1 of 5"
doAssert prevButton.disabled
doAssert not nextButton.disabled
assertContinuousRows()
let initialRenderedRows = findComponent[Component](currentGrid(), "scrollview-contents", recursive = false).childComponents.len

# Wheel-sized steps must update both renderer positions and the final clip rect.
for _ in 1 .. 8:
  currentGrid().vscrollPos = currentGrid().vscrollPos() + 50.0
  settle(1)
  assertContinuousRows()

# Large jumps recycle the renderer pool without changing the fixed row metrics.
for fraction in [0.25, 0.5, 0.75]:
  currentGrid().vscrollPos = currentGrid().vscrollMax() * fraction
  settle()
  assertContinuousRows()
  doAssert findComponent[Component](currentGrid(), "scrollview-contents", recursive = false).childComponents.len == initialRenderedRows

let scrolled = newImage(1200, 800)
renderScreen(scrolled)
scrolled.writeFile("/tmp/tabora_browse_scrolled.png")

# Scrolling to the bottom appends the next page without a page click.
scrollToBottom()
doAssert rowsLoaded() == 100, $rowsLoaded()
doAssert dataRows() == 100
doAssert app.state.browseLoadedThrough == 1

scrollToBottom()
doAssert rowsLoaded() == 150
doAssert dataRows() == 150
doAssert app.state.browseLoadedThrough == 2
# Row numbers are continuous across appended pages.
doAssert currentGrid().dataSource.getItem(149).getField("rownum").toString() == "150"

# Next navigates inside already-loaded pages.
app.window.actions.onBrowseNext()
settle()
doAssert app.state.browsePageIndex == 2
doAssert rowsLoaded() == 150, "rows=" & $rowsLoaded() & " page=" & $app.state.browsePageIndex & " through=" & $app.state.browseLoadedThrough
doAssert pageLabel.text == "Page 3 of 5"

# Next beyond the loaded window fetches and appends the next page.
app.window.actions.onBrowseNext()
settle()
doAssert app.state.browseLoadedThrough == 3
doAssert rowsLoaded() == 200
doAssert dataRows() == 200
doAssert app.state.browsePageIndex == 3
doAssert pageLabel.text == "Page 4 of 5"

# Prev scrolls back to page 3; loaded rows stay in memory.
app.window.actions.onBrowsePrev()
settle()
doAssert app.state.browsePageIndex == 2
doAssert rowsLoaded() == 200
doAssert pageLabel.text == "Page 3 of 5"

# Scrolling at the end loads the final short page (40 rows).
scrollToBottom()
doAssert app.state.browseLoadedThrough == 4
doAssert rowsLoaded() == 240
doAssert dataRows() == 240

# At the very bottom of the fully loaded table the pager reports the last page.
scrollToBottom()
doAssert app.state.browsePageIndex == 4
doAssert pageLabel.text == "Page 5 of 5"
doAssert nextButton.disabled
doAssert not prevButton.disabled
assertContinuousRows()
assertLastRowAtBottom()
let bottom = newImage(1200, 800)
renderScreen(bottom)
bottom.writeFile("/tmp/tabora_browse_bottom.png")

# Prev returns to page 4 and re-enables Next (its page is already loaded).
app.window.actions.onBrowsePrev()
settle()
doAssert app.state.browsePageIndex == 3
doAssert pageLabel.text == "Page 4 of 5"
doAssert not nextButton.disabled

# A table reset returns to a single loaded page.
app.selectTable("events", true)
settle()
doAssert rowsLoaded() == 50
doAssert dataRows() == 50
doAssert app.state.browseLoadedThrough == 0
doAssert pageLabel.text == "Page 1 of 5"

# Next from a single loaded page loads page 2 immediately.
app.window.actions.onBrowseNext()
settle()
doAssert app.state.browseLoadedThrough == 1
doAssert rowsLoaded() == 100
doAssert dataRows() == 100
doAssert app.state.browsePageIndex == 1
doAssert pageLabel.text == "Page 2 of 5"

# Scrolling back to the top updates the pager to page 1.
currentGrid().syncComponentValidation()
currentGrid().vscrollPos = 0
settle()
doAssert app.state.browsePageIndex == 0
doAssert pageLabel.text == "Page 1 of 5"

discard app.closeDatabase()
removeDir(cfg)
echo "hybrid browse test passed"
