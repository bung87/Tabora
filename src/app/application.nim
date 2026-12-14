## Application controller: owns the SQLite driver, performs actions requested
## by the presentation layer, and updates the MainWindow through its public
## view API. SQLite details stay below this module; widgets never see them.

import std/[os, strutils, unicode]
import ui/core/screen
import ui/backend/file_dialog_hooks
import ../ui/main_window
import ../ui/grid
import ../ui/dialogs
import ../ui/scale
import ../database/[driver, types, records, identifiers]
import ../database/sqlite/driver
import ./state
import ./recent

const
  AppVersion = "0.1.0"
  SqlRowLimit = 2000

type
  TaboraApp* = ref object
    state*: AppState
    window*: MainWindow
    quitHook*: proc()
    loadingMore: bool
    navigatingPage: bool

proc updateStatus(app: TaboraApp)
proc loadBrowse*(app: TaboraApp, page: int, selectRow = -1)
proc refreshSchema*(app: TaboraApp)
proc selectTable*(app: TaboraApp, name: string, switchTab: bool)
proc performWrite(app: TaboraApp, action: proc(), onSuccess: proc())
proc applySchemaUi(app: TaboraApp)
proc showNoTable(app: TaboraApp)
proc resetUi(app: TaboraApp)
proc reloadBrowseWindow*(app: TaboraApp, selectRow = -1)

proc formatMs(ms: float): string =
  let rounded = float(int(ms * 10.0 + 0.5)) / 10.0
  $rounded & " ms"

proc columnWidth(col: ColumnInfo): float =
  let t = col.declaredType.toUpperAscii()
  if col.primaryKeyOrder > 0 and "INT" in t: return 64.0
  if "INT" in t: return 72.0
  if "REAL" in t or "FLOA" in t or "DOUB" in t or "NUMERIC" in t or "DECIMAL" in t: return 92.0
  if "BLOB" in t: return 110.0
  if "DATE" in t or "TIME" in t: return 150.0
  let based = float(col.name.len) * 8.0 + 46.0
  min(260.0, max(100.0, based))

proc browseGridRowsFrom(app: TaboraApp, table: TableInfo, startIndex: int): seq[seq[string]] =
  let offset = app.state.browseBasePage * app.state.settings.pageSize
  for r in startIndex ..< app.state.browse.rows.len:
    var values: seq[string]
    values.add $(offset + r + 1)
    for value in app.state.browse.rows[r]: values.add value.display()
    result.add values

proc browseGridModel(app: TaboraApp, table: TableInfo): GridModel =
  result.columns.add GridColumn(key: "rownum", title: "#", width: 52.0)
  for i, col in table.columns:
    result.columns.add GridColumn(key: "c" & $i, title: col.name, width: columnWidth(col))
  result.rows = app.browseGridRowsFrom(table, 0)

proc structureGridModel(schema: Schema): GridModel =
  result.columns = @[
    GridColumn(key: "table", title: "Table", width: 130.0),
    GridColumn(key: "column", title: "Column", width: 160.0),
    GridColumn(key: "type", title: "Data Type", width: 120.0),
    GridColumn(key: "pk", title: "PK", width: 50.0),
    GridColumn(key: "notnull", title: "Not Null", width: 70.0),
    GridColumn(key: "default", title: "Default", width: 160.0),
    GridColumn(key: "fk", title: "Foreign Key", width: 150.0)
  ]
  var rows: seq[seq[string]]
  proc addTable(table: TableInfo) =
    for col in table.columns:
      rows.add @[
        table.name,
        col.name,
        (if col.declaredType.len > 0: col.declaredType else: "(none)"),
        (if col.primaryKeyOrder > 0: $col.primaryKeyOrder else: ""),
        (if col.notNull: "No" else: "Yes"),
        col.defaultValue,
        col.foreignKey
      ]
  for t in schema.tables: addTable(t)
  for v in schema.views: addTable(v)
  result.rows = rows

proc buildSidebarModel(app: TaboraApp): SidebarModel =
  result.databaseLabel = extractFilename(app.state.dbPath)
  for t in app.state.schema.tables:
    result.tables.add SidebarNode(kind: "table", name: t.name, tableName: t.name,
                                  icon: scaledIcon("icons/16/view-form-table.png"))
  for v in app.state.schema.views:
    result.views.add SidebarNode(kind: "view", name: v.name, tableName: v.name,
                                 icon: scaledIcon("icons/16/view-list-text.png"))
  for idx in app.state.schema.indexes:
    result.indexes.add SidebarNode(kind: "index", name: idx.name, tableName: idx.tableName,
                                   icon: scaledIcon("icons/16/index.png"))
  for trg in app.state.schema.triggers:
    result.triggers.add SidebarNode(kind: "trigger", name: trg.name, tableName: trg.tableName,
                                    icon: scaledIcon("icons/16/trigger.png"))

proc showNoTable(app: TaboraApp) =
  app.window.showBrowseEmpty("No table selected",
    "Choose a table in the sidebar or in the table selector above.")
  app.window.setBrowseAvailability(false, false)
  app.window.setPagerWindow(0, 0, 0, app.state.settings.pageSize, 0, 0)
  app.window.setBrowseFilter(app.state.browseFilter)

