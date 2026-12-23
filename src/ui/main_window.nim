## Main window shell. This module builds and updates NimUI components only;
## it never talks to SQLite and never constructs SQL.

import std/[options, wordwrap, os, strutils, unicode, math]
import nimui/core/component
import nimui/core/screen
import nimui/call_later
import nimui/runtime_component_builder
import nimui/containers/[tab_view, tree_view, tree_view_node, table_view, vbox, hbox, box, splitter, scroll_view]
import nimui/layouts/vertical_virtual_layout
import nimui/components/[button, label, image, text_field, text_area, drop_down, vertical_scroll]
import nimui/components/text_styling
import nimui/components/text_edit_commands
import nimui/components/column
import nimui/data/data_source
import nimui/containers/menus/[menu_bar, menu, menu_item, menu_separator]
import nimui/containers/dialogs/dialogs
import nimui/containers/dialogs/dialog_button
import nimui/backend/message_box_base
import nimui/backend/text_input_hooks
from nimui/backend/text_field import clearHistory, hasSelection, selectedText,
                                    insertText, readOnly, multiline, resetSelection
import nimui/events/mouse_event
import nimui/events/ui_event
import nimui/events/keyboard_event
import nimui/events/scroll_event
import nimui/focus/focus_manager as focusManager
import nimui/util/variant
import ./variant_helpers
import ./grid
import ../app/sql_highlight

type
  PopupItem* = object
    id*: string
    text*: string
    icon*: string
    shortcut*: string
    disabled*: bool
    separator*: bool
    action*: proc()
  SidebarNode* = object
    kind*: string
    name*: string
    tableName*: string
    icon*: string

  SidebarModel* = object
    databaseLabel*: string
    tables*: seq[SidebarNode]
    views*: seq[SidebarNode]
    indexes*: seq[SidebarNode]
    triggers*: seq[SidebarNode]

  WindowActions* = object
    onOpenDatabase*: proc()
    onOpenReadOnlyDatabase*: proc()
    onNewDatabase*: proc()
    onOpenLibSqlDatabase*: proc()
    onOpenTursoDatabase*: proc()
    onOpenDuckDbDatabase*: proc()
    onNewDuckDbDatabase*: proc()
    onOpenRecent*: proc(path: string)
    onClearRecent*: proc()
    onCloseDatabase*: proc()
    onExit*: proc()
    onSaveChanges*: proc()
    onRevertChanges*: proc()
    onRefresh*: proc()
    onCreateTable*: proc()
    onCreateIndex*: proc()
    onExecuteSql*: proc()
    onRunSql*: proc()
    onRunSqlScript*: proc()
    onCompact*: proc()
    onIntegrityCheck*: proc()
    onPreferences*: proc()
    onDocumentation*: proc()
    onAbout*: proc()
    onViewStructure*: proc()
    onViewBrowse*: proc()
    onViewSql*: proc()
    onToggleSidebar*: proc()
    onBrowseRefresh*: proc()
    onBrowseSearch*: proc()
    onBrowseClear*: proc()
    onBrowseFilterColumnChanged*: proc()
    onBrowseSortChanged*: proc()
    onBrowsePrev*: proc()
    onBrowseNext*: proc()
    onBrowseScroll*: proc()
    onBrowseAdd*: proc()
    onBrowseDelete*: proc()
    onBrowseCellApply*: proc()
    onBrowseCellCancel*: proc()
    onBrowseCellEdit*: proc()
    onBrowseCellSetNull*: proc()
    onBrowseTableChanged*: proc()
    onTableSelected*: proc(table: string)
    onCellSelected*: proc(row, col: int)
    onCellDoubleClicked*: proc(row, col: int)
    onSqlHistoryPick*: proc(index: int)
    onSqlHistoryClear*: proc()
    onEditSchema*: proc(kind, name: string)
    onDropSchema*: proc(kind, name: string)
    onCopySchemaSql*: proc(kind, name: string)
    onImportCsv*: proc()
    onImportSql*: proc()
    onExportCsv*: proc()
    onExportSql*: proc()
    onCreateTrigger*: proc()
    onColumnOperation*: proc(op, table: string)

  MainWindow* = ref object
    root*: Component
    actions*: WindowActions
    menuBar: MenuBar
    recentMenu: Menu
    toolbar: Component
    splitter: Splitter
    sidebarPane: VBox
    sidebarTitle: Label
    dbTree: TreeView
    dbRootNode: TreeViewNode
    tablesNode: TreeViewNode
    viewsNode: TreeViewNode
    indexesNode: TreeViewNode
    triggersNode: TreeViewNode
    tabs: TabView
    structurePage, browsePage, sqlPage: Component
    structureHost: VBox
    structureSummary: Label
    browseHost: VBox
    browseTable: DropDown
    browseFilter: TextField
    browseFilterColumn: DropDown
    browseSort: DropDown
    browseFilterColumns: seq[string]
    browseSortSpecs: seq[(string, bool)]
    browseGrid: TableView
    browsePageLabel: Label
    browseCountLabel: Label
    browseCellValue: TextField
    browseCellStatus: Label
    browseCellApply: Button
    browseCellCancel: Button
    browseCellEdit: Button
    browseCellSetNull: Button
    sqlEditor: TextArea
    sqlGutter: Label
    sqlGutterScroll: VerticalScroll
    sqlGutterRendered: string
    sqlRefreshPending: bool
    sqlResultHost: VBox
    sqlStatus: Label
    statusDb: Label
    statusConnection: Label
    statusTable: Label
    statusRecords: Label
    statusModified: Label
    recentPaths: seq[string]
    browseTableNames: seq[string]
    browseBasePage: int
    browseLoadedThrough: int
    browseCurrentPage: int
    browsePageSize: int
    browseLoadedRows: int
    browseTotal: int64
    selectedCellRow: int
    selectedCellCol: int
    cellOriginalValue: string
    cellOriginalIsNull: bool
    cellPendingNull: bool
    cellEditable: bool
    browseGridModel: GridModel
    browseEditable: bool
    updatingUi: bool
    sidebarVisible: bool
    popupMenu: Menu
    sqlHistory: seq[string]
    editMouseDownCb {.cursor.}: proc(e: MouseEvent) {.closure.}
    editMouseUpCb {.cursor.}: proc(e: MouseEvent) {.closure.}
    editKeyDownCb {.cursor.}: proc(e: KeyboardEvent) {.closure.}
    editKeyUpCb {.cursor.}: proc(e: KeyboardEvent) {.closure.}
    shortcutKeyDownCb {.cursor.}: proc(e: KeyboardEvent) {.closure.}
    contextMouseUpCb {.cursor.}: proc(e: MouseEvent) {.closure.}

proc localizedLayout(xml: string): string =
  ## NimUI's SDL backend maps the macOS Command key to the toolkit Ctrl flag;
  ## show Cmd in shortcut labels on macOS to match what users press.
  when defined(macosx):
    result = xml.replace("Ctrl+", "Cmd+")
  else:
    result = xml

