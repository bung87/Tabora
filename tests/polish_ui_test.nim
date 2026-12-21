## Milestone 5 UI polish checks: sidebar/grid context menus and dismissal,
## SQL history popup, SQL editor line-number gutter, and keyboard shortcuts.

import std/[os, strutils, math]
import nimui/core/[component, item_renderer, screen]
import nimui/containers/[tree_view, tree_view_node, table_view]
import nimui/containers/menus/[menu, menu_item, menu_bar]
import nimui/containers/dialogs/[dialog, dialog_button]
import nimui/components/[button, text_area, vertical_scroll, text_styling]
import nimui/backend/input_impl
import nimui/backend/frame_pump
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/backend/text_input_hooks
import nimui/backend/renderer/pixie/text_input_impl
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/app/sql_highlight
import ../src/ui/main_window
import ../src/database/[types, driver]
import ../src/database/sqlite/driver

const Root = currentSourcePath().parentDir().parentDir()

let work = getTempDir() / ("tabora_polish_test_" & $getCurrentProcessId())
let cfg = work / "config"
let dbPath = work / "polish.db"
createDir(cfg)
createDir(work)
putEnv("XDG_CONFIG_HOME", cfg)

block createDb:
  let db = newSqliteDriver()
  db.open(dbPath, createNew = true)
  discard db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT, note TEXT)")
  discard db.execute("CREATE TABLE scratch (id INTEGER PRIMARY KEY)")
  discard db.execute("CREATE VIEW item_names AS SELECT id, name FROM items")
  discard db.execute("CREATE INDEX idx_items_name ON items(name)")
  discard db.execute("CREATE TRIGGER trg_items AFTER INSERT ON items BEGIN " &
                     "UPDATE items SET note = 'seen' WHERE id = NEW.id; END")
  discard db.execute("INSERT INTO items (name, note) VALUES ('alpha', 'first')")
  discard db.execute("INSERT INTO items (name, note) VALUES ('beta', 'second')")
  db.close()

addAssetRoot(Root / "resources")
applyTaboraTheme()
let scr = screen.instance()
scr.width = 1200
scr.height = 800
let app = newTaboraApp()
app.install()
app.openDatabase(dbPath)
app.selectTable("items", true)
settle()

proc center(c: Component): (float, float) =
  (c.screenLeft() + c.width() / 2.0, c.screenTop() + c.height() / 2.0)

proc rightClick(x, y: float) =
  handleMouseButton(true, mouseRight, x, y)
  handleMouseButton(false, mouseRight, x, y)
  settle()

proc leftClick(x, y: float) =
  handleMouseButton(true, mouseLeft, x, y)
  handleMouseButton(false, mouseLeft, x, y)
  settle()

proc popupMenu(): Menu =
  for r in scr.rootComponents:
    if r of Menu and r.id == "taboraPopupMenu": return Menu(r)
  nil

proc popupItem(id: string): MenuItem =
  let menu = popupMenu()
  doAssert menu != nil, "expected an open popup menu"
  let item = findComponent[MenuItem](menu, id)
  doAssert item != nil, "missing popup item " & id
  item

proc clickPopupItem(id: string) =
  let item = popupItem(id)
  let (x, y) = center(item)
  leftClick(x, y)
  # Menu activation schedules its close callback with a 100 ms timer.
  pumpFrame(1000.0)
  pumpFrame(1200.0)
  settle()

proc treeNodeRenderer(tree: TreeView, name: string): ItemRenderer =
  let node = tree.findNode(name, "text")
  doAssert node != nil, "missing sidebar node " & name
  tree.selectedNode = node
  settle()
  result = findComponent[ItemRenderer](node, "")
  doAssert result != nil, "missing node renderer for " & name
  settle()

proc firstGridCell(colId: string): (int, ItemRenderer) =
  let grid = findComponent[TableView](app.window.rootComponent(), "browseGrid")
  doAssert grid != nil, "browse grid missing"
  let contents = findComponent[Component](grid, "scrollview-contents", recursive = false)
  doAssert contents != nil and contents.childComponents.len > 0, "no rendered rows"
  let row = ItemRenderer(contents.childComponents[0])
  for child in row.childComponents:
    if child of ItemRenderer and child.id == colId & "Renderer":
      return (row.itemIndex, ItemRenderer(child))
  doAssert false, "missing cell renderer " & colId