proc updateStatus(app: TaboraApp) =
  let open = app.state.isOpen()
  var dbName = "No database"
  var fullPath = ""
  var connection = "Disconnected"
  var tableName = "—"
  var records = "0 rows"
  var modified = "No pending changes"

  if open:
    dbName = extractFilename(app.state.dbPath)
    fullPath = app.state.dbPath
    connection = "Connected · " & app.state.driver.version()
    if app.state.currentTable.len > 0:
      var label = app.state.currentTable
      let info = app.state.tableInfo()
      if info.isView: label.add " (view)"
      elif not info.hasEditableKey(): label.add " (read-only)"
      tableName = label
      if app.state.browse.tableName == app.state.currentTable:
        records = $app.state.browse.total & (if app.state.browse.total == 1: " row" else: " rows")
        if app.state.browse.total > 0 and int64(app.state.browse.rows.len) < app.state.browse.total:
          records.add " · " & $app.state.browse.rows.len & " loaded"
    if app.state.driver.inTransaction(): modified = "Modified — uncommitted"
    else: modified = "Saved"

  app.window.setStatus(dbName, fullPath, connection, tableName, records, modified)
  app.window.setDatabaseActions(open, open and app.state.driver.inTransaction(), open)

proc resetUi(app: TaboraApp) =
  app.state.schema = Schema()
  app.state.currentTable = ""
  app.state.browsePageIndex = 0
  app.state.browseBasePage = 0
  app.state.browseLoadedThrough = 0
  app.state.browse = BrowsePage()
  app.state.browseFilter = ""
  app.state.sqlHasResult = false
  app.loadingMore = false
  app.window.setSidebar(SidebarModel(databaseLabel: "Database"))
  app.window.showStructureEmpty("No database open",
    "Use File > Open Database or the toolbar to open a SQLite file.")
  app.window.setBrowseTables(@[], "")
  app.showNoTable()
  app.window.showSqlEmpty()
  app.window.setSqlStatus("Ready")
  app.window.setBrowseFilter("")
  app.updateStatus()

proc applySchemaUi(app: TaboraApp) =
  if not app.state.isOpen(): return
  let names = app.state.tableNames()
  if app.state.currentTable.len > 0 and app.state.currentTable notin names:
    app.state.currentTable = ""
    app.state.browsePageIndex = 0

  app.window.setSidebar(app.buildSidebarModel())
  app.window.setBrowseTables(names, app.state.currentTable)

  let model = structureGridModel(app.state.schema)
  if model.rows.len == 0:
    app.window.showStructureEmpty("Database is empty",
      "Create a table from the toolbar or run CREATE TABLE in Execute SQL.")
  else:
    let summary = $app.state.schema.tables.len & " tables · " &
                  $app.state.schema.views.len & " views · " &
                  $app.state.schema.indexes.len & " indexes · " &
                  $app.state.schema.triggers.len & " triggers · " &
                  $model.rows.len & " columns"
    app.window.setStructureGrid(model, summary)

  if app.state.currentTable.len > 0:
    app.reloadBrowseWindow()
  else:
    app.showNoTable()
  app.updateStatus()

proc refreshSchema*(app: TaboraApp) =
  if not app.state.isOpen(): return
  try:
    app.state.schema = app.state.driver.readSchema()
  except DbError as e:
    app.window.showError(e.msg, "Refresh Schema")
    return
  app.applySchemaUi()

proc selectTable*(app: TaboraApp, name: string, switchTab: bool) =
  if not app.state.isOpen(): return
  let info = app.state.schema.schemaTable(name)
  if info.name.len == 0:
    app.window.showError("Unknown table or view: " & name)
    return
  app.state.currentTable = name
  app.state.browsePageIndex = 0
  app.state.browseFilter = ""
  app.window.setBrowseFilter("")
  app.window.setBrowseTables(app.state.tableNames(), name)
  app.loadBrowse(0)
  if switchTab: app.window.switchToBrowse()

proc totalPages(total: int64, pageSize: int): int =
  if total <= 0 or pageSize <= 0: 0
  else: int((total + int64(pageSize) - 1) div int64(pageSize))

proc updatePager(app: TaboraApp) =
  app.window.setPagerWindow(app.state.browseBasePage, app.state.browseLoadedThrough,
                            app.state.browsePageIndex, app.state.settings.pageSize,
                            app.state.browse.total, app.state.browse.rows.len)

proc scrollPageTo(app: TaboraApp, row: int) =
  ## Programmatic page navigation must not be mistaken for the user scrolling
  ## to the end (which would prefetch another page immediately).
  app.navigatingPage = true
  app.window.scrollBrowseToRow(row)
  app.navigatingPage = false