const MainLayout = """
<vbox width="100%" height="100%" style="spacing:0;padding:0;" styleName="app-shell">
  <menubar id="menuBar" width="100%" styleName="app-menubar">
    <menu id="fileMenu" text="File">
      <menuitem id="miOpen" text="Open Database..." icon="icons/16/document-open.png" shortcutText="Ctrl+O"/>
      <menuitem id="miOpenReadOnly" text="Open Database Read-Only..." icon="icons/16/document-open.png"/>
      <menuitem id="miNew" text="New Database..." icon="icons/16/document-new.png" shortcutText="Ctrl+N"/>
      <menuitem id="miOpenLibSql" text="Open as libSQL Database..." icon="icons/16/document-open.png"/>
      <menuitem id="miOpenTurso" text="Open Turso Remote Database..." icon="icons/16/document-open.png"/>
      <menuitem id="miOpenDuckDb" text="Open DuckDB Database..." icon="icons/16/document-open.png"/>
      <menuitem id="miNewDuckDb" text="New DuckDB Database..." icon="icons/16/document-new.png"/>
      <menu id="recentMenu" text="Recent Databases" icon="icons/16/document-open-recent.png"/>
      <menuseparator/>
      <menuitem id="miImportCsv" text="Import CSV..." icon="icons/16/document-open.png"/>
      <menuitem id="miImportSql" text="Import SQL..." icon="icons/16/document-open.png"/>
      <menuitem id="miExportCsv" text="Export Table as CSV..." icon="icons/16/document-save.png"/>
      <menuitem id="miExportSql" text="Export Database as SQL..." icon="icons/16/document-save.png"/>
      <menuseparator/>
      <menuitem id="miSave" text="Save Changes" icon="icons/16/document-save.png" shortcutText="Ctrl+S"/>
      <menuitem id="miRevert" text="Revert Changes" icon="icons/16/document-revert.png" shortcutText="Ctrl+R"/>
      <menuseparator/>
      <menuitem id="miCloseDb" text="Close Database" icon="icons/16/document-close.png" shortcutText="Ctrl+W"/>
      <menuseparator/>
      <menuitem id="miExit" text="Exit" icon="icons/16/application-exit.png" shortcutText="Ctrl+Q"/>
    </menu>
    <menu id="editMenu" text="Edit">
      <menuitem id="miUndo" text="Undo" icon="icons/16/edit-undo.png" disabled="true"/>
      <menuitem id="miRedo" text="Redo" icon="icons/16/edit-redo.png" disabled="true"/>
      <menuseparator/>
      <menuitem id="miCut" text="Cut" icon="icons/16/edit-cut.png" disabled="true"/>
      <menuitem id="miCopy" text="Copy" icon="icons/16/edit-copy.png" disabled="true"/>
      <menuitem id="miPaste" text="Paste" icon="icons/16/edit-paste.png" disabled="true"/>
      <menuitem id="miSelectAll" text="Select All" icon="icons/16/edit-select-all.png" disabled="true"/>
    </menu>
    <menu id="viewMenu" text="View">
      <menuitem id="miViewStructure" text="Database Structure" icon="icons/16/view-list-details.png" shortcutText="Ctrl+1"/>
      <menuitem id="miViewBrowse" text="Browse Data" icon="icons/16/view-form-table.png" shortcutText="Ctrl+2"/>
      <menuitem id="miViewSql" text="Execute SQL" icon="icons/16/utilities-terminal.png" shortcutText="Ctrl+3"/>
      <menuseparator/>
      <menuitem id="miRefresh" text="Refresh" icon="icons/16/view-refresh.png" shortcutText="F5"/>
      <menuitem id="miToggleSidebar" text="Toggle Sidebar" icon="icons/16/view-list-tree.png"/>
    </menu>
    <menu id="toolsMenu" text="Tools">
      <menuitem id="miCompact" text="Compact Database" icon="icons/16/run-build-clean.png"/>
      <menuitem id="miIntegrity" text="Integrity Check" icon="icons/16/dialog-ok-apply.png"/>
      <menuitem id="miCreateTrigger" text="Create Trigger..." icon="icons/16/trigger.png"/>
      <menuitem id="miAddColumn" text="Add Column..." icon="icons/16/insert-table-row.png"/>
      <menuitem id="miRenameColumn" text="Rename Column..." icon="icons/16/edit-rename.png"/>
      <menuitem id="miDropColumn" text="Drop Column..." icon="icons/16/edit-delete.png"/>
      <menuseparator/>
      <menuitem id="miPreferences" text="Preferences..." icon="icons/16/configure.png"/>
    </menu>
    <menu id="helpMenu" text="Help">
      <menuitem id="miDocs" text="Documentation" icon="icons/16/help-contents.png"/>
      <menuitem id="miAbout" text="About Tabora" icon="icons/16/help-about.png"/>
    </menu>
  </menubar>

  <hbox id="toolbar" width="100%" styleName="toolbar">
    <button id="tbOpen" icon="icons/22/document-open.png" styleName="toolbutton" tooltip="Open Database (Ctrl+O)"/>
    <button id="tbNew" icon="icons/22/document-new.png" styleName="toolbutton" tooltip="New Database (Ctrl+N)"/>
    <button id="tbSave" icon="icons/22/document-save.png" styleName="toolbutton" tooltip="Save Changes (Ctrl+S)"/>
    <button id="tbRevert" icon="icons/22/document-revert.png" styleName="toolbutton" tooltip="Revert Changes (Ctrl+R)"/>
    <verticalrule styleName="toolbar-separator" verticalAlign="center"/>
    <button id="tbRefresh" icon="icons/22/view-refresh.png" styleName="toolbutton" tooltip="Refresh (F5)"/>
    <verticalrule styleName="toolbar-separator" verticalAlign="center"/>
    <button id="tbCreateTable" icon="icons/22/insert-table.png" styleName="toolbutton" tooltip="Create Table"/>
    <button id="tbCreateIndex" icon="icons/22/index.png" styleName="toolbutton" tooltip="Create Index"/>
    <verticalrule styleName="toolbar-separator" verticalAlign="center"/>
    <button id="tbExecuteSql" icon="icons/22/utilities-terminal.png" styleName="toolbutton" tooltip="Execute SQL"/>
  </hbox>

  <splitter id="mainSplit" direction="horizontal" width="100%" height="100%">
    <vbox id="sidebarPane" width="220" height="100%" style="spacing:0;padding:0;" styleName="sidebar-pane">
      <hbox width="100%" styleName="sidebar-header">
        <image resource="icons/16/sqlite.png" width="16" height="16"/>
        <label id="sidebarTitle" text="Database" styleName="sidebar-title"/>
      </hbox>
      <treeview id="dbTree" width="100%" height="100%" styleName="full-width borderless db-tree"/>
    </vbox>

    <vbox id="workspace" width="100%" height="100%" style="spacing:0;padding:0;" styleName="workspace">
      <tabview id="workspaceTabs" width="100%" height="100%" styleName="no-padding no-border">
        <vbox id="structurePage" text="Database Structure" icon="icons/16/view-list-details.png" width="100%" height="100%" style="spacing:0;padding:0;">
          <hbox width="100%" styleName="sectionbar">
            <label id="structureSummary" text="No database open" styleName="small-label"/>
            <spacer width="100%"/>
            <button id="structureRefresh" icon="icons/16/view-refresh.png" styleName="iconbutton" tooltip="Refresh schema" verticalAlign="center"/>
          </hbox>
          <vbox id="structureHost" width="100%" height="100%" style="spacing:0;padding:0;"/>
        </vbox>

        <vbox id="browsePage" text="Browse Data" icon="icons/16/view-form-table.png" width="100%" height="100%" style="spacing:0;padding:0;">
          <hbox width="100%" styleName="sectionbar">
            <label text="Table:" styleName="form-label" verticalAlign="center"/>
            <dropdown id="browseTable" width="130" tooltip="Choose a table or view" verticalAlign="center"/>
            <button id="browseRefresh" icon="icons/16/view-refresh.png" styleName="iconbutton" tooltip="Reload this table" verticalAlign="center"/>
            <verticalrule styleName="status-separator" verticalAlign="center"/>
            <label text="Filter:" styleName="form-label" verticalAlign="center"/>
            <dropdown id="browseFilterColumn" width="105" tooltip="Filter a specific column" verticalAlign="center"/>
            <textfield id="browseFilter" width="115" placeholder="Contains..." verticalAlign="center"/>
            <button id="browseSearch" icon="icons/16/filter.png" styleName="iconbutton" tooltip="Apply filter" verticalAlign="center"/>
            <button id="browseClear" icon="icons/16/clear_filter.png" styleName="iconbutton" tooltip="Clear filter" verticalAlign="center"/>
            <verticalrule styleName="status-separator" verticalAlign="center"/>
            <label text="Sort:" styleName="form-label" verticalAlign="center"/>
            <dropdown id="browseSort" width="125" tooltip="Sort rows" verticalAlign="center"/>
            <spacer width="100%"/>
            <button id="browseAdd" icon="icons/16/insert-table-row.png" styleName="iconbutton" tooltip="Insert row" verticalAlign="center"/>
            <button id="browseDelete" icon="icons/16/edit-delete.png" styleName="iconbutton" tooltip="Delete selected row" verticalAlign="center"/>
          </hbox>
          <vbox id="browseHost" width="100%" height="100%" style="spacing:0;padding:0;"/>
          <hbox width="100%" styleName="pagerbar">
            <button id="browsePrev" icon="icons/16/go-previous.png" styleName="iconbutton" tooltip="Previous page" verticalAlign="center"/>
            <label id="browsePageLabel" text="Page 0 of 0" styleName="small-label" verticalAlign="center"/>
            <button id="browseNext" icon="icons/16/go-next.png" styleName="iconbutton" tooltip="Next page" verticalAlign="center"/>
            <label id="browseCountLabel" text="0 rows" styleName="dim-label" verticalAlign="center"/>
            <spacer width="100%"/>
            <label text="Cell:" styleName="form-label" verticalAlign="center"/>
            <textfield id="browseCellValue" width="180" height="24" placeholder="Select a cell" verticalAlign="center"/>
            <label id="browseCellStatus" width="44" styleName="dim-label" verticalAlign="center"/>
            <button id="browseCellApply" text="Apply" styleName="smallbutton" tooltip="Apply the edited value (Enter)" verticalAlign="center"/>
            <button id="browseCellCancel" text="Cancel" styleName="smallbutton" tooltip="Revert the edited value (Esc)" verticalAlign="center"/>
            <button id="browseCellEdit" text="Edit..." styleName="smallbutton" tooltip="Open the cell editor" verticalAlign="center"/>
            <button id="browseCellSetNull" text="Set NULL" styleName="smallbutton" tooltip="Store NULL for this cell" verticalAlign="center"/>
          </hbox>
        </vbox>

        <vbox id="sqlPage" text="Execute SQL" icon="icons/16/utilities-terminal.png" width="100%" height="100%" style="spacing:0;padding:0;">
          <hbox width="100%" styleName="sectionbar">
            <button id="sqlExecute" text="Execute" icon="icons/16/system-run.png" styleName="smallbutton" tooltip="Execute SQL (Ctrl+Enter)" verticalAlign="center"/>
            <button id="sqlExecuteAll" text="Execute All" icon="icons/16/system-run.png" styleName="smallbutton" tooltip="Execute all statements (Ctrl+Shift+Enter)" verticalAlign="center"/>
            <button id="sqlClear" text="Clear" icon="icons/16/edit-clear.png" styleName="smallbutton" tooltip="Clear editor" verticalAlign="center"/>
            <button id="sqlHistory" text="History" icon="icons/16/document-open-recent.png" styleName="smallbutton" tooltip="Recent SQL statements" verticalAlign="center"/>
            <spacer width="100%"/>
            <label id="sqlStatus" text="Ready" styleName="small-label" verticalAlign="center"/>
          </hbox>
          <splitter direction="vertical" width="100%" height="100%">
            <hbox width="100%" height="220" style="spacing:0;padding:0;">
              <label id="sqlGutter" width="42" height="100%" text="1" styleName="sql-gutter"/>
              <textarea id="sqlEditor" width="100%" height="100%" wrap="false" styleName="sql-editor"/>
            </hbox>
            <vbox id="sqlResultHost" width="100%" height="100%" style="spacing:0;padding:0;"/>
          </splitter>
        </vbox>
      </tabview>
    </vbox>
  </splitter>

  <hbox id="statusBar" width="100%" styleName="statusbar">
    <label id="statusDb" text="No database" styleName="status-label" verticalAlign="center"/>
    <verticalrule styleName="status-separator" verticalAlign="center"/>
    <label id="statusConnection" text="Disconnected" styleName="status-label" verticalAlign="center"/>
    <verticalrule styleName="status-separator" verticalAlign="center"/>
    <label id="statusTable" text="Table: —" styleName="status-label" verticalAlign="center"/>
    <verticalrule styleName="status-separator" verticalAlign="center"/>
    <label id="statusRecords" text="0 rows" styleName="status-label" verticalAlign="center"/>
    <spacer width="100%"/>
    <label id="statusModified" text="No pending changes" styleName="status-label" verticalAlign="center"/>
  </hbox>
</vbox>
"""