# --- SQL editor line-number gutter -----------------------------------------
let sqlGutter = findComponent[Component](app.window.rootComponent(), "sqlGutter")
let sqlEditor = findComponent[TextArea](app.window.rootComponent(), "sqlEditor")
app.window.switchToSql()
app.window.setSqlText("SELECT 1;\nSELECT 2;\nSELECT 3;")
settle()
doAssert sqlGutter.getTextDisplay().textVal == "1\n2\n3",
  "gutter=" & sqlGutter.getTextDisplay().textVal

# Syntax highlighting applies color spans to the SQL editor and updates on change.
app.window.setSqlText("-- note\nSELECT 'x', 42, ?1;")
settle()
var seenKinds: set[SqlHighlightKind] = {}
for span in sqlEditor.styleSpans():
  for kind in SqlHighlightKind:
    if span.color == sqlHighlightRgb(kind):
      seenKinds.incl kind
doAssert shComment in seenKinds, "comment should be highlighted"
doAssert shKeyword in seenKinds, "keyword should be highlighted"
doAssert shString in seenKinds, "string should be highlighted"
doAssert shNumber in seenKinds, "number should be highlighted"
doAssert shParameter in seenKinds, "parameter should be highlighted"
app.window.setSqlText("SELECT 1;")
settle()
doAssert sqlEditor.styleSpans().len > 0
for span in sqlEditor.styleSpans():
  for kind in SqlHighlightKind:
    doAssert span.color != sqlHighlightRgb(shComment), "old comment span should be gone"
app.window.setSqlText("SELECT 1;\nSELECT 2;\nSELECT 3;")
settle()

var manyLines = ""
for i in 1 .. 80:
  if manyLines.len > 0: manyLines.add "\n"
  manyLines.add "SELECT " & $i & ";"
app.window.setSqlText(manyLines)
settle()
let gutterLines = sqlGutter.getTextDisplay().textVal.splitLines()
doAssert gutterLines.len >= 2 and gutterLines.len < 80,
  "gutter should show only visible lines, got " & $gutterLines.len
doAssert gutterLines[0] == "1"
let vs = findComponent[VerticalScroll](sqlEditor, "textarea-vscroll")
doAssert vs != nil
let jump = min(10.0, vs.max())
if jump >= 1.0:
  vs.pos = jump
  settle()
  let scrolledLines = sqlGutter.getTextDisplay().textVal.splitLines()
  doAssert scrolledLines[0] == $(int(round(jump)) + 1),
    "scrolled gutter starts at " & scrolledLines[0]

# --- Sidebar context menus --------------------------------------------------
let tree = findComponent[TreeView](app.window.rootComponent(), "dbTree")
let itemsRenderer = treeNodeRenderer(tree, "items")
let (ix, iy) = center(Component(itemsRenderer))
rightClick(ix, iy)
doAssert popupMenu() != nil, "sidebar right-click should open a menu"
doAssert popupItem("ctxBrowse") != nil
doAssert popupItem("ctxCopyName") != nil
doAssert popupItem("ctxCopySql") != nil
doAssert popupItem("ctxRenameTable") != nil
doAssert popupItem("ctxAddColumn") != nil
doAssert popupItem("ctxRenameColumn") != nil
doAssert popupItem("ctxDropColumn") != nil
doAssert popupItem("ctxDrop").text.startsWith("Drop Table")
doAssert findComponent[MenuItem](popupMenu(), "ctxEditSql") == nil
setClipboard("")
clickPopupItem("ctxCopyName")
doAssert getClipboard() == "items", getClipboard()
doAssert popupMenu() == nil, "menu should close after activating an item"

let viewRenderer = treeNodeRenderer(tree, "item_names")
let (vx, vy) = center(Component(viewRenderer))
rightClick(vx, vy)
doAssert popupItem("ctxEditSql").text == "Edit View SQL..."
doAssert findComponent[MenuItem](popupMenu(), "ctxRenameTable") == nil
doAssert popupItem("ctxDrop").text == "Drop View..."
# Clicking outside dismisses the popup and clears the window's reference.
leftClick(1100.0, 650.0)
doAssert popupMenu() == nil, "outside click should close the popup menu"
# A fresh context menu still opens after dismissal.
rightClick(vx, vy)
doAssert popupMenu() != nil
leftClick(1100.0, 650.0)

let idxRenderer = treeNodeRenderer(tree, "idx_items_name")
let (dx, dy) = center(Component(idxRenderer))
rightClick(dx, dy)
doAssert popupItem("ctxCopySql") != nil
doAssert popupItem("ctxEditSql").text == "Edit Index SQL..."
doAssert popupItem("ctxDrop").text == "Drop Index..."
leftClick(1100.0, 650.0)