proc loadWindow(app: TaboraApp, basePage, throughPage, currentPage: int,
                selectRow = -1) =
  if not app.state.isOpen() or app.state.currentTable.len == 0:
    app.showNoTable()
    app.updateStatus()
    return
  let table = app.state.tableInfo()
  if table.name.len == 0:
    app.showNoTable()
    app.updateStatus()
    return

  let pageSize = app.state.settings.pageSize
  let filter = app.state.browseFilter
  try:
    let total = countRows(app.state.driver, table, filter)
    let pages = totalPages(total, pageSize)
    var acc = BrowsePage(tableName: table.name, pageSize: pageSize, total: total,
                         keyExpr: keyExpression(table),
                         readOnly: not hasEditableKey(table))
    if pages == 0:
      for col in table.columns: acc.columns.add col.name
      app.state.browse = acc
      app.state.browseBasePage = 0
      app.state.browseLoadedThrough = 0
      app.state.browsePageIndex = 0
    else:
      var base = clamp(basePage, 0, pages - 1)
      var through = clamp(throughPage, base, pages - 1)
      var current = clamp(currentPage, base, through)
      for p in base .. through:
        let part = fetchPage(app.state.driver, table, p, pageSize, filter, countTotal = false)
        if p == base:
          acc.columns = part.columns
          acc.keyExpr = part.keyExpr
          acc.readOnly = part.readOnly
        for row in part.rows: acc.rows.add row
        for key in part.keys: acc.keys.add key
      acc.page = base
      acc.total = total
      if selectRow >= 0 and selectRow < acc.rows.len:
        current = clamp(base + selectRow div pageSize, base, through)
      app.state.browse = acc
      app.state.browseBasePage = base
      app.state.browseLoadedThrough = through
      app.state.browsePageIndex = current
  except DbError as e:
    app.window.showError(e.msg, "Browse Data")
    return

  app.window.setBrowseGrid(app.browseGridModel(table))
  app.window.setBrowseAvailability(true, not table.isView and table.hasEditableKey())
  app.updatePager()
  app.window.setBrowseFilter(app.state.browseFilter)
  if selectRow >= 0 and selectRow < app.state.browse.rows.len:
    app.window.selectBrowseRow(selectRow)
  else:
    app.scrollPageTo((app.state.browsePageIndex - app.state.browseBasePage) * pageSize)
  app.updateStatus()

proc loadBrowse*(app: TaboraApp, page: int, selectRow = -1) =
  ## Load one page as a fresh window (table switch, filter, explicit page jump).
  app.loadWindow(page, page, page, selectRow)

proc reloadBrowseWindow*(app: TaboraApp, selectRow = -1) =
  ## Re-fetch the loaded window [base .. loadedThrough] after a write, schema
  ## refresh or manual refresh, keeping the user's place where possible.
  if not app.state.isOpen() or app.state.currentTable.len == 0:
    app.showNoTable()
    return
  app.loadWindow(app.state.browseBasePage, app.state.browseLoadedThrough,
                 app.state.browsePageIndex, selectRow)

proc appendNextPage(app: TaboraApp): bool =
  if app.loadingMore or not app.state.isOpen() or app.state.currentTable.len == 0:
    return false
  let pageSize = app.state.settings.pageSize
  let pages = totalPages(app.state.browse.total, pageSize)
  let nextPage = app.state.browseLoadedThrough + 1
  if nextPage >= pages: return false
  let table = app.state.tableInfo()
  if table.name.len == 0: return false

  let startIndex = app.state.browse.rows.len
  app.loadingMore = true
  var part: BrowsePage
  try:
    part = fetchPage(app.state.driver, table, nextPage, pageSize,
                     app.state.browseFilter, countTotal = false)
  except DbError as e:
    app.loadingMore = false
    app.window.showError(e.msg, "Browse Data")
    return false

  for row in part.rows: app.state.browse.rows.add row
  for key in part.keys: app.state.browse.keys.add key
  app.state.browseLoadedThrough = nextPage
  app.window.appendBrowseRows(app.browseGridRowsFrom(table, startIndex))
  app.updatePager()
  app.updateStatus()
  app.loadingMore = false
  true

proc browseScrolled*(app: TaboraApp) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  if app.state.browse.rows.len == 0: return
  let pageSize = app.state.settings.pageSize
  let pages = totalPages(app.state.browse.total, pageSize)
  var page = app.state.browseBasePage + app.window.browseFirstVisibleRow() div pageSize
  # A short final page may not be able to sit at the top of the viewport; when
  # everything is loaded and the viewport is at the very end, report that page.
  if pages > 0 and app.state.browseLoadedThrough == pages - 1 and
     app.window.browseAtBottom():
    page = app.state.browseLoadedThrough
  page = clamp(page, app.state.browseBasePage, app.state.browseLoadedThrough)
  if page != app.state.browsePageIndex:
    app.state.browsePageIndex = page
    app.updatePager()
    app.updateStatus()

  if not app.loadingMore and not app.navigatingPage and
     app.window.browseNearBottom() and app.state.browseLoadedThrough + 1 < pages:
    discard app.appendNextPage()

proc performWrite(app: TaboraApp, action: proc(), onSuccess: proc()) =
  let driver = app.state.driver
  let startedHere = not driver.inTransaction()
  try:
    if startedHere: driver.beginTransaction()
    action()
  except DbError as e:
    var message = e.msg
    if startedHere and driver.inTransaction():
      try:
        driver.rollbackTransaction()
      except DbError as rollbackError:
        message.add "\nRollback also failed: " & rollbackError.msg
    app.window.showError(message)
    app.updateStatus()
    return
  app.updateStatus()
  if not onSuccess.isNil: onSuccess()

proc gotoLastPage(app: TaboraApp) =
  let table = app.state.tableInfo()
  try:
    let total = countRows(app.state.driver, table, app.state.browseFilter)
    let size = app.state.settings.pageSize
    let page = if total <= 0: 0 else: int((total - 1) div int64(size))
    app.loadBrowse(page, 0)
  except DbError as e:
    app.window.showError(e.msg, "Browse Data")