proc require[T](root: Component, id: string): T =
  result = findComponent[T](root, id)
  if result.isNil:
    raise newException(ValueError, "Tabora layout is missing component '" & id & "'")

proc onClick(w: MainWindow, id: string, fn: proc()) =
  let c = require[Component](w.root, id)
  c.registerEvent(EventClick, proc(e: MouseEvent) = fn())

proc setDisabled(w: MainWindow, id: string, disabled: bool) =
  let c = findComponent[Component](w.root, id)
  if not c.isNil: c.disabled = disabled

proc hasOpenDialog(): bool =
  for r in screen.instance().rootComponents:
    if not r.hidden and r.hasClass("DialogBase"): return true
  false

proc makeRecentMenuItem(w: MainWindow, index: int, path: string): MenuItem =
  result = newMenuItem(extractFilename(path), v("icons/16/sqlite.png"))
  result.id = "recent" & $index
  result.behaviours.set("tooltip", v(path))
  result.registerEvent(EventClick, proc(e: MouseEvent) =
    if not w.actions.onOpenRecent.isNil: w.actions.onOpenRecent(path))

proc buildRecentMenu(w: MainWindow) =
  w.recentMenu.removeAllComponents()
  if w.recentPaths.len == 0:
    let empty = newMenuItem("No recent databases", v("icons/16/document-open-recent.png"))
    empty.id = "recentEmpty"
    empty.disabled = true
    discard w.recentMenu.addComponent(empty)
    return
  for i, path in w.recentPaths:
    discard w.recentMenu.addComponent(makeRecentMenuItem(w, i, path))
  discard w.recentMenu.addComponent(newMenuSeparator())
  let clearItem = newMenuItem("Clear Recent Databases", v("icons/16/edit-clear.png"))
  clearItem.id = "recentClear"
  clearItem.registerEvent(EventClick, proc(e: MouseEvent) =
    if not w.actions.onClearRecent.isNil: w.actions.onClearRecent())
  discard w.recentMenu.addComponent(clearItem)

proc setSidebar*(w: MainWindow, model: SidebarModel)
proc highlightSelectedCell*(w: MainWindow)
proc setSelectedCell*(w: MainWindow, row, col: int, value: string, isNull, editable: bool)
proc showStructureEmpty*(w: MainWindow, title = "No database open",
                         body = "Use File > Open Database or the toolbar to open a SQLite, libSQL or DuckDB file.")
proc showBrowseEmpty*(w: MainWindow, title, body: string)
proc showSqlEmpty*(w: MainWindow, title = "No results yet",
                   body = "Run a statement with Ctrl+Enter. SELECT results appear here.")
proc showEmpty*(w: MainWindow, host: Component, title, body: string)
proc clearDropDown*(w: MainWindow, dd: DropDown)
proc columnAt*(w: MainWindow, screenX, screenY: float): int

proc refreshSqlGutter(w: MainWindow)
proc refreshSqlHighlight(w: MainWindow)
proc scheduleSqlRefresh(w: MainWindow)
proc setSqlText*(w: MainWindow, text: string)

proc updateSqlGutter(w: MainWindow)

proc hidePopupMenu(w: MainWindow) =
  if not w.popupMenu.isNil:
    let menu = w.popupMenu
    w.popupMenu = nil
    let ev = menu.menuEvents
    if not ev.isNil and ev.hasScreenMouseDown:
      screen.instance().unregisterEvent(EventMouseDown, ev.screenDownCb)
      screen.instance().unregisterEvent(EventRightMouseDown, ev.screenDownCb)
      ev.hasScreenMouseDown = false
    discard builderOf(menu).hide()

proc makePopupClickHandler(w: MainWindow, act: proc(), isDisabled: bool): proc(e: MouseEvent) =
  result = proc(e: MouseEvent) =
    w.hidePopupMenu()
    if not isDisabled and not act.isNil: act()

proc showPopupMenu*(w: MainWindow, x, y: float, items: seq[PopupItem]): Menu =
  w.hidePopupMenu()
  let menu = newMenu()
  menu.id = "taboraPopupMenu"
  menu.addClass("app-popup-menu")
  for item in items:
    if item.separator:
      discard menu.addComponent(newMenuSeparator())
      continue
    let icon = if item.icon.len > 0: v(item.icon) else: newVariant()
    let mi = newMenuItem(item.text, icon, item.shortcut)
    if item.id.len > 0: mi.id = item.id
    mi.disabled = item.disabled
    mi.registerEvent(EventClick, makePopupClickHandler(w, item.action, item.disabled))
    discard menu.addComponent(mi)
  menu.registerEvent(EventClose, proc(e: UIEvent) =
    if w.popupMenu == menu: w.popupMenu = nil)
  discard builderOf(menu).show()
  menu.syncComponentValidation()
  let sw = screen.instance().width
  let sh = screen.instance().height
  let maxLeft = max(0.0, sw - menu.componentWidth())
  let maxTop = max(0.0, sh - menu.componentHeight())
  menu.left = clamp(x, 0.0, maxLeft)
  menu.top = clamp(y, 0.0, maxTop)
  w.popupMenu = menu
  menu

proc sqlHistoryPreview(sql: string): string =
  var text = sql.replace("\r\n", " ").replace("\r", " ").replace("\n", " ").replace("\t", " ")
  text = text.strip()
  if text.runeLen > 64:
    text = text.runeSubStr(0, 64) & "..."
  text

proc sqlHistoryPopupItem(index: int, sql: string, pick: proc(index: int)): PopupItem =
  result = PopupItem(id: "sqlHistory" & $index, text: sqlHistoryPreview(sql),
    icon: "icons/16/utilities-terminal.png")
  result.action = proc() =
    if not pick.isNil: pick(index)

proc showSqlHistoryMenu(w: MainWindow) =
  var items: seq[PopupItem]
  if w.sqlHistory.len == 0:
    items.add PopupItem(id: "sqlHistoryEmpty", text: "No recent SQL", disabled: true)
  else:
    for i, sql in w.sqlHistory:
      items.add sqlHistoryPopupItem(i, sql, w.actions.onSqlHistoryPick)
    items.add PopupItem(separator: true)
    items.add PopupItem(id: "sqlHistoryClear", text: "Clear History",
      icon: "icons/16/edit-clear.png",
      action: proc() =
        if not w.actions.onSqlHistoryClear.isNil: w.actions.onSqlHistoryClear())
  let btn = require[Component](w.root, "sqlHistory")
  discard w.showPopupMenu(btn.screenLeft(), btn.screenTop() + btn.componentHeight(), items)

proc sidebarNodeAt(w: MainWindow, x, y: float): TreeViewNode =
  if w.dbTree.isNil or not w.dbTree.hitTest(x, y): return nil
  for c in w.dbTree.findComponentsUnderPoint(x, y):
    if c of ItemRenderer:
      let parent = c.parentComponent
      if not parent.isNil and parent.parentComponent of TreeViewNode:
        return TreeViewNode(parent.parentComponent)
  nil

proc gridRowAt(w: MainWindow, x, y: float): int =
  if w.browseGrid.isNil: return -1
  let contents = findComponent[Component](w.browseGrid, "scrollview-contents", recursive = false)
  if contents.isNil: return -1
  for c in w.browseGrid.findComponentsUnderPoint(x, y):
    var cur = c
    while not cur.isNil and cur != Component(w.browseGrid):
      if cur of ItemRenderer and cur.parentComponent == contents:
        return ItemRenderer(cur).itemIndex
      cur = cur.parentComponent
  -1

proc showSidebarContextMenu(w: MainWindow, node: TreeViewNode, x, y: float) =
  let kind = node.data.getField("kind").toString()
  let name = node.data.getField("name").toString()
  var items: seq[PopupItem]
  case kind
  of "table", "view":
    items.add PopupItem(id: "ctxBrowse", text: "Browse Data",
      icon: "icons/16/view-form-table.png",
      action: proc() =
        if not w.actions.onTableSelected.isNil: w.actions.onTableSelected(name))
    items.add PopupItem(id: "ctxCopyName", text: "Copy Name",
      icon: "icons/16/edit-copy.png", action: proc() = setClipboard(name))
    items.add PopupItem(separator: true)
    items.add PopupItem(id: "ctxCopySql", text: "Copy CREATE SQL",
      icon: "icons/16/edit-copy.png",
      action: proc() =
        if not w.actions.onCopySchemaSql.isNil: w.actions.onCopySchemaSql(kind, name))
    if kind == "view":
      items.add PopupItem(id: "ctxEditSql", text: "Edit View SQL...",
        icon: "icons/16/edit-rename.png",
        action: proc() =
          if not w.actions.onEditSchema.isNil: w.actions.onEditSchema(kind, name))
    else:
      items.add PopupItem(id: "ctxRenameTable", text: "Rename Table...",
        icon: "icons/16/edit-rename.png",
        action: proc() =
          if not w.actions.onEditSchema.isNil: w.actions.onEditSchema(kind, name))
    if kind == "table":
      items.add PopupItem(id: "ctxAddColumn", text: "Add Column...",
        icon: "icons/16/insert-table-row.png",
        action: proc() =
          if not w.actions.onColumnOperation.isNil: w.actions.onColumnOperation("add", name))
      items.add PopupItem(id: "ctxRenameColumn", text: "Rename Column...",
        icon: "icons/16/edit-rename.png",
        action: proc() =
          if not w.actions.onColumnOperation.isNil: w.actions.onColumnOperation("rename", name))
      items.add PopupItem(id: "ctxDropColumn", text: "Drop Column...",
        icon: "icons/16/edit-delete.png",
        action: proc() =
          if not w.actions.onColumnOperation.isNil: w.actions.onColumnOperation("drop", name))
    items.add PopupItem(separator: true)
    items.add PopupItem(id: "ctxDrop", text: (if kind == "view": "Drop View..." else: "Drop Table..."),
      icon: "icons/16/edit-delete.png",
      action: proc() =
        if not w.actions.onDropSchema.isNil: w.actions.onDropSchema(kind, name))
  of "index", "trigger":
    items.add PopupItem(id: "ctxCopyName", text: "Copy Name",
      icon: "icons/16/edit-copy.png", action: proc() = setClipboard(name))
    items.add PopupItem(id: "ctxCopySql", text: "Copy CREATE SQL",
      icon: "icons/16/edit-copy.png",
      action: proc() =
        if not w.actions.onCopySchemaSql.isNil: w.actions.onCopySchemaSql(kind, name))
    items.add PopupItem(id: "ctxEditSql",
      text: (if kind == "trigger": "Edit Trigger SQL..." else: "Edit Index SQL..."),
      icon: "icons/16/edit-rename.png",
      action: proc() =
        if not w.actions.onEditSchema.isNil: w.actions.onEditSchema(kind, name))
    items.add PopupItem(separator: true)
    items.add PopupItem(id: "ctxDrop",
      text: (if kind == "trigger": "Drop Trigger..." else: "Drop Index..."),
      icon: "icons/16/edit-delete.png",
      action: proc() =
        if not w.actions.onDropSchema.isNil: w.actions.onDropSchema(kind, name))
  else:
    items.add PopupItem(id: "ctxRefresh", text: "Refresh Schema",
      icon: "icons/16/view-refresh.png",
      action: proc() =
        if not w.actions.onRefresh.isNil: w.actions.onRefresh())
  discard w.showPopupMenu(x, y, items)