let trgRenderer = treeNodeRenderer(tree, "trg_items")
let (tx, ty) = center(Component(trgRenderer))
rightClick(tx, ty)
doAssert popupItem("ctxEditSql").text == "Edit Trigger SQL..."
doAssert popupItem("ctxDrop").text == "Drop Trigger..."
leftClick(1100.0, 650.0)

# --- Grid context menu ------------------------------------------------------
app.selectTable("items", true)
settle()
let (rowIndex, cell) = firstGridCell("c0")
doAssert rowIndex == 0
let (cx, cy) = center(Component(cell))
rightClick(cx, cy)
doAssert popupItem("ctxEditCell") != nil
doAssert popupItem("ctxSetNull") != nil
doAssert popupItem("ctxInsertRow") != nil
doAssert popupItem("ctxDeleteRow") != nil
doAssert popupItem("ctxCopyCell") != nil
doAssert not popupItem("ctxEditCell").disabled
setClipboard("")
clickPopupItem("ctxCopyCell")
let copied = getClipboard()
doAssert copied == "1", "expected id cell '1', got '" & copied & "'"
doAssert popupMenu() == nil

# Read-only view: edit actions are disabled, copy still works.
app.selectTable("item_names", true)
settle()
let (_, viewCell) = firstGridCell("c1")
let (vcx, vcy) = center(Component(viewCell))
rightClick(vcx, vcy)
doAssert popupItem("ctxEditCell").disabled
doAssert popupItem("ctxSetNull").disabled
doAssert popupItem("ctxInsertRow").disabled
doAssert popupItem("ctxDeleteRow").disabled
doAssert not popupItem("ctxCopyCell").disabled
setClipboard("")
clickPopupItem("ctxCopyCell")
doAssert getClipboard() == "alpha", getClipboard()

# --- Keyboard shortcuts -----------------------------------------------------
ctrlDown = true
handleKey(true, 49) # Ctrl+1
ctrlDown = false
settle()
doAssert app.window.currentTab() == 0, $app.window.currentTab()
ctrlDown = true
handleKey(true, 50) # Ctrl+2
ctrlDown = false
settle()
doAssert app.window.currentTab() == 1, $app.window.currentTab()
ctrlDown = true
handleKey(true, 51) # Ctrl+3
ctrlDown = false
settle()
doAssert app.window.currentTab() == 2, $app.window.currentTab()

# Ctrl+Enter executes the statement at the caret (last statement in the editor).
app.window.setSqlText("SELECT 1 AS one;\nSELECT 42 AS answer;\nSELECT 3 AS three;")
settle()
sqlEditor.getTextInput().caretIndex = 24 # inside second statement
ctrlDown = true
handleKey(true, 13)
ctrlDown = false
settle()
doAssert app.state.sqlResult.rows.len == 1
doAssert app.state.sqlResult.rows[0][0].intVal == 42
doAssert app.state.settings.sqlHistory.len == 1
doAssert app.state.settings.sqlHistory[0].contains("SELECT 42")

# Ctrl+R reverts an uncommitted change after confirmation.
app.window.setSqlText("UPDATE items SET name = 'changed' WHERE id = 1")
app.executeSql()
settle()
doAssert app.state.driver.inTransaction()
ctrlDown = true
handleKey(true, 82) # Ctrl+R
ctrlDown = false
settle()
let confirmDlg = block:
  var found: Dialog = nil
  for r in scr.rootComponents:
    if r of Dialog and not r.hidden: found = Dialog(r)
  found
doAssert confirmDlg != nil, "Ctrl+R should open the revert confirmation"
confirmDlg.hideDialog(DialogButtonYes)
settle()
doAssert not app.state.driver.inTransaction()
let reverted = app.state.driver.query("SELECT name FROM items WHERE id = 1", @[], 10)
doAssert reverted.rows[0][0].textVal == "alpha", reverted.rows[0][0].textVal