proc doOpen(app: TaboraApp, path: string, createNew: bool) =
  let candidate = newSqliteDriver()
  try:
    candidate.open(path, createNew)
    let newSchema = candidate.readSchema()

    if not app.state.driver.isNil:
      try:
        app.state.driver.close()
      except DbError as e:
        var message = e.msg
        try:
          candidate.close()
        except DbError as candidateError:
          message.add "\nAdditionally, closing the new connection failed: " & candidateError.msg
        app.window.showError(message, "Open Database")
        return

    app.state.driver = candidate
    app.state.dbPath = path
    app.state.schema = newSchema
    app.state.currentTable = ""
    app.state.browsePageIndex = 0
    app.state.browseBasePage = 0
    app.state.browseLoadedThrough = 0
    app.state.browse = BrowsePage()
    app.state.browseFilter = ""
    app.state.sqlHasResult = false
    app.loadingMore = false

    app.window.setBrowseFilter("")
    app.window.showSqlEmpty()
    app.window.setSqlStatus("Ready")
    app.window.switchToStructure()

    app.state.settings.error = ""
    app.state.settings.rememberDatabase(path)
    app.window.setRecentDatabases(app.state.settings.recentPaths)

    app.applySchemaUi()

    if app.state.settings.error.len > 0:
      app.window.showInfo(app.state.settings.error, "Recent Databases")
  except DbError as e:
    var message = e.msg
    if candidate.isOpen():
      try:
        candidate.close()
      except DbError as closeError:
        message.add "\nAdditionally, closing the failed connection failed: " & closeError.msg
    app.window.showError(message, "Open Database")

proc resolvePendingChanges(app: TaboraApp, message: string, next: proc()) =
  if not app.state.isModified():
    next()
    return
  app.window.askSaveChanges(message, "Unsaved Changes",
    proc() =
      try:
        app.state.driver.commitTransaction()
      except DbError as e:
        app.window.showError(e.msg, "Save Changes")
        return
      app.updateStatus()
      next(),
    proc() =
      try:
        app.state.driver.rollbackTransaction()
      except DbError as e:
        app.window.showError(e.msg, "Revert Changes")
        return
      app.updateStatus()
      next(),
    proc() = discard)

proc openDatabase*(app: TaboraApp, path: string, createNew = false) =
  app.resolvePendingChanges(
    "The current database has uncommitted changes. Save them before opening another database?",
    proc() = app.doOpen(path, createNew))

proc closeDatabase*(app: TaboraApp): bool =
  if not app.state.isOpen(): return true
  try:
    app.state.driver.close()
  except DbError as e:
    app.window.showError(e.msg, "Close Database")
    return false
  app.state.driver = nil
  app.state.dbPath = ""
  app.resetUi()
  true

proc closeWithPrompt(app: TaboraApp, onClosed: proc()) =
  if not app.state.isOpen():
    onClosed()
    return
  app.resolvePendingChanges(
    "The current database has uncommitted changes. Save them before closing?",
    proc() =
      if app.closeDatabase(): onClosed())

proc finishQuit(app: TaboraApp) =
  if not app.quitHook.isNil: app.quitHook()

proc exitApp(app: TaboraApp) =
  app.closeWithPrompt(proc() = app.finishQuit())

proc chooseOpen(app: TaboraApp) =
  requestFileDialog(fdOpenFile, "Open SQLite Database",
    @[("SQLite databases", "db;sqlite;sqlite3"), ("All files", "*")], "", false,
    proc(paths: seq[string], cancelled: bool) =
      if not cancelled and paths.len > 0:
        app.openDatabase(paths[0], false))

proc chooseNew(app: TaboraApp) =
  requestFileDialog(fdSaveFile, "New SQLite Database",
    @[("SQLite databases", "db;sqlite;sqlite3"), ("All files", "*")], "", false,
    proc(paths: seq[string], cancelled: bool) =
      if not cancelled and paths.len > 0:
        app.openDatabase(paths[0], true))

proc browseTableChanged(app: TaboraApp) =
  let name = app.window.selectedBrowseTable()
  if name.len == 0: return
  if name != app.state.currentTable:
    app.selectTable(name, false)

proc browseSearch(app: TaboraApp) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  app.state.browseFilter = app.window.browseFilterText()
  app.state.browsePageIndex = 0
  app.loadBrowse(0)

proc browseClear(app: TaboraApp) =
  app.window.setBrowseFilter("")
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  app.state.browseFilter = ""
  app.state.browsePageIndex = 0
  app.loadBrowse(0)

proc browsePrev*(app: TaboraApp) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  let pageSize = app.state.settings.pageSize
  let target = app.state.browsePageIndex - 1
  if target < 0: return
  if target >= app.state.browseBasePage:
    app.state.browsePageIndex = target
    app.scrollPageTo((target - app.state.browseBasePage) * pageSize)
    app.updatePager()
    app.updateStatus()
  else:
    app.loadBrowse(target)

proc browseNext*(app: TaboraApp) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  let pageSize = app.state.settings.pageSize
  let pages = totalPages(app.state.browse.total, pageSize)
  let target = app.state.browsePageIndex + 1
  if target >= pages: return
  if target <= app.state.browseLoadedThrough:
    app.state.browsePageIndex = target
    app.scrollPageTo((target - app.state.browseBasePage) * pageSize)
    app.updatePager()
    app.updateStatus()
  elif app.appendNextPage():
    app.state.browsePageIndex = target
    app.scrollPageTo((target - app.state.browseBasePage) * pageSize)
    app.updatePager()
    app.updateStatus()