proc showGridContextMenu(w: MainWindow, row, col: int, x, y: float) =
  if not w.actions.onCellSelected.isNil: w.actions.onCellSelected(row, col)
  let cellValue = if w.cellOriginalIsNull: "NULL" else: w.cellOriginalValue
  var items: seq[PopupItem]
  items.add PopupItem(id: "ctxEditCell", text: "Edit Cell...",
    icon: "icons/16/edit-rename.png",
    disabled: not w.browseEditable or not w.cellEditable,
    action: proc() =
      if not w.actions.onBrowseCellEdit.isNil: w.actions.onBrowseCellEdit())
  items.add PopupItem(id: "ctxSetNull", text: "Set NULL",
    icon: "icons/16/edit-clear.png",
    disabled: not w.browseEditable or not w.cellEditable,
    action: proc() =
      if not w.actions.onBrowseCellSetNull.isNil: w.actions.onBrowseCellSetNull())
  items.add PopupItem(separator: true)
  items.add PopupItem(id: "ctxInsertRow", text: "Insert Row...",
    icon: "icons/16/insert-table-row.png",
    disabled: not w.browseEditable,
    action: proc() =
      if not w.actions.onBrowseAdd.isNil: w.actions.onBrowseAdd())
  items.add PopupItem(id: "ctxDeleteRow", text: "Delete Row...",
    icon: "icons/16/edit-delete.png",
    disabled: not w.browseEditable,
    action: proc() =
      if not w.actions.onBrowseDelete.isNil: w.actions.onBrowseDelete())
  items.add PopupItem(separator: true)
  items.add PopupItem(id: "ctxCopyCell", text: "Copy Cell",
    icon: "icons/16/edit-copy.png", action: proc() = setClipboard(cellValue))
  discard w.showPopupMenu(x, y, items)

proc focusedTextComponent(): Component =
  let focused = focusManager.instance().focus
  if not focused.isNil and not focused.isDisposed and focused.hasTextInput():
    focused
  else:
    nil

proc clearSqlEditorHistory(w: MainWindow) =
  ## Loading a document programmatically is not a user edit: don't leave the
  ## old document in the undo stack (NimUI's TextField history).
  if w.sqlEditor.isNil or not w.sqlEditor.hasTextInput(): return
  let tf = w.sqlEditor.getTextInput().tf
  if not tf.isNil: clearHistory(tf)

proc setSqlEditorText(w: MainWindow, text: string) =
  w.sqlEditor.text = text
  if w.sqlEditor.hasTextInput():
    let ti = w.sqlEditor.getTextInput()
    ti.text = text
    ti.validateComponent()
    let tf = ti.tf
    if not tf.isNil:
      resetSelection(tf)
      ti.caretIndex = 0
    w.clearSqlEditorHistory()

proc updateEditActions(w: MainWindow) =
  let focused = focusedTextComponent()
  let active = not focused.isNil and not focused.disabled
  var hasSel = false
  var editable = false
  if active:
    let tf = focused.getTextInput().tf
    if not tf.isNil:
      hasSel = hasSelection(tf)
      editable = not readOnly(tf)
  w.setDisabled("miUndo", not (active and canUndo(focused)))
  w.setDisabled("miRedo", not (active and canRedo(focused)))
  w.setDisabled("miCut", not (active and editable and hasSel))
  w.setDisabled("miCopy", not (active and hasSel))
  w.setDisabled("miPaste", not (active and editable))
  w.setDisabled("miSelectAll", not active)

proc editUndo(w: MainWindow) =
  let focused = focusedTextComponent()
  if not focused.isNil and not focused.disabled: undo(focused)
  w.updateEditActions()

proc editRedo(w: MainWindow) =
  let focused = focusedTextComponent()
  if not focused.isNil and not focused.disabled: redo(focused)
  w.updateEditActions()

proc editCut(w: MainWindow) =
  let focused = focusedTextComponent()
  if not focused.isNil and not focused.disabled and focused.hasTextInput():
    let tf = focused.getTextInput().tf
    if not tf.isNil and not readOnly(tf) and hasSelection(tf):
      setClipboard(selectedText(tf))
      insertText(tf, "")
  w.updateEditActions()

proc editCopy(w: MainWindow) =
  let focused = focusedTextComponent()
  if not focused.isNil and not focused.disabled and focused.hasTextInput():
    let tf = focused.getTextInput().tf
    if not tf.isNil and hasSelection(tf):
      setClipboard(selectedText(tf))
  w.updateEditActions()

proc editPaste(w: MainWindow) =
  let focused = focusedTextComponent()
  if not focused.isNil and not focused.disabled and focused.hasTextInput():
    let tf = focused.getTextInput().tf
    if not tf.isNil and not readOnly(tf):
      var pasted = getClipboard()
      if not multiline(tf):
        pasted = pasted.replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
      if pasted.len > 0: insertText(tf, pasted)
  w.updateEditActions()

proc editSelectAll(w: MainWindow) =
  let focused = focusedTextComponent()
  if not focused.isNil and not focused.disabled: selectAll(focused)
  w.updateEditActions()

