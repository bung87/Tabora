## Main window shell. This module builds and updates NimUI components only;
## it never talks to SQLite and never constructs SQL.

import std/[options, wordwrap, os, strutils]
import ui/core/component
import ui/core/screen
import ui/runtime_component_builder
import ui/containers/[tab_view, tree_view, tree_view_node, table_view, vbox, hbox, box, splitter, scroll_view]
import ui/layouts/vertical_virtual_layout
import ui/components/[button, label, image, text_field, text_area, drop_down]
import ui/components/column
import ui/data/data_source
import ui/containers/menus/[menu_bar, menu, menu_item, menu_separator]
import ui/containers/dialogs/dialogs
import ui/containers/dialogs/dialog_button
import ui/backend/message_box_base
import ui/events/mouse_event
import ui/events/ui_event
import ui/events/keyboard_event
import ui/events/scroll_event
import ui/util/variant
import ./variant_helpers
import ./grid
import ./scale

type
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
    onNewDatabase*: proc()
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

const MainLayout = """
<vbox width="100%" height="100%" style="spacing:0;padding:0;" styleName="app-shell">
  <menubar id="menuBar" width="100%" styleName="app-menubar">
    <menu id="fileMenu" text="File">
      <menuitem id="miOpen" text="Open Database..." icon="icons/16/document-open.png" shortcutText="Ctrl+O"/>
      <menuitem id="miNew" text="New Database..." icon="icons/16/document-new.png" shortcutText="Ctrl+N"/>
      <menu id="recentMenu" text="Recent Databases" icon="icons/16/document-open-recent.png"/>
      <menuseparator/>
      <menuitem id="miSave" text="Save Changes" icon="icons/16/document-save.png" shortcutText="Ctrl+S"/>
      <menuitem id="miRevert" text="Revert Changes" icon="icons/16/document-revert.png"/>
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
      <menuitem id="miViewStructure" text="Database Structure" icon="icons/16/view-list-details.png"/>
      <menuitem id="miViewBrowse" text="Browse Data" icon="icons/16/view-form-table.png"/>
      <menuitem id="miViewSql" text="Execute SQL" icon="icons/16/utilities-terminal.png"/>
      <menuseparator/>
      <menuitem id="miRefresh" text="Refresh" icon="icons/16/view-refresh.png" shortcutText="F5"/>
      <menuitem id="miToggleSidebar" text="Toggle Sidebar" icon="icons/16/view-list-tree.png"/>
    </menu>
    <menu id="toolsMenu" text="Tools">
      <menuitem id="miCompact" text="Compact Database" icon="icons/16/run-build-clean.png"/>
      <menuitem id="miIntegrity" text="Integrity Check" icon="icons/16/dialog-ok-apply.png"/>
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
    <button id="tbRevert" icon="icons/22/document-revert.png" styleName="toolbutton" tooltip="Revert Changes"/>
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
      <tabview id="workspaceTabs" width="100%" height="100%">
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
            <dropdown id="browseTable" width="150" tooltip="Choose a table or view" verticalAlign="center"/>
            <button id="browseRefresh" icon="icons/16/view-refresh.png" styleName="iconbutton" tooltip="Reload this table" verticalAlign="center"/>
            <verticalrule styleName="status-separator" verticalAlign="center"/>
            <label text="Filter:" styleName="form-label" verticalAlign="center"/>
            <textfield id="browseFilter" width="150" placeholder="Search all columns" verticalAlign="center"/>
            <button id="browseSearch" icon="icons/16/filter.png" styleName="iconbutton" tooltip="Apply filter" verticalAlign="center"/>
            <button id="browseClear" icon="icons/16/clear_filter.png" styleName="iconbutton" tooltip="Clear filter" verticalAlign="center"/>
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
            <button id="sqlClear" text="Clear" icon="icons/16/edit-clear.png" styleName="smallbutton" tooltip="Clear editor" verticalAlign="center"/>
            <spacer width="100%"/>
            <label id="sqlStatus" text="Ready" styleName="small-label" verticalAlign="center"/>
          </hbox>
          <splitter direction="vertical" width="100%" height="100%">
            <vbox width="100%" height="220" style="spacing:0;padding:0;">
              <textarea id="sqlEditor" width="100%" height="100%" wrap="false" styleName="sql-editor"/>
            </vbox>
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

proc buildRecentMenu(w: MainWindow) =
  w.recentMenu.removeAllComponents()
  if w.recentPaths.len == 0:
    let empty = newMenuItem("No recent databases", v(scaledIcon("icons/16/document-open-recent.png")))
    empty.id = "recentEmpty"
    empty.disabled = true
    discard w.recentMenu.addComponent(empty)
    return
  for i, path in w.recentPaths:
    let item = newMenuItem(extractFilename(path), v(scaledIcon("icons/16/sqlite.png")))
    item.id = "recent" & $i
    item.behaviours.set("tooltip", v(path))
    let captured = path
    item.registerEvent(EventClick, proc(e: MouseEvent) =
      if not w.actions.onOpenRecent.isNil: w.actions.onOpenRecent(captured))
    discard w.recentMenu.addComponent(item)
  discard w.recentMenu.addComponent(newMenuSeparator())
  let clearItem = newMenuItem("Clear Recent Databases", v(scaledIcon("icons/16/edit-clear.png")))
  clearItem.id = "recentClear"
  clearItem.registerEvent(EventClick, proc(e: MouseEvent) =
    if not w.actions.onClearRecent.isNil: w.actions.onClearRecent())
  discard w.recentMenu.addComponent(clearItem)

proc setSidebar*(w: MainWindow, model: SidebarModel)
proc highlightSelectedCell*(w: MainWindow)
proc setSelectedCell*(w: MainWindow, row, col: int, value: string, isNull, editable: bool)
proc showStructureEmpty*(w: MainWindow, title = "No database open",
                         body = "Use File > Open Database or the toolbar to open a SQLite file.")
proc showBrowseEmpty*(w: MainWindow, title, body: string)
proc showSqlEmpty*(w: MainWindow, title = "No results yet",
                   body = "Run a statement with Ctrl+Enter. SELECT results appear here.")
proc showEmpty*(w: MainWindow, host: Component, title, body: string)
proc clearDropDown*(w: MainWindow, dd: DropDown)

proc newMainWindow*(actions: WindowActions): MainWindow =
  result = MainWindow(actions: actions, sidebarVisible: true)
  result.root = fromString(scaleUiXml(MainLayout))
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
  w.browsePageLabel = require[Label](w.root, "browsePageLabel")
  w.browseCountLabel = require[Label](w.root, "browseCountLabel")
  w.browseCellValue = require[TextField](w.root, "browseCellValue")
  w.browseCellStatus = require[Label](w.root, "browseCellStatus")
  w.browseCellApply = require[Button](w.root, "browseCellApply")
  w.browseCellCancel = require[Button](w.root, "browseCellCancel")
  w.browseCellEdit = require[Button](w.root, "browseCellEdit")
  w.browseCellSetNull = require[Button](w.root, "browseCellSetNull")
  w.sqlEditor = require[TextArea](w.root, "sqlEditor")
  w.sqlResultHost = require[VBox](w.root, "sqlResultHost")
  w.sqlStatus = require[Label](w.root, "sqlStatus")
  w.statusDb = require[Label](w.root, "statusDb")
  w.statusConnection = require[Label](w.root, "statusConnection")
  w.statusTable = require[Label](w.root, "statusTable")
  w.statusRecords = require[Label](w.root, "statusRecords")
  w.statusModified = require[Label](w.root, "statusModified")

  w.sqlEditor.text = "-- Open a database, then write SQL here.\n" &
                     "-- Ctrl+Enter executes one statement at a time.\n"

  w.setDisabled("tbSave", true)
  w.setDisabled("tbRevert", true)
  w.setDisabled("tbRefresh", true)
  w.setDisabled("tbCreateTable", true)
  w.setDisabled("tbCreateIndex", true)
  w.setDisabled("miCloseDb", true)
  w.setDisabled("miRefresh", true)
  w.setDisabled("miCompact", true)
  w.setDisabled("miIntegrity", true)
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
  w.setDisabled("sqlExecute", true)
  w.setDisabled("browseTable", true)

  # Menu actions
  w.onClick("miOpen", proc() = actions.onOpenDatabase())
  w.onClick("miNew", proc() = actions.onNewDatabase())
  w.onClick("miCloseDb", proc() = actions.onCloseDatabase())
  w.onClick("miSave", proc() = actions.onSaveChanges())
  w.onClick("miRevert", proc() = actions.onRevertChanges())
  w.onClick("miExit", proc() = actions.onExit())
  w.onClick("miViewStructure", proc() = actions.onViewStructure())
  w.onClick("miViewBrowse", proc() = actions.onViewBrowse())
  w.onClick("miViewSql", proc() = actions.onViewSql())
  w.onClick("miRefresh", proc() = actions.onRefresh())
  w.onClick("miToggleSidebar", proc() = actions.onToggleSidebar())
  w.onClick("miCompact", proc() = actions.onCompact())
  w.onClick("miIntegrity", proc() = actions.onIntegrityCheck())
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
  w.onClick("sqlClear", proc() = w.sqlEditor.text = "")

  w.browseTable.registerEvent(EventChange, proc(e: UIEvent) =
    if not w.updatingUi and not w.actions.onBrowseTableChanged.isNil:
      w.actions.onBrowseTableChanged())

  w.browseFilter.registerEvent(EventKeyDown, proc(e: KeyboardEvent) =
    if e.keyCode == 13 and not w.actions.onBrowseSearch.isNil:
      w.actions.onBrowseSearch())

  w.browseCellValue.registerEvent(EventKeyDown, proc(e: KeyboardEvent) =
    if e.keyCode == 13 and not w.actions.onBrowseCellApply.isNil:
      w.actions.onBrowseCellApply()
    elif e.keyCode == 27 and not w.actions.onBrowseCellCancel.isNil:
      w.actions.onBrowseCellCancel())

  w.dbTree.registerEvent(EventChange, proc(e: UIEvent) =
    if w.updatingUi: return
    let node = w.dbTree.selectedNode
    if node.isNil: return
    let kind = node.data.getField("kind").toString()
    if kind in ["table", "view"]:
      let name = node.data.getField("name").toString()
      if not w.actions.onTableSelected.isNil: w.actions.onTableSelected(name))

  # Global keyboard shortcuts. These mirror the shortcut labels in the menus.
  screen.instance().registerEvent(EventKeyDown, proc(e: KeyboardEvent) =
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
    of 87: # W
      if not actions.onCloseDatabase.isNil: actions.onCloseDatabase()
    of 81: # Q
      if not actions.onExit.isNil: actions.onExit()
    of 13: # Enter
      if w.tabs.pageIndex == 2 and not actions.onRunSql.isNil:
        actions.onRunSql()
    else: discard)

  w.setSidebar(SidebarModel(databaseLabel: "Database"))
  w.showStructureEmpty()
  w.showBrowseEmpty("No table selected",
                    "Choose a table in the sidebar or in the table selector above.")
  w.showSqlEmpty()
  w.buildRecentMenu()

proc rootComponent*(w: MainWindow): Component = w.root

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
      "icon": v(scaledIcon("icons/16/sqlite.png"))
    }))
    w.dbRootNode.expanded = true

    w.tablesNode = w.dbRootNode.addNode(obj({
      "text": v("Tables"), "name": v("Tables"), "kind": v("group"),
      "tableName": v(""), "icon": v(scaledIcon("icons/16/view-form-table.png"))
    }))
    w.viewsNode = w.dbRootNode.addNode(obj({
      "text": v("Views"), "name": v("Views"), "kind": v("group"),
      "tableName": v(""), "icon": v(scaledIcon("icons/16/view-list-text.png"))
    }))
    w.indexesNode = w.dbRootNode.addNode(obj({
      "text": v("Indexes"), "name": v("Indexes"), "kind": v("group"),
      "tableName": v(""), "icon": v(scaledIcon("icons/16/index.png"))
    }))
    w.triggersNode = w.dbRootNode.addNode(obj({
      "text": v("Triggers"), "name": v("Triggers"), "kind": v("group"),
      "tableName": v(""), "icon": v(scaledIcon("icons/16/trigger.png"))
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
  w.updateBrowseButtons()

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

proc sqlText*(w: MainWindow): string = w.sqlEditor.text
proc setSqlText*(w: MainWindow, text: string) = w.sqlEditor.text = text

proc setStatus*(w: MainWindow, dbName, fullPath, connection, tableName,
                records, modified: string) =
  w.statusDb.text = dbName
  w.statusDb.behaviours.set("tooltip", v(fullPath))
  w.statusConnection.text = connection
  w.statusTable.text = "Table: " & tableName
  w.statusRecords.text = records
  w.statusModified.text = modified

proc setDatabaseActions*(w: MainWindow, open, modified, editable: bool) =
  w.setDisabled("miCloseDb", not open)
  w.setDisabled("miRefresh", not open)
  w.setDisabled("miCompact", not open)
  w.setDisabled("miIntegrity", not open)
  w.setDisabled("tbSave", not modified)
  w.setDisabled("tbRevert", not modified)
  w.setDisabled("miSave", not modified)
  w.setDisabled("miRevert", not modified)
  w.setDisabled("tbRefresh", not open)
  w.setDisabled("tbCreateTable", not open or not editable)
  w.setDisabled("tbCreateIndex", not open or not editable)
  w.setDisabled("structureRefresh", not open)
  w.setDisabled("sqlExecute", not open)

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