proc addRow(app: TaboraApp) =
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey():
    app.window.showError("This table cannot be edited through the data grid.", "Insert Row")
    return
  var fields: seq[FormField]
  var columns: seq[ColumnInfo]
  for col in editableColumns(table):
    columns.add col
    let t = col.declaredType.toUpperAscii()
    var label = col.name
    if col.declaredType.len > 0: label.add "  ·  " & col.declaredType
    if col.primaryKeyOrder > 0: label.add "  ·  PRIMARY KEY"
    if col.notNull: label.add "  ·  NOT NULL"
    if col.defaultValue.len > 0: label.add "  ·  default " & col.defaultValue
    var hint = "Leave empty to store NULL."
    if col.primaryKeyOrder > 0 and "INT" in t:
      hint = "Leave empty to let SQLite assign the key."
    elif col.defaultValue.len > 0:
      hint = "Leave empty to use the declared default."
    elif col.notNull:
      hint = "NOT NULL: a value is required."
    fields.add FormField(label: label, hint: hint)

  if columns.len == 0:
    app.window.showError("This table has no editable (non-BLOB) columns.", "Insert Row")
    return

  discard showFormDialog("Insert Row — " & table.name,
    "Values are inserted with bound parameters. Empty fields become NULL unless a default applies.",
    fields, proc(values: seq[string]) =
      var row: seq[(string, DbValue)]
      try:
        for i, col in columns:
          let text = if i < values.len: values[i] else: ""
          let t = col.declaredType.toUpperAscii()
          if text.len == 0:
            if col.primaryKeyOrder > 0 and "INT" in t: continue
            if col.defaultValue.len > 0: continue
            if col.notNull:
              raise newException(ValueError, "Column '" & col.name & "' is NOT NULL and has no default")
            row.add((col.name, dbNullValue()))
          else:
            row.add((col.name, parseDbValue(col, text, false)))
      except ValueError as e:
        app.window.showError(e.msg, "Insert Row")
        return
      app.performWrite(proc() = discard insertRow(app.state.driver, table, row),
        proc() = app.gotoLastPage()))

proc editCellAt(app: TaboraApp, rowIndex, colIndex: int) =
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey(): return
  if rowIndex < 0 or rowIndex >= app.state.browse.rows.len: return
  if colIndex < 0 or colIndex >= table.columns.len: return
  let colInfo = table.columns[colIndex]
  let current = app.state.browse.rows[rowIndex][colIndex]
  let declaredType = colInfo.declaredType.toUpperAscii()
  var initial = ""
  var multiline = "TEXT" in declaredType or "CLOB" in declaredType
  case current.kind
  of dbNull: discard
  of dbText:
    initial = current.textVal
    multiline = true
  else: initial = $current

  var label = colInfo.name
  if colInfo.declaredType.len > 0: label.add "  ·  " & colInfo.declaredType
  if colInfo.notNull: label.add "  ·  NOT NULL"
  discard showFormDialog("Edit Cell — " & table.name,
    "The update is parameterized and stays uncommitted until Save Changes.",
    @[FormField(label: label, value: initial, multiline: multiline,
                hint: "Leave empty to store NULL. NOT NULL columns need a value.")],
    proc(values: seq[string]) =
      let text = if values.len > 0: values[0] else: ""
      if text.len == 0 and colInfo.notNull:
        app.window.showError("Column '" & colInfo.name & "' does not allow NULL. Use Execute SQL to store an empty string.",
                             "Edit Cell")
        return
      let value =
        try:
          parseDbValue(colInfo, text, false)
        except ValueError as e:
          app.window.showError(e.msg, "Edit Cell")
          return
      let key = app.state.browse.keys[rowIndex]
      app.performWrite(proc() = discard updateRow(app.state.driver, table, key, colInfo.name, value),
        proc() = app.reloadBrowseWindow(rowIndex)))

proc browseCellSelected(app: TaboraApp, rowIndex, colIndex: int) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  let table = app.state.tableInfo()
  if rowIndex < 0 or rowIndex >= app.state.browse.rows.len: return
  if colIndex < 0 or colIndex >= table.columns.len: return
  let current = app.state.browse.rows[rowIndex][colIndex]
  let editable = not table.isView and hasEditableKey(table) and
                 current.kind != dbBlob and current.display().runeLen <= 80
  let value = if current.kind == dbNull: "" else: current.display()
  app.window.setSelectedCell(rowIndex, colIndex, value, current.kind == dbNull, editable)

proc browseCellApply(app: TaboraApp) =
  let (row, col) = app.window.selectedBrowseCell()
  if row < 0 or col < 0: return
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey(): return
  let colInfo = table.columns[col]
  let text = app.window.cellValueText()
  let pendingNull = app.window.cellPendingNull()
  if (pendingNull or text.len == 0) and colInfo.notNull:
    app.window.showError("Column '" & colInfo.name & "' does not allow NULL. Use Execute SQL to store an empty string.", "Edit Cell")
    return
  let value =
    if pendingNull or text.len == 0:
      dbNullValue()
    else:
      try:
        parseDbValue(colInfo, text, false)
      except ValueError as e:
        app.window.showError(e.msg, "Edit Cell")
        return
  let key = app.state.browse.keys[row]
  app.performWrite(proc() = discard updateRow(app.state.driver, table, key, colInfo.name, value),
    proc() = app.reloadBrowseWindow(row))