proc newMainWindow*(actions: WindowActions): MainWindow =
  result = MainWindow(actions: actions, sidebarVisible: true)
  result.root = fromString(localizedLayout(MainLayout))
  if result.root.isNil:
    raise newException(ValueError, "Could not build the Tabora main window")

  let w = result
  w.menuBar = require[MenuBar](w.root, "menuBar")
  w.recentMenu = require[Menu](w.root, "recentMenu")
  w.toolbar = require[Component](w.root, "toolbar")
  w.splitter = require[Splitter](w.root, "mainSplit")
  w.sidebarPane = require[VBox](w.root, "sidebarPane")
  w.sidebarTitle = require[Label](w.root, "sidebarTitle")
  w.dbTree = require[TreeView](w.root, "dbTree")
  w.tabs = require[TabView](w.root, "workspaceTabs")
  w.structurePage = require[Component](w.root, "structurePage")
  w.browsePage = require[Component](w.root, "browsePage")
  w.sqlPage = require[Component](w.root, "sqlPage")
  w.structureHost = require[VBox](w.root, "structureHost")
  w.structureSummary = require[Label](w.root, "structureSummary")
  w.browseHost = require[VBox](w.root, "browseHost")
  w.browseTable = require[DropDown](w.root, "browseTable")
  w.browseFilter = require[TextField](w.root, "browseFilter")
  w.browseFilterColumn = require[DropDown](w.root, "browseFilterColumn")
  w.browseSort = require[DropDown](w.root, "browseSort")
  w.browsePageLabel = require[Label](w.root, "browsePageLabel")
  w.browseCountLabel = require[Label](w.root, "browseCountLabel")
  w.browseCellValue = require[TextField](w.root, "browseCellValue")
  w.browseCellStatus = require[Label](w.root, "browseCellStatus")
  w.browseCellApply = require[Button](w.root, "browseCellApply")
  w.browseCellCancel = require[Button](w.root, "browseCellCancel")
  w.browseCellEdit = require[Button](w.root, "browseCellEdit")
  w.browseCellSetNull = require[Button](w.root, "browseCellSetNull")
  w.sqlEditor = require[TextArea](w.root, "sqlEditor")
  w.sqlGutter = require[Label](w.root, "sqlGutter")
  w.sqlResultHost = require[VBox](w.root, "sqlResultHost")
  w.sqlStatus = require[Label](w.root, "sqlStatus")
  w.statusDb = require[Label](w.root, "statusDb")
  w.statusConnection = require[Label](w.root, "statusConnection")
  w.statusTable = require[Label](w.root, "statusTable")
  w.statusRecords = require[Label](w.root, "statusRecords")
  w.statusModified = require[Label](w.root, "statusModified")

  w.setSqlEditorText("-- Open a database, then write SQL here.\n" &
                     "-- Ctrl+Enter executes one statement at a time.\n")

  w.setDisabled("tbSave", true)
  w.setDisabled("tbRevert", true)
  w.setDisabled("tbRefresh", true)
  w.setDisabled("tbCreateTable", true)
  w.setDisabled("tbCreateIndex", true)
  w.setDisabled("miCloseDb", true)
  w.setDisabled("miRefresh", true)
  w.setDisabled("miCompact", true)
  w.setDisabled("miIntegrity", true)
  w.setDisabled("miCreateTrigger", true)
  w.setDisabled("miAddColumn", true)
  w.setDisabled("miRenameColumn", true)
  w.setDisabled("miDropColumn", true)
  w.setDisabled("miImportCsv", true)
  w.setDisabled("miImportSql", true)
  w.setDisabled("miExportCsv", true)
  w.setDisabled("miExportSql", true)
  w.setDisabled("miSave", true)
  w.setDisabled("miRevert", true)
  w.setDisabled("structureRefresh", true)
  w.setDisabled("browseRefresh", true)
  w.setDisabled("browseAdd", true)
  w.setDisabled("browseDelete", true)
  w.setDisabled("browseCellApply", true)
  w.setDisabled("browseCellCancel", true)
  w.setDisabled("browseCellEdit", true)
  w.setDisabled("browsePrev", true)
  w.setDisabled("browseNext", true)
  w.setDisabled("browseSearch", true)
  w.setDisabled("browseClear", true)
  w.setDisabled("browseCellSetNull", true)
  w.setDisabled("browseFilterColumn", true)
  w.setDisabled("browseSort", true)
  w.setDisabled("sqlExecute", true)
  w.setDisabled("sqlExecuteAll", true)
  w.setDisabled("browseTable", true)

  # Menu actions
  w.onClick("miOpen", proc() = actions.onOpenDatabase())
  w.onClick("miOpenReadOnly", proc() = actions.onOpenReadOnlyDatabase())
  w.onClick("miNew", proc() = actions.onNewDatabase())
  w.onClick("miOpenLibSql", proc() = actions.onOpenLibSqlDatabase())
  w.onClick("miOpenTurso", proc() = actions.onOpenTursoDatabase())
  w.onClick("miOpenDuckDb", proc() = actions.onOpenDuckDbDatabase())
  w.onClick("miNewDuckDb", proc() = actions.onNewDuckDbDatabase())
  w.onClick("miCloseDb", proc() = actions.onCloseDatabase())
  w.onClick("miSave", proc() = actions.onSaveChanges())
  w.onClick("miRevert", proc() = actions.onRevertChanges())
  w.onClick("miExit", proc() = actions.onExit())
  w.onClick("miUndo", proc() = w.editUndo())
  w.onClick("miRedo", proc() = w.editRedo())
  w.onClick("miCut", proc() = w.editCut())
  w.onClick("miCopy", proc() = w.editCopy())
  w.onClick("miPaste", proc() = w.editPaste())
  w.onClick("miSelectAll", proc() = w.editSelectAll())
  w.onClick("miViewStructure", proc() = actions.onViewStructure())
  w.onClick("miViewBrowse", proc() = actions.onViewBrowse())
  w.onClick("miViewSql", proc() = actions.onViewSql())
  w.onClick("miRefresh", proc() = actions.onRefresh())
  w.onClick("miToggleSidebar", proc() = actions.onToggleSidebar())
  w.onClick("miCompact", proc() = actions.onCompact())
  w.onClick("miIntegrity", proc() = actions.onIntegrityCheck())
  w.onClick("miCreateTrigger", proc() = actions.onCreateTrigger())
  w.onClick("miAddColumn", proc() = actions.onColumnOperation("add", ""))
  w.onClick("miRenameColumn", proc() = actions.onColumnOperation("rename", ""))
  w.onClick("miDropColumn", proc() = actions.onColumnOperation("drop", ""))
  w.onClick("miImportCsv", proc() = actions.onImportCsv())
  w.onClick("miImportSql", proc() = actions.onImportSql())
  w.onClick("miExportCsv", proc() = actions.onExportCsv())
  w.onClick("miExportSql", proc() = actions.onExportSql())
  w.onClick("miPreferences", proc() = actions.onPreferences())
  w.onClick("miDocs", proc() = actions.onDocumentation())
  w.onClick("miAbout", proc() = actions.onAbout())

  # Toolbar actions
  w.onClick("tbOpen", proc() = actions.onOpenDatabase())
  w.onClick("tbNew", proc() = actions.onNewDatabase())
  w.onClick("tbSave", proc() = actions.onSaveChanges())
  w.onClick("tbRevert", proc() = actions.onRevertChanges())
  w.onClick("tbRefresh", proc() = actions.onRefresh())
  w.onClick("tbCreateTable", proc() = actions.onCreateTable())
  w.onClick("tbCreateIndex", proc() = actions.onCreateIndex())
  w.onClick("tbExecuteSql", proc() = actions.onExecuteSql())

  w.onClick("structureRefresh", proc() = actions.onRefresh())
  w.onClick("browseRefresh", proc() = actions.onBrowseRefresh())
  w.onClick("browseSearch", proc() = actions.onBrowseSearch())
  w.onClick("browseClear", proc() = actions.onBrowseClear())
  w.onClick("browsePrev", proc() = actions.onBrowsePrev())
  w.onClick("browseNext", proc() = actions.onBrowseNext())
  w.onClick("browseAdd", proc() = actions.onBrowseAdd())
  w.onClick("browseDelete", proc() = actions.onBrowseDelete())
  w.onClick("browseCellApply", proc() = actions.onBrowseCellApply())
  w.onClick("browseCellCancel", proc() = actions.onBrowseCellCancel())
  w.onClick("browseCellEdit", proc() = actions.onBrowseCellEdit())
  w.onClick("browseCellSetNull", proc() = actions.onBrowseCellSetNull())
  w.onClick("sqlExecute", proc() = actions.onRunSql())
  w.onClick("sqlExecuteAll", proc() = actions.onRunSqlScript())
  w.onClick("sqlClear", proc() =
    w.setSqlText(""))
  w.onClick("sqlHistory", proc() = w.showSqlHistoryMenu())

  w.browseTable.registerEvent(EventChange, proc(e: UIEvent) =
    if not w.updatingUi and not w.actions.onBrowseTableChanged.isNil:
      w.actions.onBrowseTableChanged())

  w.browseFilter.registerEvent(EventKeyDown, proc(e: KeyboardEvent) =
    if e.keyCode == 13 and not w.actions.onBrowseSearch.isNil:
      w.actions.onBrowseSearch())

  w.browseFilterColumn.registerEvent(EventChange, proc(e: UIEvent) =
    if not w.updatingUi and not w.actions.onBrowseFilterColumnChanged.isNil:
      w.actions.onBrowseFilterColumnChanged())
  w.browseSort.registerEvent(EventChange, proc(e: UIEvent) =
    if not w.updatingUi and not w.actions.onBrowseSortChanged.isNil:
      w.actions.onBrowseSortChanged())

  w.browseCellValue.registerEvent(EventKeyDown, proc(e: KeyboardEvent) =
    if e.keyCode == 13 and not w.actions.onBrowseCellApply.isNil:
      w.actions.onBrowseCellApply()
    elif e.keyCode == 27 and not w.actions.onBrowseCellCancel.isNil:
      w.actions.onBrowseCellCancel())

  w.sqlEditor.registerEvent(EventChange, proc(e: UIEvent) =
    w.updateEditActions()
    w.scheduleSqlRefresh())
  w.refreshSqlGutter()
  w.refreshSqlHighlight()
  w.updateEditActions()

  # Keep Edit menu availability in sync with the focused text input. Screen
  # mouse/key dispatch happens before component focus handling, so defer the
  # refresh to the next pump.
  w.editMouseDownCb = proc(e: MouseEvent) =
    callLater(proc() =
      if not w.root.isNil and not w.root.isDisposed: w.updateEditActions())
  w.editMouseUpCb = proc(e: MouseEvent) =
    callLater(proc() =
      if not w.root.isNil and not w.root.isDisposed: w.updateEditActions())
  w.editKeyDownCb = proc(e: KeyboardEvent) =
    callLater(proc() =
      if not w.root.isNil and not w.root.isDisposed: w.updateEditActions())
  w.editKeyUpCb = proc(e: KeyboardEvent) =
    callLater(proc() =
      if not w.root.isNil and not w.root.isDisposed: w.updateEditActions())
  screen.instance().registerEvent(EventMouseDown, w.editMouseDownCb)
  screen.instance().registerEvent(EventMouseUp, w.editMouseUpCb)
  screen.instance().registerEvent(EventKeyDown, w.editKeyDownCb)
  screen.instance().registerEvent(EventKeyUp, w.editKeyUpCb)

  w.dbTree.registerEvent(EventChange, proc(e: UIEvent) =
    if w.updatingUi: return
    let node = w.dbTree.selectedNode
    if node.isNil: return
    let kind = node.data.getField("kind").toString()
    if kind in ["table", "view"]:
      let name = node.data.getField("name").toString()
      if not w.actions.onTableSelected.isNil: w.actions.onTableSelected(name))

  # Global keyboard shortcuts. These mirror the shortcut labels in the menus.
  w.shortcutKeyDownCb = proc(e: KeyboardEvent) =
    if hasOpenDialog(): return
    if e.keyCode == 116: # F5
      if not actions.onRefresh.isNil: actions.onRefresh()
      return
    if not e.ctrlKey: return
    case e.keyCode
    of 79: # O
      if not actions.onOpenDatabase.isNil: actions.onOpenDatabase()
    of 78: # N
      if not actions.onNewDatabase.isNil: actions.onNewDatabase()
    of 83: # S
      if not actions.onSaveChanges.isNil: actions.onSaveChanges()
    of 82: # R
      if not actions.onRevertChanges.isNil: actions.onRevertChanges()
    of 87: # W
      if not actions.onCloseDatabase.isNil: actions.onCloseDatabase()
    of 81: # Q
      if not actions.onExit.isNil: actions.onExit()
    of 49: # 1
      if not actions.onViewStructure.isNil: actions.onViewStructure()
    of 50: # 2
      if not actions.onViewBrowse.isNil: actions.onViewBrowse()
    of 51: # 3
      if not actions.onViewSql.isNil: actions.onViewSql()
    of 13: # Enter
      if w.tabs.pageIndex == 2:
        if e.shiftKey and not actions.onRunSqlScript.isNil:
          actions.onRunSqlScript()
        elif not actions.onRunSql.isNil:
          actions.onRunSql()
    else: discard
  screen.instance().registerEvent(EventKeyDown, w.shortcutKeyDownCb)

  # Right-click context menus for sidebar nodes and browse grid cells.
  w.contextMouseUpCb = proc(e: MouseEvent) =
    if hasOpenDialog(): return
    if not w.popupMenu.isNil and w.popupMenu.hitTest(e.screenX, e.screenY): return
    let node = w.sidebarNodeAt(e.screenX, e.screenY)
    if not node.isNil:
      w.showSidebarContextMenu(node, e.screenX, e.screenY)
      return
    if not w.browseGrid.isNil and w.browseGrid.hitTest(e.screenX, e.screenY):
      let row = w.gridRowAt(e.screenX, e.screenY)
      let col = w.columnAt(e.screenX, e.screenY)
      if row >= 0 and col >= 0:
        w.showGridContextMenu(row, col, e.screenX, e.screenY)
  screen.instance().registerEvent(EventRightMouseUp, w.contextMouseUpCb)

  w.setSidebar(SidebarModel(databaseLabel: "Database"))
  w.showStructureEmpty()
  w.showBrowseEmpty("No table selected",
                    "Choose a table in the sidebar or in the table selector above.")
  w.showSqlEmpty()
  w.buildRecentMenu()