# --- SQL history popup ------------------------------------------------------
let historyButton = findComponent[Component](app.window.rootComponent(), "sqlHistory")
let (hx, hy) = center(historyButton)
leftClick(hx, hy)
let historyMenu = popupMenu()
doAssert historyMenu != nil, "History button should open the history popup"
doAssert findComponent[MenuItem](historyMenu, "sqlHistory0") != nil
doAssert findComponent[MenuItem](historyMenu, "sqlHistory1") != nil
doAssert findComponent[MenuItem](historyMenu, "sqlHistoryClear") != nil
# Pick the older entry (index 1); the editor fills with that statement.
clickPopupItem("sqlHistory1")
doAssert popupMenu() == nil
doAssert app.window.currentTab() == 2
doAssert app.window.sqlText().contains("SELECT 42"), app.window.sqlText()
doAssert not app.window.sqlText().contains("UPDATE items")
# Reopen and pick the newest entry (index 0).
leftClick(hx, hy)
clickPopupItem("sqlHistory0")
doAssert app.window.sqlText().contains("UPDATE items"), app.window.sqlText()

# Clear history through the menu.
leftClick(hx, hy)
clickPopupItem("sqlHistoryClear")
doAssert popupMenu() == nil
doAssert app.state.settings.sqlHistory.len == 0
doAssert app.window.sqlText().contains("UPDATE items")

# Empty history shows a disabled placeholder.
leftClick(hx, hy)
doAssert popupItem("sqlHistoryEmpty").disabled
leftClick(1100.0, 650.0)
doAssert popupMenu() == nil

# --- Edit menu: undo / redo / select all for the focused text input ---------
app.window.switchToSql()
app.window.setSqlText("SELECT 1;")
sqlEditor.focus = true
settle()
let baseline = app.window.sqlText()
handleTextInput("2")
settle()
let changed = app.window.sqlText()
doAssert changed != baseline and changed.contains("2"), changed
let miUndo = findComponent[MenuItem](app.window.rootComponent(), "miUndo")
let miRedo = findComponent[MenuItem](app.window.rootComponent(), "miRedo")
let miCut = findComponent[MenuItem](app.window.rootComponent(), "miCut")
let miCopy = findComponent[MenuItem](app.window.rootComponent(), "miCopy")
let miPaste = findComponent[MenuItem](app.window.rootComponent(), "miPaste")
let miSelectAll = findComponent[MenuItem](app.window.rootComponent(), "miSelectAll")
doAssert miUndo != nil and miRedo != nil and miSelectAll != nil
doAssert miCut != nil and miCopy != nil and miPaste != nil
doAssert miCut.disabled and miCopy.disabled, "Cut/Copy need a selection"
doAssert not miUndo.disabled, "Undo should be enabled after typing"
doAssert miRedo.disabled, "Redo should be disabled until something was undone"
doAssert not miSelectAll.disabled, "Select All should be enabled for focused text"

proc clickEditMenuItem(item: MenuItem) =
  let menuBar = findComponent[MenuBar](app.window.rootComponent(), "menuBar")
  let barButtons = findComponents[Button](menuBar)
  doAssert barButtons.len >= 2
  let (ex, ey) = center(barButtons[1])
  leftClick(ex, ey)
  settle()
  doAssert not Component(item).hidden, "Edit menu should be open"
  let (ix, iy) = center(Component(item))
  leftClick(ix, iy)
  pumpFrame(1000.0)
  pumpFrame(1200.0)
  settle()

clickEditMenuItem(miUndo)
doAssert app.window.sqlText() == baseline, app.window.sqlText()
doAssert miUndo.disabled, "Undo should be disabled at the start of history"
doAssert not miRedo.disabled, "Redo should be enabled after undo"

clickEditMenuItem(miRedo)
doAssert app.window.sqlText() == changed, app.window.sqlText()
doAssert not miUndo.disabled
doAssert miRedo.disabled

clickEditMenuItem(miSelectAll)
doAssert app.window.sqlSelectedText() == app.window.sqlText(),
  "Select All should select the whole editor text"
doAssert not miCopy.disabled and not miCut.disabled

setClipboard("")
clickEditMenuItem(miCopy)
doAssert getClipboard() == app.window.sqlText(),
  "clip='" & getClipboard() & "' sql='" & app.window.sqlText() & "' selDisabled=" & $miCopy.disabled

app.window.setSqlText("-- ")
settle()
doAssert not miPaste.disabled
clickEditMenuItem(miPaste)
doAssert app.window.sqlText() == changed & "-- ", app.window.sqlText()

clickEditMenuItem(miSelectAll)
clickEditMenuItem(miCut)
doAssert getClipboard() == changed & "-- ", getClipboard()
doAssert app.window.sqlText() == "", app.window.sqlText()
doAssert miCut.disabled and miCopy.disabled
clickEditMenuItem(miPaste)
doAssert app.window.sqlText() == changed & "-- ", app.window.sqlText()

doAssert app.closeDatabase()
removeDir(work)
echo "polish UI test passed"