proc browseCellCancel(app: TaboraApp) =
  app.window.resetCellEditor()

proc browseCellEdit(app: TaboraApp) =
  let (row, col) = app.window.selectedBrowseCell()
  if row < 0 or col < 0: return
  app.editCellAt(row, col)

proc browseCellSetNull(app: TaboraApp) =
  let (row, col) = app.window.selectedBrowseCell()
  if row < 0 or col < 0: return
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey(): return
  let colInfo = table.columns[col]
  if colInfo.notNull:
    app.window.showError("Column '" & colInfo.name & "' does not allow NULL.", "Edit Cell")
    return
  app.window.setCellPendingNull(true)

proc deleteSelectedRow(app: TaboraApp) =
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey(): return
  let rowIndex = app.window.selectedBrowseRow()
  if rowIndex < 0 or rowIndex >= app.state.browse.rows.len:
    app.window.showInfo("Select a row in the data grid first.", "Delete Row")
    return
  let key = app.state.browse.keys[rowIndex]
  app.window.confirm("Delete the selected row from '" & table.name & "'? This cannot be undone after the transaction is committed.",
    "Delete Row", proc() =
      app.performWrite(proc() = discard deleteRow(app.state.driver, table, key),
        proc() = app.reloadBrowseWindow()))

proc saveChanges*(app: TaboraApp) =
  if not app.state.isOpen() or not app.state.driver.inTransaction():
    app.updateStatus()
    return
  try:
    app.state.driver.commitTransaction()
  except DbError as e:
    app.window.showError(e.msg, "Save Changes")
    return
  app.updateStatus()

proc revertChanges(app: TaboraApp) =
  if not app.state.isOpen() or not app.state.driver.inTransaction():
    app.updateStatus()
    return
  app.window.confirm("Discard all uncommitted changes?", "Revert Changes", proc() =
    try:
      app.state.driver.rollbackTransaction()
    except DbError as e:
      app.window.showError(e.msg, "Revert Changes")
      return
    app.window.showSqlEmpty("Results cleared", "Uncommitted changes were reverted.")
    app.refreshSchema()
    app.updateStatus())

proc leadingKeyword(sql: string): string =
  var i = 0
  while i < sql.len:
    while i < sql.len and sql[i] in {' ', '\t', '\r', '\n'}: inc i
    if i + 1 < sql.len and sql[i] == '-' and sql[i + 1] == '-':
      while i < sql.len and sql[i] != '\n': inc i
    elif i + 1 < sql.len and sql[i] == '/' and sql[i + 1] == '*':
      i += 2
      while i + 1 < sql.len and not (sql[i] == '*' and sql[i + 1] == '/'): inc i
      i += 2
    else:
      break
  while i < sql.len and (sql[i].isAlphaNumeric or sql[i] == '_'):
    result.add sql[i].toUpperAscii()
    inc i

proc executeSql*(app: TaboraApp) =
  if not app.state.isOpen():
    app.window.setSqlStatus("Open a database before executing SQL", true)
    return
  let statement = app.window.sqlText().strip()
  if statement.len == 0:
    app.window.setSqlStatus("SQL statement is empty", true)
    return

  let keyword = leadingKeyword(statement)
  let manualControl = keyword in ["BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE"]
  let vacuum = keyword == "VACUUM"
  var readOnly = false
  try:
    readOnly = app.state.driver.isReadOnlyStatement(statement)
  except DbError as e:
    app.window.showSqlMessage("SQL error", e.msg, true)
    app.window.setSqlStatus(e.msg, true)
    return

  var startedHere = false
  if not readOnly and not manualControl and not vacuum and not app.state.driver.inTransaction():
    try:
      app.state.driver.beginTransaction()
      startedHere = true
    except DbError as e:
      app.window.showSqlMessage("SQL error", e.msg, true)
      app.window.setSqlStatus(e.msg, true)
      return

  var res: SqlResult
  try:
    res = app.state.driver.query(statement, @[], SqlRowLimit)
  except DbError as e:
    var message = e.msg
    if startedHere and app.state.driver.inTransaction():
      try:
        app.state.driver.rollbackTransaction()
      except DbError as rollbackError:
        message.add "\nRollback also failed: " & rollbackError.msg
    app.window.showSqlMessage("SQL error", message, true)
    app.window.setSqlStatus("Error", true)
    app.updateStatus()
    return

  app.state.sqlResult = res
  app.state.sqlHasResult = true

  if res.columns.len > 0:
    var model = GridModel()
    for i, name in res.columns:
      model.columns.add GridColumn(key: "c" & $i, title: name,
        width: min(320.0, max(90.0, float(name.len) * 8.0 + 60.0)))
    for row in res.rows:
      var values: seq[string]
      for value in row: values.add value.display()
      model.rows.add values
    app.window.setSqlResult(model)
    var status = $res.rows.len & (if res.rows.len == 1: " row" else: " rows") &
                 " · " & formatMs(res.elapsedMs)
    if res.truncated:
      status.add " · showing first " & $SqlRowLimit
    app.window.setSqlStatus(status)
  else:
    let changed = $res.changes & (if res.changes == 1: " row changed" else: " rows changed")
    app.window.showSqlMessage("Statement completed",
      changed & " · " & formatMs(res.elapsedMs), false)
    app.window.setSqlStatus("Completed · " & formatMs(res.elapsedMs))

  if not readOnly or manualControl or vacuum:
    if keyword in ["ROLLBACK", "COMMIT", "END"]:
      app.window.showSqlEmpty("Statement executed",
        "Commit/rollback completed. Results will refresh on the next query.")
      app.refreshSchema()
    elif vacuum:
      app.reloadBrowseWindow()
    else:
      app.refreshSchema()
  app.updateStatus()