proc rootComponent*(w: MainWindow): Component = w.root

proc disposeMainWindow*(w: MainWindow) =
  ## Detach a main window built by newMainWindow (used when rebuilding the UI
  ## after a display-scale change). Screen-level callbacks must not stay bound
  ## to the disposed window.
  if w.isNil: return
  if not w.editMouseDownCb.isNil:
    screen.instance().unregisterEvent(EventMouseDown, w.editMouseDownCb)
  if not w.editMouseUpCb.isNil:
    screen.instance().unregisterEvent(EventMouseUp, w.editMouseUpCb)
  if not w.editKeyDownCb.isNil:
    screen.instance().unregisterEvent(EventKeyDown, w.editKeyDownCb)
  if not w.editKeyUpCb.isNil:
    screen.instance().unregisterEvent(EventKeyUp, w.editKeyUpCb)
  if not w.shortcutKeyDownCb.isNil:
    screen.instance().unregisterEvent(EventKeyDown, w.shortcutKeyDownCb)
  if not w.contextMouseUpCb.isNil:
    screen.instance().unregisterEvent(EventRightMouseUp, w.contextMouseUpCb)
  w.hidePopupMenu()
  if not w.root.isNil:
    discard screen.instance().removeComponent(w.root, dispose = true)
    w.root = nil

proc setSidebarTitle*(w: MainWindow, text: string) =
  w.sidebarTitle.text = text

proc nodeVariant(node: SidebarNode): Variant =
  obj({
    "text": v(node.name),
    "name": v(node.name),
    "kind": v(node.kind),
    "tableName": v(node.tableName),
    "icon": v(node.icon)
  })

proc addNodes(group: TreeViewNode, nodes: seq[SidebarNode]) =
  for node in nodes:
    discard group.addNode(nodeVariant(node))

proc findTableNode(group: TreeViewNode, tableName: string): TreeViewNode =
  for n in group.getNodes():
    if n.data.getField("tableName").toString() == tableName: return n

proc setSidebar*(w: MainWindow, model: SidebarModel) =
  w.updatingUi = true
  try:
    let selectedTable = w.dbTree.selectedNode
    var keepTable = ""
    if not selectedTable.isNil:
      keepTable = selectedTable.data.getField("tableName").toString()

    w.dbTree.clearNodes()
    w.dbRootNode = w.dbTree.addNode(obj({
      "text": v(model.databaseLabel),
      "name": v(model.databaseLabel),
      "kind": v("root"),
      "tableName": v(""),
      "icon": v("icons/16/sqlite.png")
    }))
    w.dbRootNode.expanded = true

    w.tablesNode = w.dbRootNode.addNode(obj({
      "text": v("Tables"), "name": v("Tables"), "kind": v("group"),
      "tableName": v(""), "icon": v("icons/16/view-form-table.png")
    }))
    w.viewsNode = w.dbRootNode.addNode(obj({
      "text": v("Views"), "name": v("Views"), "kind": v("group"),
      "tableName": v(""), "icon": v("icons/16/view-list-text.png")
    }))
    w.indexesNode = w.dbRootNode.addNode(obj({
      "text": v("Indexes"), "name": v("Indexes"), "kind": v("group"),
      "tableName": v(""), "icon": v("icons/16/index.png")
    }))
    w.triggersNode = w.dbRootNode.addNode(obj({
      "text": v("Triggers"), "name": v("Triggers"), "kind": v("group"),
      "tableName": v(""), "icon": v("icons/16/trigger.png")
    }))

    addNodes(w.tablesNode, model.tables)
    addNodes(w.viewsNode, model.views)
    addNodes(w.indexesNode, model.indexes)
    addNodes(w.triggersNode, model.triggers)

    w.tablesNode.expanded = true
    w.viewsNode.expanded = true
    w.indexesNode.expanded = false
    w.triggersNode.expanded = false

    if keepTable.len > 0:
      var chosen = findTableNode(w.tablesNode, keepTable)
      if chosen.isNil: chosen = findTableNode(w.viewsNode, keepTable)
      if not chosen.isNil: w.dbTree.selectedNode = chosen
  finally:
    w.updatingUi = false

proc setRecentDatabases*(w: MainWindow, paths: seq[string]) =
  w.recentPaths = paths
  w.buildRecentMenu()

proc switchToStructure*(w: MainWindow) = w.tabs.pageIndex = 0
proc switchToBrowse*(w: MainWindow) = w.tabs.pageIndex = 1
proc switchToSql*(w: MainWindow) = w.tabs.pageIndex = 2
proc currentTab*(w: MainWindow): int = w.tabs.pageIndex

proc showStructureEmpty*(w: MainWindow, title, body: string) =
  w.structureSummary.text = title
  w.showEmpty(w.structureHost, title, body)

proc showBrowseEmpty*(w: MainWindow, title, body: string) =
  w.showEmpty(w.browseHost, title, body)
  w.browseGrid = nil
  w.browseGridModel = GridModel()
  w.selectedCellRow = -1
  w.selectedCellCol = -1
  w.cellOriginalValue = ""
  w.cellOriginalIsNull = false
  w.cellPendingNull = false
  w.browseCellValue.text = ""
  w.browseCellStatus.text = ""
  w.setDisabled("browseCellApply", true)
  w.setDisabled("browseCellCancel", true)
  w.setDisabled("browseCellEdit", true)
  w.setDisabled("browseCellSetNull", true)
  w.browseBasePage = 0
  w.browseLoadedThrough = 0
  w.browseCurrentPage = 0
  w.browseLoadedRows = 0
  w.browseTotal = 0
  w.browsePageLabel.text = "Page 0 of 0"
  w.browseCountLabel.text = "0 rows"

proc showSqlEmpty*(w: MainWindow, title, body: string) =
  w.showEmpty(w.sqlResultHost, title, body)

proc showEmpty*(w: MainWindow, host: Component, title, body: string) =
  host.removeAllComponents()
  let box = newVBox()
  box.addClass("panel-empty")
  box.percentWidth = some(100.0)
  box.percentHeight = some(100.0)
  let titleLabel = newLabel(title)
  titleLabel.addClass("empty-title")
  let bodyLabel = newLabel(body)
  bodyLabel.addClass("empty-body")
  discard box.addComponent(titleLabel)
  discard box.addComponent(bodyLabel)
  discard host.addComponent(box)

proc clearDropDown*(w: MainWindow, dd: DropDown) =
  let previous = w.updatingUi
  w.updatingUi = true
  try:
    dd.dataSource.clear()
    dd.text = ""
    dd.selectedIndex = -1
  finally:
    w.updatingUi = previous

proc fillDropDown*(w: MainWindow, dd: DropDown, items: seq[string], selected = 0) =
  let previous = w.updatingUi
  w.updatingUi = true
  try:
    dd.dataSource.clear()
    for item in items:
      discard dd.dataSource.add(obj({"text": v(item), "value": v(item)}))
    if items.len == 0 or selected < 0 or selected > items.high:
      dd.text = ""
      dd.selectedIndex = -1
    else:
      dd.selectedIndex = selected
  finally:
    w.updatingUi = previous

proc setBrowseTables*(w: MainWindow, names: seq[string], selected: string) =
  w.browseTableNames = names
  var index = -1
  for i, name in names:
    if name == selected: index = i
  w.fillDropDown(w.browseTable, names, index)
  if names.len > 0 and index < 0:
    w.browseTable.text = "Choose table..."
  w.setDisabled("browseTable", names.len == 0)

proc selectedBrowseTable*(w: MainWindow): string =
  let idx = w.browseTable.selectedIndex
  if idx >= 0 and idx < w.browseTableNames.len: w.browseTableNames[idx] else: ""

proc selectedBrowseRow*(w: MainWindow): int =
  if w.browseGrid.isNil: -1 else: w.browseGrid.selectedIndex

proc selectedBrowseCell*(w: MainWindow): (int, int) =
  result = (w.selectedCellRow, w.selectedCellCol)

proc updateBrowseButtons*(w: MainWindow) =
  let hasRow = w.selectedBrowseRow() >= 0
  let hasCell = w.selectedCellRow >= 0 and w.selectedCellCol >= 0
  w.setDisabled("browseAdd", not w.browseEditable)
  w.setDisabled("browseDelete", not w.browseEditable or not hasRow)
  w.setDisabled("browseCellValue", not hasCell)
  w.setDisabled("browseCellEdit", not w.browseEditable or not hasCell)
  w.setDisabled("browseCellApply", not w.browseEditable or not hasCell or not w.cellEditable)
  w.setDisabled("browseCellCancel", not hasCell)
  w.setDisabled("browseCellSetNull", not w.browseEditable or not hasCell or not w.cellEditable)

