## Regression: long cell values must not blow up row heights or scrolling.
## The assignment database from a real project exposed this: full JSON documents
## were wrapped into multi-line grid cells and scrolling became unusable.

import std/[os, strutils]
import pixie
import nimui/core/[component, item_renderer]
import nimui/core/screen
import nimui/containers/table_view
import nimui/containers/scroll_view
import nimui/containers/dialogs/[dialog, dialog_button]
import nimui/components/[label, text_area, vertical_scroll]
import nimui/backend/input_impl
import nimui/backend/text_input_hooks
import nimui/backend/renderer/pixie/text_field as pixieTextField
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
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

addAssetRoot(Root / "resources")
applyTaboraTheme()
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

# TEXT cells always use a reasonably tall, scrollable multiline editor.
app.window.actions.onCellDoubleClicked(0, 1)
settle()
doAssert scr.rootComponents.len > 0 and scr.rootComponents[^1] of Dialog
let dlg = Dialog(scr.rootComponents[^1])
let editor = findComponent[TextArea](dlg, "formField0")
doAssert editor != nil, "TEXT cell should use a multiline editor"
doAssert editor.height() >= 160.0, "editor height=" & $editor.height()
let editorScroll = findComponent[VerticalScroll](editor, "textarea-vscroll", recursive = false)
doAssert editorScroll != nil, "long TEXT value should have a vertical scrollbar"
doAssert editor.focus(), "TEXT editor should be focused when the dialog opens"
doAssert pixieTextField.isActive(editor.getTextInput().tf), "TEXT backend editor should be active on open"
let textOnOpen = editor.text
handleTextInput("A")
settle()
doAssert editor.text != textOnOpen and editor.text.contains("A"),
  "focused TEXT editor should accept input without requiring another click"

# The modal overlay must prevent the table underneath from consuming the wheel.
let backgroundX = tv.screenLeft() + 50.0
let backgroundY = tv.screenTop() + tv.height() - 40.0
handleMouseMove(backgroundX, backgroundY)
let tableScrollBefore = tv.vscrollPos()
handleMouseWheel(1.0, backgroundX, backgroundY)
settle(1)
doAssert tv.vscrollPos() == tableScrollBefore,
  "background table scrolled from " & $tableScrollBefore & " to " & $tv.vscrollPos()

# The same wheel gesture inside the dialog scrolls the text editor.
let editorX = editor.screenLeft() + editor.width() / 2.0
let editorY = editor.screenTop() + editor.height() / 2.0
handleMouseMove(editorX, editorY)
let editorScrollBefore = editorScroll.pos
handleMouseWheel(1.0, editorX, editorY)
settle()
doAssert editorScroll.pos > editorScrollBefore,
  "editor scroll stayed at " & $editorScroll.pos
doAssert editor.getTextInput().tf.scrollTop == int(editorScroll.pos),
  "renderer scrollTop=" & $editor.getTextInput().tf.scrollTop & " scrollbar=" & $editorScroll.pos

# Clicking the text area must focus the native editor and accept text input.
renderScreen(img)
handleMouseButton(true, mouseLeft, editorX, editorY)
handleMouseButton(false, mouseLeft, editorX, editorY)
settle()
doAssert editor.focus(), "TEXT editor did not receive component focus"
doAssert pixieTextField.isActive(editor.getTextInput().tf), "TEXT backend editor is not active"
let textBeforeInput = editor.text
handleTextInput("X")
settle()
doAssert editor.text != textBeforeInput and editor.text.contains("X"),
  "TEXT input did not change the editor value"
renderScreen(img)
img.writeFile("/tmp/tabora_edit_cell_text.png")
dlg.hideDialog(DialogButtonOk)
settle()
doAssert app.state.browse.rows[0][1].textVal.contains("X"),
  "OK should save the edited TEXT value"

discard app.closeDatabase()
removeFile(dbPath)
if fileExists(dbPath & "-wal"): removeFile(dbPath & "-wal")
if fileExists(dbPath & "-shm"): removeFile(dbPath & "-shm")
removeDir(cfg)
echo "long-text scroll test passed"