proc createTable(app: TaboraApp) =
  if not app.state.isOpen(): return
  discard showFormDialog("Create Table",
    "The column list is a SQL fragment, for example: id INTEGER PRIMARY KEY, name TEXT NOT NULL",
    @[
      FormField(label: "Table name", placeholder: "my_table"),
      FormField(label: "Column definitions", multiline: true,
                hint: "This fragment becomes CREATE TABLE \"name\" ( … ).")
    ],
    proc(values: seq[string]) =
      let name = if values.len > 0: values[0].strip() else: ""
      var defs = if values.len > 1: values[1].strip() else: ""
      if name.len == 0:
        app.window.showError("Table name is required.", "Create Table")
        return
      if defs.len == 0:
        app.window.showError("At least one column definition is required.", "Create Table")
        return
      if defs.endsWith(";"): defs = defs[0 ..< defs.len - 1].strip()
      let sql = "CREATE TABLE " & quoteIdent(name) & " (" & defs & ")"
      app.performWrite(proc() = discard app.state.driver.execute(sql),
        proc() =
          app.refreshSchema()
          app.window.switchToStructure()))

proc createIndex(app: TaboraApp) =
  if not app.state.isOpen(): return
  discard showFormDialog("Create Index",
    "Create a non-unique index on existing columns.",
    @[
      FormField(label: "Index name", placeholder: "idx_table_column"),
      FormField(label: "Table", placeholder: "table_name"),
      FormField(label: "Columns", placeholder: "column_a, column_b")
    ],
    proc(values: seq[string]) =
      let name = if values.len > 0: values[0].strip() else: ""
      let tableName = if values.len > 1: values[1].strip() else: ""
      let columnList = if values.len > 2: values[2].strip() else: ""
      if name.len == 0 or tableName.len == 0 or columnList.len == 0:
        app.window.showError("Index name, table and at least one column are required.", "Create Index")
        return
      let table = app.state.schema.schemaTable(tableName)
      if table.name.len == 0:
        app.window.showError("Unknown table: " & tableName, "Create Index")
        return
      if table.isView:
        app.window.showError("SQLite cannot create an index on a view.", "Create Index")
        return
      var cols: seq[string]
      for part in columnList.split(','):
        let col = part.strip()
        if col.len == 0: continue
        var known = false
        for existing in table.columns:
          if existing.name == col: known = true
        if not known:
          app.window.showError("Unknown column on " & tableName & ": " & col, "Create Index")
          return
        cols.add quoteIdent(col)
      if cols.len == 0:
        app.window.showError("At least one column is required.", "Create Index")
        return
      let sql = "CREATE INDEX " & quoteIdent(name) & " ON " & quoteIdent(tableName) &
                " (" & cols.join(", ") & ")"
      app.performWrite(proc() = discard app.state.driver.execute(sql),
        proc() = app.refreshSchema()))

proc compactDatabase(app: TaboraApp) =
  if not app.state.isOpen(): return
  let doVacuum = proc() =
    if not app.state.isOpen(): return
    try:
      discard app.state.driver.execute("VACUUM")
    except DbError as e:
      app.window.showError(e.msg, "Compact Database")
      return
    app.refreshSchema()
    app.window.showInfo("Database compacted successfully.", "Compact Database")
  app.resolvePendingChanges(
    "The database has uncommitted changes. Save them before compacting?",
    doVacuum)

proc integrityCheck(app: TaboraApp) =
  if not app.state.isOpen(): return
  try:
    let res = app.state.driver.query("PRAGMA integrity_check", @[], 100)
    var lines: seq[string]
    for row in res.rows:
      if row.len > 0: lines.add row[0].display()
    let text = lines.join("\n")
    if text == "ok":
      app.window.showInfo("Integrity check passed.", "Integrity Check")
    else:
      app.window.showError(text, "Integrity Check")
  except DbError as e:
    app.window.showError(e.msg, "Integrity Check")

proc preferences(app: TaboraApp) =
  discard showFormDialog("Preferences",
    "Rows fetched per page when browsing a table. Applies to the next page load.",
    @[FormField(label: "Rows per page (25–5000)", value: $app.state.settings.pageSize)],
    proc(values: seq[string]) =
      let text = if values.len > 0: values[0].strip() else: ""
      var size = 0
      try:
        size = parseInt(text)
      except ValueError:
        app.window.showError("Rows per page must be a number.", "Preferences")
        return
      app.state.settings.error = ""
      if not app.state.settings.setPageSize(size):
        app.window.showError(app.state.settings.error, "Preferences")
        return
      if app.state.isOpen() and app.state.currentTable.len > 0:
        app.loadBrowse(0)
      app.updateStatus())