proc setBrowseAvailability*(w: MainWindow, hasTable, editable: bool) =
  w.browseEditable = hasTable and editable
  w.setDisabled("browseRefresh", not hasTable)
  w.setDisabled("browseSearch", not hasTable)
  w.setDisabled("browseClear", not hasTable)
  w.setDisabled("browseFilter", not hasTable)
  w.setDisabled("browseFilterColumn", not hasTable)
  w.setDisabled("browseSort", not hasTable)
  w.updateBrowseButtons()

proc setBrowseQueryControls*(w: MainWindow, columns: seq[string],
                             filterColumn, sortColumn: string, sortDesc: bool) =
  let previous = w.updatingUi
  w.updatingUi = true
  try:
    w.browseFilterColumns = @[""]
    w.browseFilterColumn.dataSource.clear()
    discard w.browseFilterColumn.dataSource.add(obj({"text": v("All columns"), "value": v("")}))
    for col in columns:
      w.browseFilterColumns.add col
      discard w.browseFilterColumn.dataSource.add(obj({"text": v(col), "value": v(col)}))
    var filterIndex = 0
    for i in 1 ..< w.browseFilterColumns.len:
      if w.browseFilterColumns[i] == filterColumn: filterIndex = i
    w.browseFilterColumn.selectedIndex = filterIndex
    w.browseFilterColumn.text = if filterIndex == 0: "All columns" else: w.browseFilterColumns[filterIndex]

    w.browseSortSpecs = @[("", false)]
    w.browseSort.dataSource.clear()
    discard w.browseSort.dataSource.add(obj({"text": v("Default order"), "value": v("")}))
    for col in columns:
      w.browseSortSpecs.add (col, false)
      discard w.browseSort.dataSource.add(obj({"text": v(col & " ASC"), "value": v(col & "|ASC")}))
      w.browseSortSpecs.add (col, true)
      discard w.browseSort.dataSource.add(obj({"text": v(col & " DESC"), "value": v(col & "|DESC")}))
    var sortIndex = 0
    for i in 1 ..< w.browseSortSpecs.len:
      if w.browseSortSpecs[i][0] == sortColumn and w.browseSortSpecs[i][1] == sortDesc:
        sortIndex = i
        break
    w.browseSort.selectedIndex = sortIndex
    w.browseSort.text = if sortIndex == 0: "Default order" else: w.browseSortSpecs[sortIndex][0] &
      (if sortDesc: " DESC" else: " ASC")
  finally:
    w.updatingUi = previous

proc browseFilterColumn*(w: MainWindow): string =
  if w.browseFilterColumn.isNil: return ""
  let idx = w.browseFilterColumn.selectedIndex
  if idx > 0 and idx < w.browseFilterColumns.len:
    return w.browseFilterColumns[idx]
  ""

proc browseSortSelection*(w: MainWindow): (string, bool) =
  if w.browseSort.isNil: return ("", false)
  let idx = w.browseSort.selectedIndex
  if idx >= 0 and idx < w.browseSortSpecs.len:
    return w.browseSortSpecs[idx]
  ("", false)

proc setStructureGrid*(w: MainWindow, model: GridModel, summary: string) =
  w.structureSummary.text = summary
  discard w.structureHost.replaceGrid(model, "structureGrid", "structure-grid")

proc columnAt*(w: MainWindow, screenX, screenY: float): int =
  ## Map a screen point inside the data grid to a column index, or -1.
  if w.browseGrid.isNil: return -1
  for c in w.browseGrid.findComponentsUnderPoint(screenX, screenY):
    var id = c.id
    if id.endsWith("Renderer"):
      id = id[0 ..< id.len - "Renderer".len]
    for i, spec in w.browseGridModel.columns:
      # Column 0 is the synthetic row-number column; app-level cell indices
      # address the real table columns (id, kind, payload, ...).
      if spec.key == id: return (if i > 0: i - 1 else: -1)
  -1

proc setBrowseGrid*(w: MainWindow, model: GridModel) =
  w.setSelectedCell(-1, -1, "", false, false)
  w.browseGridModel = model
  w.browseGrid = w.browseHost.replaceGrid(model, "browseGrid", "browse-grid")
  w.browseGrid.registerEvent(EventChange, proc(e: UIEvent) =
    let row = w.browseGrid.selectedIndex
    if row >= 0 and w.selectedCellCol >= 0 and not w.actions.onCellSelected.isNil:
      w.actions.onCellSelected(row, w.selectedCellCol)
    else:
      w.updateBrowseButtons()
      w.highlightSelectedCell())
  w.browseGrid.registerEvent(EventClick, proc(e: MouseEvent) =
    let row = w.browseGrid.selectedIndex
    let col = w.columnAt(e.screenX, e.screenY)
    if row >= 0 and col >= 0 and not w.actions.onCellSelected.isNil:
      w.actions.onCellSelected(row, col))
  w.browseGrid.registerEvent(EventDblClick, proc(e: MouseEvent) =
    let row = w.browseGrid.selectedIndex
    let col = w.columnAt(e.screenX, e.screenY)
    if row >= 0 and col >= 0 and not w.actions.onCellDoubleClicked.isNil:
      w.actions.onCellDoubleClicked(row, col))
  w.browseGrid.registerEvent(EventScrollChange, proc(e: ScrollEvent) =
    if not w.updatingUi and not w.actions.onBrowseScroll.isNil:
      w.actions.onBrowseScroll()
    w.highlightSelectedCell())
  w.browseGrid.registerEvent(EventResize, proc(e: UIEvent) =
    w.highlightSelectedCell())
  w.updateBrowseButtons()

proc highlightSelectedCell(w: MainWindow) =
  if w.browseGrid.isNil or w.selectedCellRow < 0 or w.selectedCellCol < 0: return
  let colIdx = w.selectedCellCol + 1
  if colIdx >= w.browseGridModel.columns.len: return
  let key = w.browseGridModel.columns[colIdx].key
  let contents = findComponent[Component](w.browseGrid, "scrollview-contents", recursive = false)
  if contents.isNil: return
  for rowComp in contents.childComponents:
    if rowComp of ItemRenderer:
      let row = ItemRenderer(rowComp)
      for cellComp in row.childComponents:
        if cellComp of ItemRenderer:
          cellComp.removeClass("cell-selected")
      if row.itemIndex == w.selectedCellRow:
        let cell = findComponent[Component](row, key & "Renderer", recursive = true)
        if not cell.isNil:
          cell.addClass("cell-selected")

proc setSelectedCell*(w: MainWindow, row, col: int, value: string, isNull, editable: bool) =
  w.selectedCellRow = row
  w.selectedCellCol = col
  w.cellOriginalValue = value
  w.cellOriginalIsNull = isNull
  w.cellPendingNull = isNull
  w.browseCellValue.text = value
  w.browseCellStatus.text = if isNull: "NULL" else: ""
  w.cellEditable = editable
  w.browseCellValue.disabled = not editable
  w.updateBrowseButtons()
  w.highlightSelectedCell()

proc cellValueText*(w: MainWindow): string = w.browseCellValue.text
proc cellPendingNull*(w: MainWindow): bool = w.cellPendingNull

proc setCellPendingNull*(w: MainWindow, pending: bool) =
  w.cellPendingNull = pending
  if pending:
    w.browseCellValue.text = ""
  w.browseCellStatus.text = if pending or w.cellOriginalIsNull: "NULL" else: ""

proc resetCellEditor*(w: MainWindow) =
  w.browseCellValue.text = w.cellOriginalValue
  w.cellPendingNull = w.cellOriginalIsNull
  w.browseCellStatus.text = if w.cellOriginalIsNull: "NULL" else: ""

proc totalPages(total: int64, pageSize: int): int =
  if total <= 0 or pageSize <= 0: 0
  else: int((total + int64(pageSize) - 1) div int64(pageSize))

proc setPagerWindow*(w: MainWindow, basePage, loadedThrough, currentPage,
                     pageSize: int, total: int64, loadedRows: int) =
  ## Hybrid browse pager: current visible page plus the loaded window
  ## [basePage .. loadedThrough]. Next/Prev stay enabled while more pages exist
  ## even if the target page has not been loaded yet.
  let pages = totalPages(total, pageSize)
  let current = if pages == 0: 0 else: clamp(currentPage, 0, pages - 1)
  w.browseBasePage = basePage
  w.browseLoadedThrough = loadedThrough
  w.browseCurrentPage = current
  w.browsePageSize = pageSize
  w.browseLoadedRows = loadedRows
  w.browseTotal = total
  if pages == 0:
    w.browsePageLabel.text = "Page 0 of 0"
  else:
    w.browsePageLabel.text = "Page " & $(current + 1) & " of " & $pages
  w.browseCountLabel.text = $total & (if total == 1: " row" else: " rows")
  w.setDisabled("browsePrev", pages == 0 or current <= 0)
  w.setDisabled("browseNext", pages == 0 or current + 1 >= pages)

proc appendBrowseRows*(w: MainWindow, rows: seq[seq[string]]) =
  if not w.browseGrid.isNil and rows.len > 0:
    appendGridRows(w.browseGrid, rows)
    for row in rows: w.browseGridModel.rows.add row

proc browseItemHeight(w: MainWindow): float =
  if w.browseGrid.isNil or w.browseGrid.layout.isNil: return 0.0
  if w.browseGrid.layout of VerticalVirtualLayout:
    VerticalVirtualLayout(w.browseGrid.layout).itemHeight()
  else: 0.0

proc browseFirstVisibleRow*(w: MainWindow): int =
  if w.browseGrid.isNil: return 0
  let itemH = w.browseItemHeight()
  if itemH <= 0: return 0
  max(0, int(w.browseGrid.vscrollPos() / itemH))