proc documentation(app: TaboraApp) =
  showHelpDialog("Tabora Documentation", @[
    ("Opening databases", "File > Open Database, or Ctrl+O. Use New Database for a new SQLite file. The sidebar and structure tab update from the real schema."),
    ("Browsing", "Select a table or view in the sidebar. Browse Data loads 200 rows per page; scrolling near the end appends the next page while Prev/Next still move between pages. Filtering resets the loaded window. Insert, Edit Cell and Delete work when the table has a usable row key."),
    ("Editing model", "Writes stay inside one SQLite transaction. Save Changes commits them; Revert Changes rolls them back. The status bar shows whether changes are uncommitted."),
    ("Execute SQL", "One statement at a time. Ctrl+Enter runs the editor. SELECT results are capped at 2,000 rows. Mutating statements join the same uncommitted transaction."),
    ("Limits", "Views and WITHOUT ROWID tables with composite keys are read-only in the grid. BLOBs are shown but not edited. NimUI provides no SQL syntax highlighting and no native OS menu bar.")
  ])

proc about(app: TaboraApp) =
  showAboutDialog(AppVersion,
    "A native desktop database browser and editor built with Nim and NimUI.\n" &
    "SQLite is the tested driver. libSQL, DuckDB and Turso are planned, not claimed.")

proc chooseRecent(app: TaboraApp, path: string) =
  let index = app.state.settings.recentIndex(path)
  if index < 0:
    return
  app.state.settings.error = ""
  let opened = app.state.settings.openRecent(index)
  app.window.setRecentDatabases(app.state.settings.recentPaths)
  let configError = app.state.settings.error
  app.state.settings.error = ""
  case opened.status
  of rosSuccess:
    if configError.len > 0:
      app.window.showInfo(configError, "Recent Databases")
    app.openDatabase(opened.path, false)
  of rosFileNotFound, rosBookmarkInvalid:
    var message = opened.message
    if configError.len > 0:
      message.add "\n" & configError
    app.window.showError(message, "Recent Databases")
  of rosInvalidIndex:
    discard

proc clearRecent(app: TaboraApp) =
  app.state.settings.error = ""
  app.state.settings.clearRecent()
  app.window.setRecentDatabases(app.state.settings.recentPaths)
  if app.state.settings.error.len > 0:
    let message = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(message, "Recent Databases")

proc browseAdd(app: TaboraApp) = app.addRow()
proc browseDelete(app: TaboraApp) = app.deleteSelectedRow()

proc install*(app: TaboraApp) =
  discard screen.instance().addComponent(app.window.rootComponent())
  app.window.setRecentDatabases(app.state.settings.recentPaths)
  app.resetUi()
  if app.state.settings.error.len > 0:
    let message = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(message, "Tabora Configuration")

proc newTaboraApp*(quitHook: proc(): void = nil): TaboraApp =
  let settings = loadSettings()
  let state = newAppState(settings)
  result = TaboraApp(state: state, quitHook: quitHook)
  let self = result

  var actions = WindowActions()
  actions.onOpenDatabase = proc() = self.chooseOpen()
  actions.onNewDatabase = proc() = self.chooseNew()
  actions.onOpenRecent = proc(path: string) = self.chooseRecent(path)
  actions.onClearRecent = proc() = self.clearRecent()
  actions.onCloseDatabase = proc() = self.closeWithPrompt(proc() = discard)
  actions.onExit = proc() = self.exitApp()
  actions.onSaveChanges = proc() = self.saveChanges()
  actions.onRevertChanges = proc() = self.revertChanges()
  actions.onRefresh = proc() = self.refreshSchema()
  actions.onCreateTable = proc() = self.createTable()
  actions.onCreateIndex = proc() = self.createIndex()
  actions.onExecuteSql = proc() = self.window.switchToSql()
  actions.onRunSql = proc() = self.executeSql()
  actions.onCompact = proc() = self.compactDatabase()
  actions.onIntegrityCheck = proc() = self.integrityCheck()
  actions.onPreferences = proc() = self.preferences()
  actions.onDocumentation = proc() = self.documentation()
  actions.onAbout = proc() = self.about()
  actions.onViewStructure = proc() = self.window.switchToStructure()
  actions.onViewBrowse = proc() = self.window.switchToBrowse()
  actions.onViewSql = proc() = self.window.switchToSql()
  actions.onToggleSidebar = proc() = self.window.toggleSidebar()
  actions.onBrowseRefresh = proc() = self.reloadBrowseWindow()
  actions.onBrowseSearch = proc() = self.browseSearch()
  actions.onBrowseClear = proc() = self.browseClear()
  actions.onBrowsePrev = proc() = self.browsePrev()
  actions.onBrowseNext = proc() = self.browseNext()
  actions.onBrowseScroll = proc() = self.browseScrolled()
  actions.onBrowseAdd = proc() = self.browseAdd()
  actions.onBrowseDelete = proc() = self.browseDelete()
  actions.onBrowseCellApply = proc() = self.browseCellApply()
  actions.onBrowseCellCancel = proc() = self.browseCellCancel()
  actions.onBrowseCellEdit = proc() = self.browseCellEdit()
  actions.onBrowseCellSetNull = proc() = self.browseCellSetNull()
  actions.onCellSelected = proc(row, col: int) = self.browseCellSelected(row, col)
  actions.onCellDoubleClicked = proc(row, col: int) = self.editCellAt(row, col)
  actions.onBrowseTableChanged = proc() = self.browseTableChanged()
  actions.onTableSelected = proc(table: string) = self.selectTable(table, true)

  self.window = newMainWindow(actions)