proc scrollBrowseToRow*(w: MainWindow, row: int) =
  if w.browseGrid.isNil: return
  w.browseGrid.syncComponentValidation()
  let itemH = w.browseItemHeight()
  if itemH > 0:
    w.browseGrid.vscrollPos = float(max(0, row)) * itemH

proc browseAtBottom*(w: MainWindow): bool =
  if w.browseGrid.isNil: return false
  let maxPos = w.browseGrid.vscrollMax()
  if maxPos <= 0: return true
  (maxPos - w.browseGrid.vscrollPos()) <= 2.0

proc browseNearBottom*(w: MainWindow): bool =
  ## Trigger incremental loading when the vertical scrollbar is within a
  ## quarter viewport of the end of the loaded rows. A smaller threshold keeps
  ## programmatic page jumps from prefetching an extra page by accident.
  if w.browseGrid.isNil: return false
  let maxPos = w.browseGrid.vscrollMax()
  if maxPos <= 0: return true
  let threshold = max(24.0, w.browseGrid.vscrollPageSize() * 0.25)
  (maxPos - w.browseGrid.vscrollPos()) <= threshold

proc setBrowseFilter*(w: MainWindow, filter: string) =
  w.browseFilter.text = filter

proc browseFilterText*(w: MainWindow): string = w.browseFilter.text

proc setSqlResult*(w: MainWindow, model: GridModel) =
  if model.columns.len == 0:
    w.showSqlEmpty("Statement completed", "The statement did not return a result set.")
  else:
    discard w.sqlResultHost.replaceGrid(model, "sqlGrid", "sql-grid")

proc setSqlStatus*(w: MainWindow, text: string, error = false) =
  w.sqlStatus.text = text
  if error:
    w.sqlStatus.swapClass("error-text", "success-text")
  else:
    w.sqlStatus.swapClass("success-text", "error-text")

proc updateSqlGutter(w: MainWindow) =
  if w.sqlGutter.isNil or w.sqlEditor.isNil: return
  let vs = findComponent[VerticalScroll](w.sqlEditor, "textarea-vscroll")
  if not vs.isNil and vs != w.sqlGutterScroll:
    w.sqlGutterScroll = vs
    let self = w
    let hooked = vs
    vs.registerEvent(EventChange, proc(e: UIEvent) =
      if findComponent[VerticalScroll](self.sqlEditor, "textarea-vscroll") == hooked:
        self.updateSqlGutter())
  elif vs.isNil:
    w.sqlGutterScroll = nil
  let text = w.sqlEditor.text
  var total = 1
  for ch in text:
    if ch == '\n': inc total
  var first = 0
  var visible = total
  if not vs.isNil:
    first = clamp(int(round(vs.pos())), 0, max(0, total - 1))
    let maxVisible = max(1, total - int(round(vs.max())))
    visible = max(1, min(total - first, maxVisible))
  var lines: seq[string]
  for i in first ..< min(total, first + visible):
    lines.add $(i + 1)
  let rendered = lines.join("\n")
  if rendered != w.sqlGutterRendered:
    w.sqlGutterRendered = rendered
    w.sqlGutter.text = rendered

proc refreshSqlHighlight(w: MainWindow) =
  if w.sqlEditor.isNil: return
  let text = w.sqlEditor.text
  var spans = newSeqOfCap[TextSpan](text.len div 4)
  for token in highlightSql(text):
    spans.add newSpan(token.start, token.finish - token.start,
                      sqlHighlightRgb(token.kind))
  # Key repeat and other non-visual refreshes can leave the spans unchanged;
  # skip the Data invalidation when the result is identical.
  if spans == w.sqlEditor.styleSpans(): return
  w.sqlEditor.setStyleSpans(spans)

proc refreshSqlGutter(w: MainWindow) =
  if w.sqlEditor.isNil or w.sqlGutter.isNil: return
  w.updateSqlGutter()
  # Layout validation creates or resizes the scrollbar after this call; run a
  # deferred update so the gutter sees the fresh maximum/visible line count.
  let self = w
  callLater(proc() =
    callLater(proc() =
      if not self.sqlGutter.isNil and not self.sqlGutter.isDisposed:
        self.updateSqlGutter()))

proc scheduleSqlRefresh(w: MainWindow) =
  ## Coalesce editor change events to one gutter + highlight pass per pump.
  if w.sqlRefreshPending: return
  w.sqlRefreshPending = true
  let self = w
  callLater(proc() =
    if not self.sqlRefreshPending: return
    self.sqlRefreshPending = false
    if self.root.isNil or self.root.isDisposed: return
    self.refreshSqlGutter()
    self.refreshSqlHighlight())

proc sqlText*(w: MainWindow): string = w.sqlEditor.text
proc setSqlText*(w: MainWindow, text: string) =
  w.setSqlEditorText(text)
  w.sqlRefreshPending = false
  w.refreshSqlGutter()
  w.refreshSqlHighlight()
  w.updateEditActions()

proc sqlCaretIndex*(w: MainWindow): int =
  if w.sqlEditor.hasTextInput(): w.sqlEditor.getTextInput().caretIndex else: 0

proc sqlSelectedText*(w: MainWindow): string =
  if not w.sqlEditor.hasTextInput(): return ""
  let ti = w.sqlEditor.getTextInput()
  let a = min(ti.selectionStartIndex, ti.selectionEndIndex)
  let b = max(ti.selectionStartIndex, ti.selectionEndIndex)
  if a == b: return ""
  let runes = w.sqlEditor.text.toRunes
  let fromIdx = clamp(a, 0, runes.len)
  let toIdx = clamp(b, 0, runes.len)
  for i in fromIdx ..< toIdx: result.add runes[i].toUTF8

proc setSqlHistory*(w: MainWindow, items: seq[string]) =
  w.sqlHistory = items

proc setStatus*(w: MainWindow, dbName, fullPath, connection, tableName,
                records, modified: string) =
  w.statusDb.text = dbName
  w.statusDb.behaviours.set("tooltip", v(fullPath))
  w.statusConnection.text = connection
  w.statusTable.text = "Table: " & tableName
  w.statusRecords.text = records
  w.statusModified.text = modified

proc setDatabaseActions*(w: MainWindow, open, modified, editable: bool,
                         hasTable = true, canCompact = true,
                         canIntegrityCheck = true, canAlterColumns = true,
                         canCreateTrigger = true, canCreateIndex = true,
                         canImportSql = true) =
  w.setDisabled("miCloseDb", not open)
  w.setDisabled("miRefresh", not open)
  w.setDisabled("miCompact", not open or not canCompact)
  w.setDisabled("miIntegrity", not open or not canIntegrityCheck)
  w.setDisabled("miCreateTrigger", not open or not editable or not canCreateTrigger)
  w.setDisabled("miAddColumn", not open or not editable or not canAlterColumns)
  w.setDisabled("miRenameColumn", not open or not editable or not canAlterColumns)
  w.setDisabled("miDropColumn", not open or not editable or not canAlterColumns)
  w.setDisabled("miImportCsv", not open or not editable)
  w.setDisabled("miImportSql", not open or not editable or not canImportSql)
  w.setDisabled("miExportCsv", not open or not hasTable)
  w.setDisabled("miExportSql", not open)
  w.setDisabled("tbSave", not modified)
  w.setDisabled("tbRevert", not modified)
  w.setDisabled("miSave", not modified)
  w.setDisabled("miRevert", not modified)
  w.setDisabled("tbRefresh", not open)
  w.setDisabled("tbCreateTable", not open or not editable)
  w.setDisabled("tbCreateIndex", not open or not editable or not canCreateIndex)
  w.setDisabled("structureRefresh", not open)
  w.setDisabled("sqlExecute", not open)
  w.setDisabled("sqlExecuteAll", not open)

proc toggleSidebar*(w: MainWindow) =
  w.sidebarVisible = not w.sidebarVisible
  if w.sidebarVisible:
    w.sidebarPane.show()
  else:
    w.sidebarPane.hide()

proc sidebarIsVisible*(w: MainWindow): bool = w.sidebarVisible

proc showError*(w: MainWindow, message: string; title = "Tabora — Error") =
  discard messageBox(message, title, MessageBoxType.Error)

proc showInfo*(w: MainWindow, message: string; title = "Tabora") =
  discard messageBox(message, title, MessageBoxType.Info)

proc askSaveChanges*(w: MainWindow, message, title: string,
                     onSave, onDiscard, onCancel: proc()) =
  discard messageBox(message, title, MessageBoxType.Question, true, proc(btn: DialogButton) =
    if btn == DialogButtonYes:
      if not onSave.isNil: onSave()
    elif btn == DialogButtonNo:
      if not onDiscard.isNil: onDiscard()
    else:
      if not onCancel.isNil: onCancel())

proc confirm*(w: MainWindow, message, title: string, onYes: proc()) =
  discard messageBox(message, title, MessageBoxType.YesNo, true, proc(btn: DialogButton) =
    if btn == DialogButtonYes and not onYes.isNil: onYes())

proc showSqlMessage*(w: MainWindow, title, body: string, isError = false) =
  w.sqlResultHost.removeAllComponents()
  let box = newVBox()
  box.addClass("panel-empty")
  box.percentWidth = some(100.0)
  box.percentHeight = some(100.0)
  let titleLabel = newLabel(title)
  if isError: titleLabel.addClass("error-text")
  else: titleLabel.addClass("empty-title")
  let wrapped = wrapWords(body, 110)
  let bodyLabel = newLabel(wrapped)
  bodyLabel.addClass("empty-body")
  discard box.addComponent(titleLabel)
  discard box.addComponent(bodyLabel)
  discard w.sqlResultHost.addComponent(box)

proc selectBrowseRow*(w: MainWindow, index: int) =
  if not w.browseGrid.isNil and index >= 0:
    w.browseGrid.selectedIndex = index
    w.updateBrowseButtons()

proc focusBrowseFilter*(w: MainWindow) =
  w.browseFilter.focus = true
