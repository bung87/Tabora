## Application controller: owns the active database driver, performs actions
## requested by the presentation layer, and updates the MainWindow through its
## public view API. Driver details stay below this module; widgets never see them.

import std/[os, strutils, unicode, times, atomics, typedthreads, options]
import nimui/core/screen
import nimui/call_later
import nimui/backend/file_dialog_hooks
import nimui/backend/text_input_hooks
import ../ui/main_window
import ../ui/grid
import ../ui/dialogs
import ../database/[driver, types, records, identifiers, factory]
import ../database/csv
import ../database/dump
import ./state
import ./recent
import ./sql_text
import ./turso_credentials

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
proc leadingKeyword(sql: string): string

proc formatMs(ms: float): string =
  let rounded = float(int(ms * 10.0 + 0.5)) / 10.0
  $rounded & " ms"

proc databaseDisplayName(path: string, kind: DriverKind): string =
  ## File databases show their base name; Turso URLs show host/path without scheme.
  if kind == dkTurso:
    var rest = path.strip()
    let schemeEnd = rest.find("://")
    if schemeEnd >= 0: rest = rest[schemeEnd + 3 .. ^1]
    if rest.len > 0: return rest
    return path
  extractFilename(path)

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
    GridColumn(key: "column", title: "Column", width: 150.0),
    GridColumn(key: "type", title: "Data Type", width: 110.0),
    GridColumn(key: "pk", title: "PK", width: 45.0),
    GridColumn(key: "notnull", title: "Not Null", width: 65.0),
    GridColumn(key: "default", title: "Default", width: 140.0),
    GridColumn(key: "collation", title: "Collation", width: 85.0),
    GridColumn(key: "flags", title: "Flags", width: 130.0),
    GridColumn(key: "fk", title: "Foreign Key", width: 140.0),
    GridColumn(key: "checks", title: "Checks", width: 170.0)
  ]
  var rows: seq[seq[string]]
  proc addTable(table: TableInfo) =
    var tableFlags: seq[string]
    if table.isView: tableFlags.add "VIEW"
    if table.withoutRowid: tableFlags.add "WITHOUT ROWID"
    if table.strict: tableFlags.add "STRICT"
    if table.virtual: tableFlags.add "VIRTUAL"
    if tableFlags.len > 0 or table.checks.len > 0:
      rows.add @[
        table.name,
        "(table)",
        (if table.isView: "(view)" else: (if table.virtual: "(virtual)" else: "(table)")),
        "", "", "", "",
        tableFlags.join(", "),
        "",
        table.checks.join("; ")
      ]
    proc addColumn(col: ColumnInfo) =
      var flags: seq[string]
      if col.generated: flags.add "GENERATED"
      if col.hidden: flags.add "HIDDEN"
      rows.add @[
        table.name,
        col.name,
        (if col.declaredType.len > 0: col.declaredType else: "(none)"),
        (if col.primaryKeyOrder > 0: $col.primaryKeyOrder else: ""),
        (if col.notNull: "No" else: "Yes"),
        col.defaultValue,
        col.collation,
        flags.join(", "),
        col.foreignKey,
        ""
      ]
    for col in table.columns: addColumn(col)
    for col in table.hiddenColumns: addColumn(col)
  for t in schema.tables: addTable(t)
  for v in schema.views: addTable(v)
  result.rows = rows

proc structureColumnCount(schema: Schema): int =
  for t in schema.tables: result += t.columns.len + t.hiddenColumns.len
  for v in schema.views: result += v.columns.len + v.hiddenColumns.len

proc buildSidebarModel(app: TaboraApp): SidebarModel =
  result.databaseLabel = databaseDisplayName(app.state.dbPath, app.state.driver.kind)
  for t in app.state.schema.tables:
    result.tables.add SidebarNode(kind: "table", name: t.name, tableName: t.name,
                                  icon: "icons/16/view-form-table.png")
  for v in app.state.schema.views:
    result.views.add SidebarNode(kind: "view", name: v.name, tableName: v.name,
                                 icon: "icons/16/view-list-text.png")
  for idx in app.state.schema.indexes:
    result.indexes.add SidebarNode(kind: "index", name: idx.name, tableName: idx.tableName,
                                   icon: "icons/16/index.png")
  for trg in app.state.schema.triggers:
    result.triggers.add SidebarNode(kind: "trigger", name: trg.name, tableName: trg.tableName,
                                    icon: "icons/16/trigger.png")

proc showNoTable(app: TaboraApp) =
  app.window.showBrowseEmpty("No table selected",
    "Choose a table in the sidebar or in the table selector above.")
  app.window.setBrowseAvailability(false, false)
  app.window.setBrowseQueryControls(@[], "", "", false)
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
    dbName = databaseDisplayName(app.state.dbPath, app.state.driver.kind)
    fullPath = app.state.dbPath
    connection = "Connected · " & app.state.driver.version()
    if app.state.driver.readOnly:
      connection.add " · read-only"
    if app.state.currentTable.len > 0:
      var label = app.state.currentTable
      let info = app.state.tableInfo()
      if info.isView: label.add " (view)"
      elif not info.hasEditableKey(app.state.driver.kind): label.add " (read-only)"
      tableName = label
      if app.state.browse.tableName == app.state.currentTable:
        records = $app.state.browse.total & (if app.state.browse.total == 1: " row" else: " rows")
        if app.state.browse.total > 0 and int64(app.state.browse.rows.len) < app.state.browse.total:
          records.add " · " & $app.state.browse.rows.len & " loaded"
    if app.state.driver.inTransaction(): modified = "Modified — uncommitted"
    elif app.state.driver.readOnly: modified = "Read-only"
    else: modified = "Saved"

  app.window.setStatus(dbName, fullPath, connection, tableName, records, modified)
  let hasTable = open and app.state.currentTable.len > 0 and
                 app.state.tableInfo().name.len > 0
  let caps = if open: app.state.driver.capabilities else: DriverCapabilities()
  app.window.setDatabaseActions(open, open and app.state.driver.inTransaction(),
                                open and not app.state.driver.readOnly, hasTable,
                                caps.supportsVacuum, caps.supportsIntegrityCheck,
                                caps.supportsAlterColumn, caps.supportsTriggers,
                                caps.supportsCreateIndex)

proc resetUi(app: TaboraApp) =
  app.state.schema = Schema()
  app.state.currentTable = ""
  app.state.browsePageIndex = 0
  app.state.browseBasePage = 0
  app.state.browseLoadedThrough = 0
  app.state.browse = BrowsePage()
  app.state.browseFilter = ""
  app.state.browseFilterColumn = ""
  app.state.browseSortColumn = ""
  app.state.browseSortDesc = false
  app.state.sqlHasResult = false
  app.loadingMore = false
  app.window.setSidebar(SidebarModel(databaseLabel: "Database"))
  app.window.showStructureEmpty("No database open",
    "Use File > Open Database for SQLite, libSQL or DuckDB files, or File > Open Turso Remote Database to connect to Turso.")
  app.window.setBrowseTables(@[], "")
  app.window.setBrowseQueryControls(@[], "", "", false)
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
                  $structureColumnCount(app.state.schema) & " columns"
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
  app.state.browseFilterColumn = ""
  app.state.browseSortColumn = ""
  app.state.browseSortDesc = false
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
  let filterColumn = app.state.browseFilterColumn
  let sortColumn = app.state.browseSortColumn
  let sortDesc = app.state.browseSortDesc
  try:
    let total = countRows(app.state.driver, table, filter, filterColumn)
    let pages = totalPages(total, pageSize)
    var acc = BrowsePage(tableName: table.name, pageSize: pageSize, total: total,
                         keyExpr: keyExpressionFor(table, app.state.driver.kind),
                         readOnly: not hasEditableKey(table, app.state.driver.kind))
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
        let part = fetchPage(app.state.driver, table, p, pageSize, filter,
                             countTotal = false, filterColumn = filterColumn,
                             sortColumn = sortColumn, sortDesc = sortDesc)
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
  app.window.setBrowseAvailability(true, not app.state.driver.readOnly and
                                     not table.isView and
                                     table.hasEditableKey(app.state.driver.kind))
  app.updatePager()
  app.window.setBrowseFilter(app.state.browseFilter)
  var columnNames: seq[string]
  for col in table.columns: columnNames.add col.name
  app.window.setBrowseQueryControls(columnNames, filterColumn, sortColumn, sortDesc)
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
                     app.state.browseFilter, countTotal = false,
                     filterColumn = app.state.browseFilterColumn,
                     sortColumn = app.state.browseSortColumn,
                     sortDesc = app.state.browseSortDesc)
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
  if driver.readOnly:
    app.window.showError("The database is open read-only.", "Read-Only Database")
    return
  let startedHere = not driver.inTransaction()
  try:
    if startedHere: driver.beginTransaction()
    if driver.capabilities.supportsSavepoints:
      discard driver.execute("SAVEPOINT tabora_write")
      try:
        action()
        discard driver.execute("RELEASE tabora_write")
      except DbError as e:
        var message = e.msg
        try:
          discard driver.execute("ROLLBACK TO tabora_write")
          discard driver.execute("RELEASE tabora_write")
        except DbError as rollbackError:
          message.add "\nSavepoint rollback also failed: " & rollbackError.msg
        raise newDbError(message, e.code, e.sql)
    else:
      # Drivers without savepoints (e.g. DuckDB) still rely on the enclosing
      # transaction started above; an error rolls it back below.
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
    let total = countRows(app.state.driver, table, app.state.browseFilter,
                          app.state.browseFilterColumn)
    let size = app.state.settings.pageSize
    let page = if total <= 0: 0 else: int((total - 1) div int64(size))
    app.loadBrowse(page, 0)
  except DbError as e:
    app.window.showError(e.msg, "Browse Data")

proc doOpen(app: TaboraApp, path: string, options: OpenOptions) =
  let candidate = newDriver(options.kind)
  try:
    candidate.openWithOptions(path, options)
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
    app.state.browseFilterColumn = ""
    app.state.browseSortColumn = ""
    app.state.browseSortDesc = false
    app.state.sqlHasResult = false
    app.loadingMore = false

    app.window.setBrowseFilter("")
    app.window.showSqlEmpty()
    app.window.setSqlStatus("Ready")
    app.window.switchToStructure()

    app.state.settings.error = ""
    if not options.uri and options.kind != dkTurso:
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

proc openDatabase*(app: TaboraApp, path: string, createNew = false,
                   readOnly = false, uri = false,
                   busyTimeoutMs = DefaultBusyTimeoutMs,
                   queryTimeoutMs = DefaultQueryTimeoutMs,
                   kind: DriverKind = dkSQLite, detectKind = true) =
  let options = OpenOptions(kind: if detectKind: detectDriverKind(path)
                                 else: kind,
                            createNew: createNew, readOnly: readOnly, uri: uri,
                            busyTimeoutMs: busyTimeoutMs,
                            queryTimeoutMs: queryTimeoutMs)
  app.resolvePendingChanges(
    "The current database has uncommitted changes. Save them before opening another database?",
    proc() = app.doOpen(path, options))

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

proc requestWindowClose*(app: TaboraApp): bool =
  ## SDL window-close hook: return true to let the backend stop the loop.
  ## Uncommitted changes are resolved through the same Save/Revert prompt as
  ## File > Exit; the prompt is asynchronous, so veto this close request.
  if app.state.isModified():
    app.closeWithPrompt(proc() = app.finishQuit())
    return false
  if app.state.isOpen() and not app.closeDatabase():
    return false
  true

proc openConfiguredDatabase(app: TaboraApp, path: string, createNew = false,
                            forceReadOnly = false,
                            kind: DriverKind = dkSQLite, detectKind = true) =
  let readOnly = (not createNew) and
                 (forceReadOnly or app.state.settings.openReadOnly)
  app.openDatabase(path, createNew, readOnly = readOnly,
                   busyTimeoutMs = app.state.settings.busyTimeoutMs,
                   queryTimeoutMs = app.state.settings.queryTimeoutMs,
                   kind = kind, detectKind = detectKind)

proc chooseOpen(app: TaboraApp) =
  requestFileDialog(fdOpenFile, "Open Database",
    @[("Supported databases", "db;sqlite;sqlite3;libsql;duckdb;ddb"),
      ("SQLite databases", "db;sqlite;sqlite3"),
      ("libSQL databases", "db;libsql"),
      ("DuckDB databases", "duckdb;ddb"),
      ("All files", "*")], "", false,
    proc(paths: seq[string], cancelled: bool) =
      if not cancelled and paths.len > 0:
        app.openConfiguredDatabase(paths[0], false, detectKind = true))

proc chooseOpenReadOnly(app: TaboraApp) =
  requestFileDialog(fdOpenFile, "Open Database (Read-Only)",
    @[("Supported databases", "db;sqlite;sqlite3;libsql;duckdb;ddb"),
      ("All files", "*")], "", false,
    proc(paths: seq[string], cancelled: bool) =
      if not cancelled and paths.len > 0:
        app.openConfiguredDatabase(paths[0], false, forceReadOnly = true,
                                   detectKind = true))

proc chooseNew(app: TaboraApp) =
  requestFileDialog(fdSaveFile, "New SQLite or libSQL Database",
    @[("Database files", "db;sqlite;sqlite3;libsql"), ("All files", "*")], "", false,
    proc(paths: seq[string], cancelled: bool) =
      if not cancelled and paths.len > 0:
        app.openConfiguredDatabase(paths[0], true, detectKind = true))

proc chooseOpenAs(app: TaboraApp, kind: DriverKind) =
  let label = $kind
  requestFileDialog(fdOpenFile, "Open " & label & " Database",
    fileFiltersFor(kind), "", false,
    proc(paths: seq[string], cancelled: bool) =
      if not cancelled and paths.len > 0:
        app.openConfiguredDatabase(paths[0], false, kind = kind,
                                   detectKind = false))

proc chooseNewAs(app: TaboraApp, kind: DriverKind) =
  let label = $kind
  requestFileDialog(fdSaveFile, "New " & label & " Database",
    fileFiltersFor(kind), "", false,
    proc(paths: seq[string], cancelled: bool) =
      if not cancelled and paths.len > 0:
        app.openConfiguredDatabase(paths[0], true, kind = kind,
                                   detectKind = false))

proc openTursoDatabase*(app: TaboraApp, url, token: string,
                        rememberToken = false) =
  ## Connect to a remote Turso/libSQL database. The token is kept in memory on
  ## the driver (never in state or UI), redacted from driver errors, and only
  ## persisted when the caller asks to remember it.
  let options = OpenOptions(kind: dkTurso, authToken: token,
                            busyTimeoutMs: app.state.settings.busyTimeoutMs,
                            queryTimeoutMs: app.state.settings.queryTimeoutMs)
  app.resolvePendingChanges(
    "The current database has uncommitted changes. Save them before opening another database?",
    proc() =
      app.doOpen(url, options)
      if app.state.isOpen() and app.state.driver.kind == dkTurso:
        var store = loadTursoCredentials()
        if rememberToken:
          if not store.saveTursoCredential(url, token):
            app.window.showInfo("Connected, but the credential could not be saved: " &
              store.error, "Turso Credentials")
        elif store.findTursoCredential(url).isSome:
          if not store.removeTursoCredential(url):
            app.window.showInfo("Connected, but the stored credential could not be removed: " &
              store.error, "Turso Credentials"))

proc chooseOpenTurso(app: TaboraApp) =
  let store = loadTursoCredentials()
  var url = ""
  var token = ""
  var remember = false
  if store.credentials.len > 0:
    url = store.credentials[0].url
    token = store.credentials[0].authToken
    remember = true
  discard showFormDialog("Open Turso Remote Database",
    "Connect to a remote libSQL/Turso database. The auth token is sent only to the remote database; it is never logged, and when remembered it is stored with owner-only permissions in the Tabora configuration folder.",
    @[
      FormField(label: "Database URL", value: url,
                placeholder: "libsql://your-database.turso.io"),
      FormField(label: "Auth token", value: token, password: true,
                placeholder: "Turso database token",
                hint: "Hidden in the dialog and redacted from error messages"),
      FormField(label: "Remember token", value: (if remember: "yes" else: "no"),
                hint: "yes saves it to turso_credentials.json (owner-only); no removes any saved token for this URL")
    ],
    proc(values: seq[string]) =
      let newUrl = if values.len > 0: values[0].strip() else: ""
      let newToken = if values.len > 1: values[1].strip() else: ""
      let rememberText = if values.len > 2: values[2].strip().toLowerAscii() else: "no"
      if newUrl.len == 0:
        app.window.showError("A database URL is required.", "Open Turso Database")
        return
      if not isSupportedTursoUrl(newUrl):
        app.window.showError("Unsupported Turso URL. Use libsql://, https://, http://, ws:// or wss://.",
                             "Open Turso Database")
        return
      if newToken.len == 0:
        app.window.showError("An auth token is required.", "Open Turso Database")
        return
      if rememberText notin ["yes", "no", "true", "false", "1", "0"]:
        app.window.showError("Remember token must be yes or no.", "Open Turso Database")
        return
      app.openTursoDatabase(newUrl, newToken, rememberText in ["yes", "true", "1"]))

proc browseTableChanged(app: TaboraApp) =
  let name = app.window.selectedBrowseTable()
  if name.len == 0: return
  if name != app.state.currentTable:
    app.selectTable(name, false)

proc browseSearch(app: TaboraApp) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  app.state.browseFilter = app.window.browseFilterText()
  app.state.browseFilterColumn = app.window.browseFilterColumn()
  app.state.browsePageIndex = 0
  app.loadBrowse(0)

proc browseClear(app: TaboraApp) =
  app.window.setBrowseFilter("")
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  app.state.browseFilter = ""
  app.state.browseFilterColumn = ""
  app.state.browsePageIndex = 0
  app.loadBrowse(0)

proc browseFilterColumnChanged*(app: TaboraApp) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  app.state.browseFilter = app.window.browseFilterText()
  app.state.browseFilterColumn = app.window.browseFilterColumn()
  app.state.browsePageIndex = 0
  app.loadBrowse(0)

proc browseSortChanged*(app: TaboraApp) =
  if not app.state.isOpen() or app.state.currentTable.len == 0: return
  let (col, desc) = app.window.browseSortSelection()
  app.state.browseSortColumn = col
  app.state.browseSortDesc = desc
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
  if table.name.len == 0 or table.isView or not table.hasEditableKey(app.state.driver.kind):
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
      hint = "Leave empty to let the database assign the key."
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
            row.add((col.name, parseDbValue(col, text, false, app.state.driver.kind)))
      except ValueError as e:
        app.window.showError(e.msg, "Insert Row")
        return
      app.performWrite(proc() = discard insertRow(app.state.driver, table, row),
        proc() = app.gotoLastPage()))

proc editCellAt(app: TaboraApp, rowIndex, colIndex: int) =
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey(app.state.driver.kind): return
  if rowIndex < 0 or rowIndex >= app.state.browse.rows.len: return
  if colIndex < 0 or colIndex >= table.columns.len: return
  let colInfo = table.columns[colIndex]
  if colInfo.generated:
    app.window.showError("Generated columns are computed by the database and cannot be edited.", "Edit Cell")
    return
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
          parseDbValue(colInfo, text, false, app.state.driver.kind)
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
  let editable = not table.isView and hasEditableKey(table, app.state.driver.kind) and
                 not table.columns[colIndex].generated and
                 current.kind != dbBlob and current.display().runeLen <= 80
  let value = if current.kind == dbNull: "" else: current.display()
  app.window.setSelectedCell(rowIndex, colIndex, value, current.kind == dbNull, editable)

proc browseCellApply(app: TaboraApp) =
  let (row, col) = app.window.selectedBrowseCell()
  if row < 0 or col < 0: return
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey(app.state.driver.kind): return
  let colInfo = table.columns[col]
  if colInfo.generated: return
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
        parseDbValue(colInfo, text, false, app.state.driver.kind)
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
  if table.name.len == 0 or table.isView or not table.hasEditableKey(app.state.driver.kind): return
  let colInfo = table.columns[col]
  if colInfo.generated: return
  if colInfo.notNull:
    app.window.showError("Column '" & colInfo.name & "' does not allow NULL.", "Edit Cell")
    return
  app.window.setCellPendingNull(true)

proc deleteSelectedRow(app: TaboraApp) =
  let table = app.state.tableInfo()
  if table.name.len == 0 or table.isView or not table.hasEditableKey(app.state.driver.kind): return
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

proc presentSqlResult(app: TaboraApp, res: SqlResult, prefix = "",
                      title = "Statement completed") =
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
    var status = prefix & $res.rows.len & (if res.rows.len == 1: " row" else: " rows") &
                 " · " & formatMs(res.elapsedMs)
    if res.truncated:
      status.add " · showing first " & $SqlRowLimit
    app.window.setSqlStatus(status)
  else:
    let changed = $res.changes & (if res.changes == 1: " row changed" else: " rows changed")
    app.window.showSqlMessage(title, prefix & changed & " · " & formatMs(res.elapsedMs), false)
    app.window.setSqlStatus("Completed · " & formatMs(res.elapsedMs))

type
  SqlWorker = object
    driver: DatabaseDriver
    scriptMode: bool
    statements: seq[string]
    readOnlyFlags: seq[bool]
    maxRows: int
    rowResult: SqlResult
    hasRowResult: bool
    totalChanges: int
    totalMs: float
    executed: int
    wrote: bool
    didVacuum: bool
    errorMsg: string
    errorCode: int
    errorSql: string
    done: Atomic[bool]
    currentStatement: Atomic[int]

  SqlInteractiveState = ref object
    app: TaboraApp
    worker: SqlWorker
    thread: Thread[ptr SqlWorker]
    dialog: ProgressDialog
    doneHandled: bool
    cancelled: bool
    startedHere: bool
    scriptMode: bool
    readOnly: bool
    manualControl: bool
    vacuum: bool
    hasManual: bool
    keyword: string

proc runSqlWorker(worker: ptr SqlWorker) {.thread.} =
  try:
    if not worker[].scriptMode:
      worker[].rowResult = worker[].driver.query(worker[].statements[0], @[], worker[].maxRows)
      worker[].hasRowResult = true
      worker[].executed = 1
    else:
      for i, stmt in worker[].statements:
        worker[].currentStatement.store(i + 1)
        let kw = leadingKeyword(stmt)
        let manual = kw in ["BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE"]
        let vacuum = kw == "VACUUM"
        let res = worker[].driver.query(stmt, @[], worker[].maxRows)
        inc worker[].executed
        worker[].totalMs += res.elapsedMs
        if res.columns.len > 0:
          worker[].rowResult = res
          worker[].hasRowResult = true
        else:
          worker[].totalChanges += res.changes
        let stmtReadOnly =
          if i < worker[].readOnlyFlags.len: worker[].readOnlyFlags[i]
          else: false
        if not stmtReadOnly and not manual and not vacuum:
          worker[].wrote = true
        if vacuum: worker[].didVacuum = true
  except DbError as e:
    worker[].errorMsg = e.msg
    worker[].errorCode = e.code
    worker[].errorSql = e.sql
    if worker[].scriptMode:
      worker[].errorMsg = "Statement " & $worker[].currentStatement.load() & ": " & e.msg
  worker[].done.store(true)

proc finishSqlInteractive(state: SqlInteractiveState) =
  let app = state.app
  let worker = addr state.worker
  state.doneHandled = true
  closeProgressDialog(state.dialog)
  let cancelled = state.cancelled and worker[].errorMsg.len > 0 and
                  (worker[].errorCode == 9 or
                   worker[].errorMsg.toLowerAscii().contains("interrupted"))
  if worker[].errorMsg.len > 0:
    var message = worker[].errorMsg
    if state.startedHere and app.state.driver.inTransaction():
      try:
        app.state.driver.rollbackTransaction()
      except DbError as rollbackError:
        message.add "\nRollback also failed: " & rollbackError.msg
    if cancelled:
      app.window.showSqlMessage("Query cancelled",
        "The running SQL statement was cancelled; uncommitted changes from it were rolled back.",
        false)
      app.window.setSqlStatus("Cancelled")
    else:
      app.window.showSqlMessage("SQL error", message, true)
      app.window.setSqlStatus("Error", true)
    app.updateStatus()
    return

  if state.scriptMode:
    var finalResult = worker[].rowResult
    if not worker[].hasRowResult:
      finalResult = SqlResult(columns: @[], rows: @[], elapsedMs: worker[].totalMs,
                              changes: worker[].totalChanges)
    let prefix = $worker[].executed &
      (if worker[].executed == 1: " statement · " else: " statements · ")
    app.presentSqlResult(finalResult, prefix, "Script completed")
    if worker[].wrote or worker[].didVacuum or state.hasManual:
      if state.hasManual and not worker[].hasRowResult:
        app.window.showSqlEmpty("Script executed",
          "The script completed. Results will refresh on the next query.")
      app.refreshSchema()
      if worker[].didVacuum:
        app.reloadBrowseWindow()
  else:
    app.presentSqlResult(worker[].rowResult)
    if not state.readOnly or state.manualControl or state.vacuum:
      if state.keyword in ["ROLLBACK", "COMMIT", "END"]:
        app.window.showSqlEmpty("Statement executed",
          "Commit/rollback completed. Results will refresh on the next query.")
        app.refreshSchema()
      elif state.vacuum:
        app.reloadBrowseWindow()
      else:
        app.refreshSchema()
  app.updateStatus()

proc pollSqlInteractive(state: SqlInteractiveState) =
  if state.doneHandled: return
  let worker = addr state.worker
  if not worker[].done.load():
    if state.scriptMode and worker[].statements.len > 0:
      let done = worker[].currentStatement.load()
      updateProgress(state.dialog, 0.0,
        "Executing statement " & $min(max(1, done), worker[].statements.len) &
        " of " & $worker[].statements.len)
    else:
      updateProgress(state.dialog, 0.0, "Running SQL · click Cancel to interrupt")
    let self = state
    callLater(proc() = pollSqlInteractive(self))
    return
  joinThread(state.thread)
  finishSqlInteractive(state)

proc launchSqlInteractive(app: TaboraApp, statements: seq[string],
                          readOnlyFlags: seq[bool], scriptMode: bool,
                          startedHere: bool, scriptReadOnly, scriptManual,
                          scriptVacuum, scriptHasManual: bool, keyword: string,
                          maxRows: int = SqlRowLimit) =
  let state = SqlInteractiveState(app: app,
    worker: SqlWorker(driver: app.state.driver, scriptMode: scriptMode,
                      statements: statements, readOnlyFlags: readOnlyFlags,
                      maxRows: maxRows),
    startedHere: startedHere, scriptMode: scriptMode,
    readOnly: scriptReadOnly, manualControl: scriptManual,
    vacuum: scriptVacuum, hasManual: scriptHasManual, keyword: keyword)
  var th: Thread[ptr SqlWorker]
  createThread(th, runSqlWorker, addr state.worker)
  var waited = 0
  while not state.worker.done.load() and waited < 30:
    sleep(1)
    inc waited
  if state.worker.done.load():
    joinThread(th)
    finishSqlInteractive(state)
    return
  state.thread = move(th)
  let self = state
  state.dialog = showProgressDialog(
    if scriptMode: "Execute SQL Script" else: "Execute SQL",
    (if app.state.driver.capabilities.supportsInterrupt:
       "The statement is still running. Cancel interrupts it through the driver."
     else:
       "The statement is still running. Cancel requests interruption; " &
       $app.state.driver.kind & " may finish the current statement."),
    proc() =
      if self.cancelled: return
      self.cancelled = true
      setProgressCancelEnabled(self.dialog, false)
      updateProgress(self.dialog, 0.0, "Cancelling...")
      self.app.state.driver.interrupt(),
    closeOnCancel = false)
  setProgressIndeterminate(state.dialog, true)
  pollSqlInteractive(state)

proc executeSqlInteractive*(app: TaboraApp) =
  if not app.state.isOpen():
    app.window.setSqlStatus("Open a database before executing SQL", true)
    return
  var statement = app.window.sqlSelectedText().strip()
  if statement.len == 0:
    statement = statementAtCursor(app.window.sqlText(), app.window.sqlCaretIndex()).strip()
  if statement.len == 0:
    app.window.setSqlStatus("SQL statement is empty", true)
    return
  app.state.settings.error = ""
  app.state.settings.addSqlHistory(statement)
  app.window.setSqlHistory(app.state.settings.sqlHistory)
  if app.state.settings.error.len > 0:
    let historyError = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(historyError, "SQL History")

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
  app.launchSqlInteractive(@[statement], @[readOnly], false, startedHere,
    readOnly, manualControl, vacuum, false, keyword)

proc executeSqlScriptInteractive*(app: TaboraApp) =
  if not app.state.isOpen():
    app.window.setSqlStatus("Open a database before executing SQL", true)
    return
  var script = app.window.sqlSelectedText().strip()
  if script.len == 0:
    script = app.window.sqlText().strip()
  if script.len == 0:
    app.window.setSqlStatus("SQL script is empty", true)
    return
  let statements = splitSqlStatements(script)
  if statements.len == 0:
    app.window.setSqlStatus("SQL script is empty", true)
    return
  app.state.settings.error = ""
  app.state.settings.addSqlHistory(script)
  app.window.setSqlHistory(app.state.settings.sqlHistory)
  if app.state.settings.error.len > 0:
    let historyError = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(historyError, "SQL History")

  var needsWrite = false
  var hasManual = false
  var hasVacuum = false
  var readOnlyFlags: seq[bool]
  for stmt in statements:
    let kw = leadingKeyword(stmt)
    let manual = kw in ["BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE"]
    let isVacuum = kw == "VACUUM"
    var isReadOnly = false
    try:
      isReadOnly = app.state.driver.isReadOnlyStatement(stmt)
    except DbError as e:
      app.window.showSqlMessage("SQL error", e.msg, true)
      app.window.setSqlStatus(e.msg, true)
      return
    readOnlyFlags.add isReadOnly
    if manual: hasManual = true
    if isVacuum: hasVacuum = true
    if not isReadOnly and not manual and not isVacuum: needsWrite = true
  var startedHere = false
  if needsWrite and not hasManual and not hasVacuum and not app.state.driver.inTransaction():
    try:
      app.state.driver.beginTransaction()
      startedHere = true
    except DbError as e:
      app.window.showSqlMessage("SQL error", e.msg, true)
      app.window.setSqlStatus(e.msg, true)
      return
  app.launchSqlInteractive(statements, readOnlyFlags, true, startedHere,
    false, false, false, hasManual, "")

proc executeSql*(app: TaboraApp) =
  if not app.state.isOpen():
    app.window.setSqlStatus("Open a database before executing SQL", true)
    return
  var statement = app.window.sqlSelectedText().strip()
  if statement.len == 0:
    statement = statementAtCursor(app.window.sqlText(), app.window.sqlCaretIndex()).strip()
  if statement.len == 0:
    app.window.setSqlStatus("SQL statement is empty", true)
    return

  app.state.settings.error = ""
  app.state.settings.addSqlHistory(statement)
  app.window.setSqlHistory(app.state.settings.sqlHistory)
  if app.state.settings.error.len > 0:
    let historyError = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(historyError, "SQL History")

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

  app.presentSqlResult(res)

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

proc executeSqlScript*(app: TaboraApp) =
  ## Execute every statement in the SQL editor (or selection) as one script.
  ## Each statement is classified before execution starts so syntax errors do
  ## not leave earlier statements applied. Writes stay in one uncommitted
  ## transaction unless the script contains explicit transaction control.
  if not app.state.isOpen():
    app.window.setSqlStatus("Open a database before executing SQL", true)
    return
  var script = app.window.sqlSelectedText().strip()
  if script.len == 0:
    script = app.window.sqlText().strip()
  if script.len == 0:
    app.window.setSqlStatus("SQL script is empty", true)
    return
  let statements = splitSqlStatements(script)
  if statements.len == 0:
    app.window.setSqlStatus("SQL script is empty", true)
    return

  app.state.settings.error = ""
  app.state.settings.addSqlHistory(script)
  app.window.setSqlHistory(app.state.settings.sqlHistory)
  if app.state.settings.error.len > 0:
    let historyError = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(historyError, "SQL History")

  type PlannedStatement = object
    stmt: string
    readOnly: bool
    manualControl: bool
    vacuum: bool
  var plan: seq[PlannedStatement]
  var needsWrite = false
  var hasManual = false
  var hasVacuum = false
  for stmt in statements:
    let kw = leadingKeyword(stmt)
    let manual = kw in ["BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE"]
    let isVacuum = kw == "VACUUM"
    var isReadOnly = false
    try:
      isReadOnly = app.state.driver.isReadOnlyStatement(stmt)
    except DbError as e:
      app.window.showSqlMessage("SQL error", e.msg, true)
      app.window.setSqlStatus(e.msg, true)
      return
    if manual: hasManual = true
    if isVacuum: hasVacuum = true
    if not isReadOnly and not manual and not isVacuum: needsWrite = true
    plan.add PlannedStatement(stmt: stmt, readOnly: isReadOnly,
                              manualControl: manual, vacuum: isVacuum)

  var startedHere = false
  if needsWrite and not hasManual and not hasVacuum and
     not app.state.driver.inTransaction():
    try:
      app.state.driver.beginTransaction()
      startedHere = true
    except DbError as e:
      app.window.showSqlMessage("SQL error", e.msg, true)
      app.window.setSqlStatus(e.msg, true)
      return

  var lastRowResult: SqlResult
  var hasRowResult = false
  var totalChanges = 0
  var totalMs = 0.0
  var executed = 0
  var wrote = false
  var didVacuum = false
  try:
    for item in plan:
      let res = app.state.driver.query(item.stmt, @[], SqlRowLimit)
      inc executed
      totalMs += res.elapsedMs
      if res.columns.len > 0:
        lastRowResult = res
        hasRowResult = true
      else:
        totalChanges += res.changes
      if not item.readOnly and not item.manualControl and not item.vacuum:
        wrote = true
      if item.vacuum: didVacuum = true
  except DbError as e:
    var message = "Statement " & $(executed + 1) & ": " & e.msg
    if startedHere and app.state.driver.inTransaction():
      try:
        app.state.driver.rollbackTransaction()
      except DbError as rollbackError:
        message.add "\nRollback also failed: " & rollbackError.msg
    app.window.showSqlMessage("SQL error", message, true)
    app.window.setSqlStatus("Error", true)
    app.updateStatus()
    return

  if not hasRowResult:
    lastRowResult = SqlResult(columns: @[], rows: @[], elapsedMs: totalMs,
                              changes: totalChanges)
  let prefix = $executed & (if executed == 1: " statement · " else: " statements · ")
  app.presentSqlResult(lastRowResult, prefix, "Script completed")

  if wrote or didVacuum or hasManual:
    if hasManual and not hasRowResult:
      app.window.showSqlEmpty("Script executed",
        "The script completed. Results will refresh on the next query.")
    app.refreshSchema()
    if didVacuum:
      app.reloadBrowseWindow()
  app.updateStatus()

proc cancelSql*(app: TaboraApp) =
  ## Request cancellation of the currently executing SQLite statement.
  if app.state.isOpen():
    app.state.driver.interrupt()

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
    "Create an index on existing columns. Set Unique to yes for a UNIQUE index.",
    @[
      FormField(label: "Index name", placeholder: "idx_table_column"),
      FormField(label: "Table", placeholder: "table_name"),
      FormField(label: "Columns", placeholder: "column_a, column_b"),
      FormField(label: "Unique", value: "no", hint: "yes or no")
    ],
    proc(values: seq[string]) =
      let name = if values.len > 0: values[0].strip() else: ""
      let tableName = if values.len > 1: values[1].strip() else: ""
      let columnList = if values.len > 2: values[2].strip() else: ""
      let uniqueText = if values.len > 3: values[3].strip().toLowerAscii() else: "no"
      if name.len == 0 or tableName.len == 0 or columnList.len == 0:
        app.window.showError("Index name, table and at least one column are required.", "Create Index")
        return
      if uniqueText notin ["yes", "no", "true", "false", "1", "0"]:
        app.window.showError("Unique must be yes or no.", "Create Index")
        return
      let unique = uniqueText in ["yes", "true", "1"]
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
      let uniqueSql = if unique: "UNIQUE " else: ""
      let sql = "CREATE " & uniqueSql & "INDEX " & quoteIdent(name) & " ON " &
                quoteIdent(tableName) & " (" & cols.join(", ") & ")"
      let indexAction = proc() = discard app.state.driver.execute(sql)
      let afterIndex = proc() = app.refreshSchema()
      app.performWrite(indexAction, afterIndex))

proc normalizeTableName(app: TaboraApp, tableName: string): string =
  result = tableName.strip()
  if result.len == 0: result = app.state.currentTable

proc addColumn*(app: TaboraApp, tableName, columnName, declaredType: string,
                notNull = false, defaultValue = ""): bool =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Add Column")
    return false
  let table = app.state.schema.schemaTable(normalizeTableName(app, tableName))
  if table.name.len == 0 or table.isView:
    app.window.showError("Select a table first.", "Add Column")
    return false
  let colName = columnName.strip()
  if colName.len == 0:
    app.window.showError("Column name is required.", "Add Column")
    return false
  for existing in table.columns:
    if existing.name.toLowerAscii() == colName.toLowerAscii():
      app.window.showError("Column '" & colName & "' already exists.", "Add Column")
      return false
  var sql = "ALTER TABLE " & quoteIdent(table.name) & " ADD COLUMN " & quoteIdent(colName)
  let decl = declaredType.strip()
  if decl.len > 0: sql.add " " & decl
  if notNull:
    sql.add " NOT NULL"
  let defaultExpr = defaultValue.strip()
  if defaultExpr.len > 0: sql.add " DEFAULT " & defaultExpr
  var succeeded = false
  app.performWrite(proc() = discard app.state.driver.execute(sql), proc() =
    succeeded = true
    app.refreshSchema())
  succeeded

proc renameColumn*(app: TaboraApp, tableName, oldName, newName: string): bool =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Rename Column")
    return false
  let table = app.state.schema.schemaTable(normalizeTableName(app, tableName))
  if table.name.len == 0 or table.isView:
    app.window.showError("Select a table first.", "Rename Column")
    return false
  let oldCol = oldName.strip()
  let newCol = newName.strip()
  if oldCol.len == 0 or newCol.len == 0:
    app.window.showError("Current and new column names are required.", "Rename Column")
    return false
  if oldCol == newCol: return true
  var found = false
  for existing in table.columns:
    if existing.name == oldCol: found = true
    if existing.name.toLowerAscii() == newCol.toLowerAscii():
      app.window.showError("Column '" & newCol & "' already exists.", "Rename Column")
      return false
  if not found:
    app.window.showError("Unknown column: " & oldCol, "Rename Column")
    return false
  let sql = "ALTER TABLE " & quoteIdent(table.name) & " RENAME COLUMN " &
            quoteIdent(oldCol) & " TO " & quoteIdent(newCol)
  var succeeded = false
  app.performWrite(proc() = discard app.state.driver.execute(sql), proc() =
    succeeded = true
    app.refreshSchema())
  succeeded

proc dropColumn*(app: TaboraApp, tableName, columnName: string): bool =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Drop Column")
    return false
  let table = app.state.schema.schemaTable(normalizeTableName(app, tableName))
  if table.name.len == 0 or table.isView:
    app.window.showError("Select a table first.", "Drop Column")
    return false
  let colName = columnName.strip()
  var found = false
  for existing in table.columns:
    if existing.name == colName: found = true
  if colName.len == 0 or not found:
    app.window.showError("Unknown column: " & colName, "Drop Column")
    return false
  let sql = "ALTER TABLE " & quoteIdent(table.name) & " DROP COLUMN " & quoteIdent(colName)
  var succeeded = false
  app.performWrite(proc() = discard app.state.driver.execute(sql), proc() =
    succeeded = true
    app.refreshSchema())
  succeeded

proc editColumnsDialog(app: TaboraApp, operation, tableName: string) =
  if not app.state.isOpen(): return
  let table = app.state.schema.schemaTable(normalizeTableName(app, tableName))
  if table.name.len == 0:
    app.window.showError("Select a table first.", "Table Columns")
    return
  if table.isView:
    app.window.showError("Views cannot be altered; edit the view SQL instead.", "Table Columns")
    return
  case operation
  of "add":
    discard showFormDialog("Add Column — " & table.name,
      "Add a column with ALTER TABLE ADD COLUMN. The change stays uncommitted until Save Changes.",
      @[
        FormField(label: "Table", value: table.name),
        FormField(label: "Column name", placeholder: "new_column"),
        FormField(label: "Declared type", value: "TEXT",
                  hint: "For example TEXT, INTEGER, REAL or BLOB"),
        FormField(label: "NOT NULL", value: "no", hint: "yes or no"),
        FormField(label: "Default value", placeholder: "SQL expression, e.g. 0 or 'text'")
      ],
      proc(values: seq[string]) =
        let tableField = if values.len > 0: values[0].strip() else: table.name
        let name = if values.len > 1: values[1].strip() else: ""
        let decl = if values.len > 2: values[2].strip() else: ""
        let nnText = if values.len > 3: values[3].strip().toLowerAscii() else: "no"
        let defaultExpr = if values.len > 4: values[4].strip() else: ""
        if nnText notin ["yes", "no", "true", "false", "1", "0"]:
          app.window.showError("NOT NULL must be yes or no.", "Add Column")
          return
        discard app.addColumn(tableField, name, decl, nnText in ["yes", "true", "1"], defaultExpr))
  of "rename":
    discard showFormDialog("Rename Column — " & table.name,
      "Rename a column with ALTER TABLE RENAME COLUMN.",
      @[
        FormField(label: "Table", value: table.name),
        FormField(label: "Current column", placeholder: "old_name"),
        FormField(label: "New column name", placeholder: "new_name")
      ],
      proc(values: seq[string]) =
        let tableField = if values.len > 0: values[0].strip() else: table.name
        let oldName = if values.len > 1: values[1].strip() else: ""
        let newName = if values.len > 2: values[2].strip() else: ""
        discard app.renameColumn(tableField, oldName, newName))
  of "drop":
    discard showFormDialog("Drop Column — " & table.name,
      "Drop a column with ALTER TABLE DROP COLUMN. SQLite rejects dropping indexed or key columns.",
      @[
        FormField(label: "Table", value: table.name),
        FormField(label: "Column", placeholder: "column_name")
      ],
      proc(values: seq[string]) =
        let tableField = if values.len > 0: values[0].strip() else: table.name
        let colName = if values.len > 1: values[1].strip() else: ""
        app.window.confirm("Drop column '" & colName & "' from '" & tableField & "'? This cannot be undone after Save Changes.",
          "Drop Column", proc() =
            discard app.dropColumn(tableField, colName)))
  else:
    discard

proc schemaObjectSql(app: TaboraApp, kind, name: string): string =
  if not app.state.isOpen(): return ""
  case kind
  of "table", "view":
    result = app.state.schema.schemaTable(name).sql
  of "index":
    for idx in app.state.schema.indexes:
      if idx.name == name: return idx.sql
  of "trigger":
    for trg in app.state.schema.triggers:
      if trg.name == name: return trg.sql
  else: discard

proc kindLabel(kind: string): string =
  case kind
  of "table": result = "Table"
  of "view": result = "View"
  of "index": result = "Index"
  of "trigger": result = "Trigger"
  else: result = kind

proc copySchemaSql*(app: TaboraApp, kind, name: string) =
  let sql = app.schemaObjectSql(kind, name)
  if sql.len == 0:
    app.window.showError("No CREATE SQL is available for this " & kind & ".", "Copy CREATE SQL")
    return
  setClipboard(sql)

proc editSchemaObject*(app: TaboraApp, kind, name: string) =
  if not app.state.isOpen(): return
  if kind == "table":
    discard showFormDialog("Rename Table",
      "Rename the table and update references through SQLite ALTER TABLE. Save Changes commits it.",
      @[FormField(label: "New table name", value: name)],
      proc(values: seq[string]) =
        let newName = if values.len > 0: values[0].strip() else: ""
        if newName.len == 0:
          app.window.showError("Table name is required.", "Rename Table")
          return
        if newName == name: return
        if app.state.schema.schemaTable(newName).name.len > 0:
          app.window.showError("An object named '" & newName & "' already exists.", "Rename Table")
          return
        let wasCurrent = app.state.currentTable == name
        let renameAction = proc() =
          discard app.state.driver.execute(
            "ALTER TABLE " & quoteIdent(name) & " RENAME TO " & quoteIdent(newName))
        let afterRename = proc() =
          if wasCurrent: app.state.currentTable = newName
          app.refreshSchema()
          if wasCurrent: app.selectTable(newName, false)
        app.performWrite(renameAction, afterRename))
    return

  let sql = app.schemaObjectSql(kind, name)
  if sql.len == 0:
    app.window.showError("No CREATE SQL is available for this " & kind & ".", "Edit " & kindLabel(kind))
    return

  var dropSql = ""
  case kind
  of "view": dropSql = "DROP VIEW " & quoteIdent(name)
  of "index": dropSql = "DROP INDEX " & quoteIdent(name)
  of "trigger": dropSql = "DROP TRIGGER " & quoteIdent(name)
  else:
    app.window.showError("Editing this schema object is not supported.", "Edit Schema")
    return

  discard showFormDialog("Edit " & kindLabel(kind) & " — " & name,
    "Saving drops and recreates the " & kind & " inside one savepoint. The change stays uncommitted until Save Changes.",
    @[FormField(label: "CREATE SQL", value: sql, multiline: true)],
    proc(values: seq[string]) =
      let newSql = if values.len > 0: values[0].strip() else: ""
      if newSql.len == 0:
        app.window.showError("CREATE SQL is required.", "Edit " & kindLabel(kind))
        return
      let editAction = proc() =
        discard app.state.driver.execute(dropSql)
        discard app.state.driver.execute(newSql)
      let afterEdit = proc() = app.refreshSchema()
      app.performWrite(editAction, afterEdit))

proc dropSchemaObject*(app: TaboraApp, kind, name: string) =
  if not app.state.isOpen(): return
  if kind notin ["table", "view", "index", "trigger"]: return
  let question = "Drop " & kind & " '" & name & "'? Existing rows and dependent objects may be removed. This change stays uncommitted until Save Changes."
  app.window.confirm(question, "Drop " & kindLabel(kind), proc() =
    let sql = "DROP " & kind.toUpperAscii() & " " & quoteIdent(name)
    let dropAction = proc() = discard app.state.driver.execute(sql)
    let afterDrop = proc() = app.refreshSchema()
    app.performWrite(dropAction, afterDrop))

proc createTrigger(app: TaboraApp) =
  if not app.state.isOpen(): return
  discard showFormDialog("Create Trigger",
    "Compose CREATE TRIGGER from the timing, event, table and body below. Body contains the SQL statements between BEGIN and END.",
    @[
      FormField(label: "Trigger name", placeholder: "trg_table_event"),
      FormField(label: "Table or view", placeholder: "table_name"),
      FormField(label: "Timing", value: "AFTER", hint: "BEFORE, AFTER or INSTEAD OF"),
      FormField(label: "Event", value: "INSERT", hint: "INSERT, UPDATE or DELETE"),
      FormField(label: "Body (statements)", multiline: true,
                hint: "Example: UPDATE counters SET n = n + 1 WHERE id = NEW.id;")
    ],
    proc(values: seq[string]) =
      let name = if values.len > 0: values[0].strip() else: ""
      let tableName = if values.len > 1: values[1].strip() else: ""
      let timing = if values.len > 2: values[2].strip().toUpperAscii() else: ""
      let event = if values.len > 3: values[3].strip().toUpperAscii() else: ""
      let body = if values.len > 4: values[4].strip() else: ""
      if name.len == 0 or tableName.len == 0 or body.len == 0:
        app.window.showError("Trigger name, table and body are required.", "Create Trigger")
        return
      if timing notin ["BEFORE", "AFTER", "INSTEAD OF"]:
        app.window.showError("Timing must be BEFORE, AFTER or INSTEAD OF.", "Create Trigger")
        return
      if event notin ["INSERT", "UPDATE", "DELETE"]:
        app.window.showError("Event must be INSERT, UPDATE or DELETE.", "Create Trigger")
        return
      if app.state.schema.schemaTable(tableName).name.len == 0:
        app.window.showError("Unknown table or view: " & tableName, "Create Trigger")
        return
      var cleanBody = body.strip()
      if not cleanBody.endsWith(";"): cleanBody.add ";"
      let sql = "CREATE TRIGGER " & quoteIdent(name) & " " & timing & " " & event &
                " ON " & quoteIdent(tableName) & " BEGIN\n" & cleanBody & "\nEND"
      let triggerAction = proc() = discard app.state.driver.execute(sql)
      let afterTrigger = proc() = app.refreshSchema()
      app.performWrite(triggerAction, afterTrigger))

proc fetchAllRows(db: DatabaseDriver, table: TableInfo,
                  onRow: proc(row: seq[DbValue])) =
  const ChunkSize = 1000
  var page = 0
  while true:
    let part = fetchPage(db, table, page, ChunkSize, "", countTotal = false)
    if part.rows.len == 0: break
    for row in part.rows: onRow(row)
    if part.rows.len < ChunkSize: break
    inc page

proc csvCellValue(value: DbValue): string =
  case value.kind
  of dbNull: result = ""
  of dbInteger: result = $value.intVal
  of dbFloat: result = $value.floatVal
  of dbText: result = value.textVal
  of dbBlob:
    const Hex = "0123456789ABCDEF"
    result = "X'"
    for b in value.blobVal:
      result.add Hex[int(b shr 4)]
      result.add Hex[int(b and 0x0F)]
    result.add "'"

proc exportCsv*(app: TaboraApp, path: string,
               options = CsvExportOptions(), tableName = ""): bool =
  ## Export a table or view to CSV. Defaults: current table, comma, header, UTF-8.
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Export CSV")
    return false
  let name = if tableName.strip().len > 0: tableName.strip() else: app.state.currentTable
  let table = app.state.schema.schemaTable(name)
  if name.len == 0 or table.name.len == 0:
    app.window.showError("Select a table or view first.", "Export CSV")
    return false
  if normalizeCsvEncoding(options.encoding).len == 0:
    app.window.showError("Unsupported CSV encoding: " & options.encoding, "Export CSV")
    return false
  var file: File
  if not open(file, path, fmWrite):
    app.window.showError("Could not open file for writing: " & path, "Export CSV")
    return false
  try:
    if options.includeHeader:
      var columns: seq[string]
      for col in table.columns: columns.add col.name
      file.write(encodeCsvText(formatCsvRow(columns, options.delimiter) & "\n",
                               options.encoding))
    app.state.driver.fetchAllRows(table, proc(row: seq[DbValue]) =
      var cells: seq[string]
      for value in row: cells.add csvCellValue(value)
      file.write(encodeCsvText(formatCsvRow(cells, options.delimiter) & "\n",
                               options.encoding)))
    true
  except IOError as e:
    app.window.showError("Could not write CSV: " & e.msg, "Export CSV")
    false
  except DbError as e:
    app.window.showError(e.msg, "Export CSV")
    false
  finally:
    file.close()

proc resolveDumpTables(app: TaboraApp, options: SqlExportOptions):
    (seq[TableInfo], string) =
  if options.tables.len == 0:
    return (app.state.schema.tables, "")
  var selected: seq[TableInfo]
  for raw in options.tables:
    let name = raw.strip()
    if name.len == 0: continue
    var found = false
    for t in app.state.schema.tables:
      if t.name == name:
        found = true
        var already = false
        for existing in selected:
          if existing.name == t.name: already = true
        if not already: selected.add t
        break
    if not found:
      return (@[], "Unknown table for SQL export: " & name)
  (selected, "")

proc exportSqlDump*(app: TaboraApp, path: string,
                    options = SqlExportOptions()): bool =
  ## Export schema and/or table data as a SQL script.
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Export SQL")
    return false
  let (tables, tableError) = resolveDumpTables(app, options)
  if tableError.len > 0:
    app.window.showError(tableError, "Export SQL")
    return false
  let selective = options.tables.len > 0
  var selectedNames: seq[string]
  for t in tables: selectedNames.add t.name
  var file: File
  if not open(file, path, fmWrite):
    app.window.showError("Could not open file for writing: " & path, "Export SQL")
    return false
  try:
    file.write("-- Tabora SQL dump\n")
    file.write("PRAGMA foreign_keys=OFF;\n")
    file.write("BEGIN TRANSACTION;\n")
    if options.mode != sdmDataOnly:
      for table in tables:
        let createSql = terminatedSql(table.sql)
        if createSql.len > 0: file.write(createSql & "\n")
    if options.mode != sdmSchemaOnly:
      for table in tables:
        if table.columns.len == 0: continue
        var names: seq[string]
        var indices: seq[int]
        for i, col in table.columns:
          if col.generated: continue
          names.add quoteIdent(col.name)
          indices.add i
        if indices.len == 0: continue
        let prefix = "INSERT INTO " & quoteIdent(table.name) & " (" &
                     names.join(", ") & ") VALUES ("
        app.state.driver.fetchAllRows(table, proc(row: seq[DbValue]) =
          var values: seq[string]
          for i in indices:
            values.add sqlLiteral(row[i])
          file.write(prefix & values.join(", ") & ");\n"))
    if options.mode != sdmDataOnly:
      if not selective:
        for view in app.state.schema.views:
          let sql = terminatedSql(view.sql)
          if sql.len > 0: file.write(sql & "\n")
      for idx in app.state.schema.indexes:
        if selective and idx.tableName notin selectedNames: continue
        let sql = terminatedSql(idx.sql)
        if sql.len > 0: file.write(sql & "\n")
      for trg in app.state.schema.triggers:
        if selective and trg.tableName notin selectedNames: continue
        let sql = terminatedSql(trg.sql)
        if sql.len > 0: file.write(sql & "\n")
    file.write("COMMIT;\n")
    true
  except IOError as e:
    app.window.showError("Could not write SQL dump: " & e.msg, "Export SQL")
    false
  except DbError as e:
    app.window.showError(e.msg, "Export SQL")
    false
  finally:
    file.close()

proc csvDbValue(cell: string, kind: CsvColumnType): DbValue =
  if kind == cctText:
    return dbText(cell)
  let trimmed = cell.strip()
  if trimmed.len == 0:
    return dbNullValue()
  case kind
  of cctInteger:
    try:
      return dbInt(int64(parseBiggestInt(trimmed)))
    except ValueError:
      return dbText(cell)
  of cctReal:
    try:
      return dbFloat(parseFloat(trimmed))
    except ValueError:
      return dbText(cell)
  of cctText:
    return dbText(cell)

type
  CsvImportPlan = object
    columns: seq[string]
    types: seq[CsvColumnType]
    sourceIndices: seq[int]
    rows: seq[seq[string]]
    dataStart: int
    createSql: string
    insertSql: string

proc buildCsvImportPlan(csvText, tableName: string, options: CsvImportOptions,
                        plan: var CsvImportPlan): string =
  let enc = normalizeCsvEncoding(options.encoding)
  if enc.len == 0:
    return "Unsupported CSV encoding: " & options.encoding
  let text = decodeCsvBytes(csvText, options.encoding)
  var rows: seq[seq[string]]
  try:
    rows = parseCsv(text, options.delimiter)
  except ValueError as e:
    return "Invalid CSV: " & e.msg
  if rows.len == 0:
    return "CSV file is empty."

  var columns: seq[string]
  var dataStart = 1
  if options.hasHeader:
    for raw in rows[0]:
      let col = raw.strip()
      if col.len == 0:
        return "CSV header contains an empty column name."
      for existing in columns:
        if existing.toLowerAscii() == col.toLowerAscii():
          return "CSV header contains duplicate column '" & col & "'."
      columns.add col
  else:
    dataStart = 0
    var maxColumns = 0
    for row in rows:
      if row.len > maxColumns: maxColumns = row.len
    if maxColumns == 0:
      return "CSV header contains no columns."
    for i in 1 .. maxColumns:
      columns.add "column" & $i
  if columns.len == 0:
    return "CSV header contains no columns."

  var sourceTypes: seq[CsvColumnType]
  for c in 0 ..< columns.len:
    if options.inferTypes:
      sourceTypes.add inferCsvColumnType(rows, c, dataStart)
    else:
      sourceTypes.add cctText
  let mapped = resolveCsvMapping(options.mapping, columns, sourceTypes)
  if mapped.error.len > 0:
    return mapped.error
  if mapped.columns.len == 0:
    return "Column mapping skipped every CSV column."

  var defs: seq[string]
  var colNames: seq[string]
  var marks: seq[string]
  for c, col in mapped.columns:
    defs.add quoteIdent(col) & " " & $mapped.types[c]
    colNames.add quoteIdent(col)
    marks.add "?"
  plan.columns = mapped.columns
  plan.types = mapped.types
  plan.sourceIndices = mapped.sourceIndices
  plan.rows = rows
  plan.dataStart = dataStart
  plan.createSql = "CREATE TABLE " & quoteIdent(tableName) & " (" & defs.join(", ") & ")"
  plan.insertSql = "INSERT INTO " & quoteIdent(tableName) & " (" &
                   colNames.join(", ") & ") VALUES (" & marks.join(", ") & ")"
  ""

proc importCsvText*(app: TaboraApp, csvText, tableName: string,
                    options = CsvImportOptions()): bool =
  ## Create a new table from CSV text. By default the first row is the header,
  ## column types are inferred (INTEGER/REAL/TEXT), and rows are inserted with
  ## bound parameters. Empty text cells stay empty strings for TEXT columns and
  ## become NULL for inferred numeric columns.
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Import CSV")
    return false
  let name = tableName.strip()
  if name.len == 0:
    app.window.showError("Table name is required.", "Import CSV")
    return false
  for existing in app.state.tableNames():
    if existing.toLowerAscii() == name.toLowerAscii():
      app.window.showError("A table or view named '" & name & "' already exists.", "Import CSV")
      return false
  var plan: CsvImportPlan
  let planError = buildCsvImportPlan(csvText, name, options, plan)
  if planError.len > 0:
    app.window.showError(planError, "Import CSV")
    return false

  var inserted = false
  let importAction = proc() =
    discard app.state.driver.execute(plan.createSql)
    for i in plan.dataStart ..< plan.rows.len:
      var values: seq[DbValue]
      for c in 0 ..< plan.columns.len:
        let src = plan.sourceIndices[c]
        let cell = if src < plan.rows[i].len: plan.rows[i][src] else: ""
        values.add csvDbValue(cell, plan.types[c])
      discard app.state.driver.execute(plan.insertSql, values)
  let afterImport = proc() =
    inserted = true
    app.refreshSchema()
    app.selectTable(name, true)
  app.performWrite(importAction, afterImport)
  inserted

proc importSqlText*(app: TaboraApp, sql: string): bool =
  ## Execute a SQL script (for example a Tabora SQL dump) inside the regular
  ## uncommitted transaction. Transaction-control statements from the script
  ## are skipped; Tabora keeps Save Changes/Revert Changes in control.
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Import SQL")
    return false
  let statements = splitSqlStatements(sql)
  if statements.len == 0:
    app.window.showError("SQL file contains no statements.", "Import SQL")
    return false
  var imported = false
  let importAction = proc() =
    if app.state.driver.capabilities.supportsDeferForeignKeys:
      discard app.state.driver.execute("PRAGMA defer_foreign_keys = ON")
    for stmt in statements:
      let kw = leadingKeyword(stmt)
      if kw in ["BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE"]:
        continue
      discard app.state.driver.execute(stmt)
  let afterImport = proc() =
    imported = true
    app.refreshSchema()
  app.performWrite(importAction, afterImport)
  imported

const
  IoSliceMs = 12.0
  CsvImportChunkRows = 200
  SqlImportChunkStatements = 20
  ExportChunkRows = 1000

proc beginImportTask(app: TaboraApp, startedHere: var bool): string =
  let driver = app.state.driver
  try:
    if not driver.inTransaction():
      driver.beginTransaction()
      startedHere = true
    if driver.capabilities.supportsSavepoints:
      discard driver.execute("SAVEPOINT tabora_import")
    result = ""
  except DbError as e:
    result = e.msg
    if startedHere and driver.inTransaction():
      try:
        driver.rollbackTransaction()
      except DbError as rollbackError:
        result.add "\nRollback also failed: " & rollbackError.msg

proc abortImportTask(app: TaboraApp, startedHere: bool, message: string): string =
  result = message
  let driver = app.state.driver
  if driver.isOpen() and driver.inTransaction():
    if driver.capabilities.supportsSavepoints:
      try:
        discard driver.execute("ROLLBACK TO tabora_import")
        discard driver.execute("RELEASE tabora_import")
      except DbError as e:
        if result.len > 0:
          result.add "\nSavepoint rollback also failed: " & e.msg
    else:
      # No savepoint support: the entire uncommitted transaction is rolled back.
      discard
  if driver.isOpen() and (startedHere or not driver.capabilities.supportsSavepoints) and
     driver.inTransaction():
    try:
      driver.rollbackTransaction()
    except DbError as e:
      if result.len > 0:
        result.add "\nRollback also failed: " & e.msg

proc releaseImportTask(app: TaboraApp, startedHere: bool): string =
  if not app.state.driver.capabilities.supportsSavepoints:
    return ""
  try:
    discard app.state.driver.execute("RELEASE tabora_import")
    result = ""
  except DbError as e:
    result = abortImportTask(app, startedHere, e.msg)

proc tempPathFor(path: string): string = path & ".tabora-tmp"

proc removeTempFile(path: string) =
  if fileExists(path):
    try:
      removeFile(path)
    except OSError:
      discard

proc finalizeTempFile(tempPath, path: string): string =
  try:
    if fileExists(path): removeFile(path)
    moveFile(tempPath, path)
    result = ""
  except OSError as e:
    result = "Could not finalize " & path & ": " & e.msg

proc dumpDataColumns(table: TableInfo): (seq[string], seq[int]) =
  var names: seq[string]
  var indices: seq[int]
  for i, col in table.columns:
    if col.generated: continue
    names.add quoteIdent(col.name)
    indices.add i
  (names, indices)

type
  CsvImportJob = ref object
    app: TaboraApp
    tableName: string
    plan: CsvImportPlan
    rowIndex: int
    inserted: int
    startedHere: bool
    done: bool
    cancelled: bool
    dialog: ProgressDialog

  SqlImportJob = ref object
    app: TaboraApp
    statements: seq[string]
    nextIndex: int
    executed: int
    startedHere: bool
    done: bool
    cancelled: bool
    dialog: ProgressDialog

  CsvExportJob = ref object
    app: TaboraApp
    table: TableInfo
    options: CsvExportOptions
    path, tempPath: string
    file: File
    fileOpen: bool
    totalRows: int64
    rowsWritten: int64
    page: int
    done: bool
    cancelled: bool
    dialog: ProgressDialog

  SqlExportJob = ref object
    app: TaboraApp
    options: SqlExportOptions
    path, tempPath: string
    file: File
    fileOpen: bool
    tables: seq[TableInfo]
    tableIndex: int
    page: int
    totalRows: int64
    rowsWritten: int64
    done: bool
    cancelled: bool
    dialog: ProgressDialog

proc finishCsvImportJob(job: CsvImportJob, cancelled: bool, errorMsg = "") =
  let app = job.app
  if cancelled or errorMsg.len > 0:
    let base = if cancelled: "Import cancelled; no rows were added." else: errorMsg
    let detail = abortImportTask(app, job.startedHere, base)
    closeProgressDialog(job.dialog)
    if cancelled: app.window.showInfo(detail, "Import CSV")
    else: app.window.showError(detail, "Import CSV")
    app.updateStatus()
    return
  let releaseError = releaseImportTask(app, job.startedHere)
  if releaseError.len > 0:
    closeProgressDialog(job.dialog)
    app.window.showError(releaseError, "Import CSV")
    app.updateStatus()
    return
  closeProgressDialog(job.dialog)
  app.refreshSchema()
  app.selectTable(job.tableName, true)
  app.window.showInfo("Imported " & $job.inserted & " rows into '" & job.tableName & "'.",
                      "Import CSV")
  app.updateStatus()

proc stepCsvImportJob(job: CsvImportJob) =
  if job.done: return
  let app = job.app
  if job.cancelled:
    job.done = true
    finishCsvImportJob(job, cancelled = true)
    return
  let started = epochTime()
  var chunk = 0
  try:
    while job.rowIndex < job.plan.rows.len:
      let row = job.plan.rows[job.rowIndex]
      var values: seq[DbValue]
      for c in 0 ..< job.plan.columns.len:
        let src = job.plan.sourceIndices[c]
        let cell = if src < row.len: row[src] else: ""
        values.add csvDbValue(cell, job.plan.types[c])
      discard app.state.driver.execute(job.plan.insertSql, values)
      inc job.rowIndex
      inc job.inserted
      inc chunk
      if chunk >= CsvImportChunkRows or
         (epochTime() - started) * 1000.0 >= IoSliceMs:
        break
  except DbError as e:
    job.done = true
    finishCsvImportJob(job, cancelled = false, errorMsg = e.msg)
    return
  let total = max(1, job.plan.rows.len - job.plan.dataStart)
  let processed = max(0, job.rowIndex - job.plan.dataStart)
  let percent =
    if job.plan.rows.len <= job.plan.dataStart: 100.0
    else: min(100.0, 100.0 * float(processed) / float(total))
  updateProgress(job.dialog, percent, "Imported " & $processed & " of " & $total & " rows")
  if job.rowIndex >= job.plan.rows.len:
    job.done = true
    finishCsvImportJob(job, cancelled = false)
  else:
    let self = job
    callLater(proc() = stepCsvImportJob(self))

proc startCsvImportJob(app: TaboraApp, csvText, tableName: string,
                       options: CsvImportOptions) =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Import CSV")
    return
  let name = tableName.strip()
  if name.len == 0:
    app.window.showError("Table name is required.", "Import CSV")
    return
  for existing in app.state.tableNames():
    if existing.toLowerAscii() == name.toLowerAscii():
      app.window.showError("A table or view named '" & name & "' already exists.", "Import CSV")
      return
  var plan: CsvImportPlan
  let planError = buildCsvImportPlan(csvText, name, options, plan)
  if planError.len > 0:
    app.window.showError(planError, "Import CSV")
    return
  var startedHere = false
  let beginError = beginImportTask(app, startedHere)
  if beginError.len > 0:
    app.window.showError(beginError, "Import CSV")
    return
  try:
    discard app.state.driver.execute(plan.createSql)
  except DbError as e:
    let detail = abortImportTask(app, startedHere, e.msg)
    app.window.showError(detail, "Import CSV")
    app.updateStatus()
    return
  let job = CsvImportJob(app: app, tableName: name, plan: plan,
                         rowIndex: plan.dataStart, startedHere: startedHere)
  let self = job
  job.dialog = showProgressDialog("Import CSV",
    "Importing CSV data into '" & name & "'",
    proc() = self.cancelled = true)
  stepCsvImportJob(job)

proc finishSqlImportJob(job: SqlImportJob, cancelled: bool, errorMsg = "") =
  let app = job.app
  if cancelled or errorMsg.len > 0:
    let base = if cancelled: "Import cancelled; no changes were applied." else: errorMsg
    let detail = abortImportTask(app, job.startedHere, base)
    closeProgressDialog(job.dialog)
    if cancelled: app.window.showInfo(detail, "Import SQL")
    else: app.window.showError(detail, "Import SQL")
    app.updateStatus()
    return
  let releaseError = releaseImportTask(app, job.startedHere)
  if releaseError.len > 0:
    closeProgressDialog(job.dialog)
    app.window.showError(releaseError, "Import SQL")
    app.updateStatus()
    return
  closeProgressDialog(job.dialog)
  app.refreshSchema()
  app.window.showInfo("SQL script imported (" & $job.executed &
    (if job.executed == 1: " statement" else: " statements") &
    ") into the open transaction. Use Save Changes to commit.", "Import SQL")
  app.updateStatus()

proc stepSqlImportJob(job: SqlImportJob) =
  if job.done: return
  let app = job.app
  if job.cancelled:
    job.done = true
    finishSqlImportJob(job, cancelled = true)
    return
  let started = epochTime()
  var chunk = 0
  try:
    while job.nextIndex < job.statements.len:
      let stmt = job.statements[job.nextIndex]
      inc job.nextIndex
      let kw = leadingKeyword(stmt)
      if kw notin ["BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE"]:
        discard app.state.driver.execute(stmt)
        inc job.executed
      inc chunk
      if chunk >= SqlImportChunkStatements or
         (epochTime() - started) * 1000.0 >= IoSliceMs:
        break
  except DbError as e:
    job.done = true
    finishSqlImportJob(job, cancelled = false,
      errorMsg = "Statement " & $job.nextIndex & ": " & e.msg)
    return
  let total = max(1, job.statements.len)
  let percent = min(100.0, 100.0 * float(job.nextIndex) / float(total))
  updateProgress(job.dialog, percent,
    "Executed " & $job.nextIndex & " of " & $job.statements.len & " statements")
  if job.nextIndex >= job.statements.len:
    job.done = true
    finishSqlImportJob(job, cancelled = false)
  else:
    let self = job
    callLater(proc() = stepSqlImportJob(self))

proc startSqlImportJob(app: TaboraApp, sql: string) =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Import SQL")
    return
  let statements = splitSqlStatements(sql)
  if statements.len == 0:
    app.window.showError("SQL file contains no statements.", "Import SQL")
    return
  var startedHere = false
  let beginError = beginImportTask(app, startedHere)
  if beginError.len > 0:
    app.window.showError(beginError, "Import SQL")
    return
  if app.state.driver.capabilities.supportsDeferForeignKeys:
    try:
      discard app.state.driver.execute("PRAGMA defer_foreign_keys = ON")
    except DbError as e:
      let detail = abortImportTask(app, startedHere, e.msg)
      app.window.showError(detail, "Import SQL")
      app.updateStatus()
      return
  let job = SqlImportJob(app: app, statements: statements, startedHere: startedHere)
  let self = job
  job.dialog = showProgressDialog("Import SQL",
    "Importing SQL script into the open transaction",
    proc() = self.cancelled = true)
  stepSqlImportJob(job)

proc cleanupCsvExport(job: CsvExportJob, removeTemp: bool) =
  if job.fileOpen:
    try:
      job.file.close()
    except IOError:
      discard
    job.fileOpen = false
  if removeTemp: removeTempFile(job.tempPath)

proc finishCsvExportJob(job: CsvExportJob, cancelled: bool, errorMsg = "") =
  let app = job.app
  if cancelled or errorMsg.len > 0:
    cleanupCsvExport(job, removeTemp = true)
    closeProgressDialog(job.dialog)
    if cancelled:
      app.window.showInfo("Export cancelled.", "Export CSV")
    else:
      app.window.showError(errorMsg, "Export CSV")
    return
  cleanupCsvExport(job, removeTemp = false)
  let finalizeError = finalizeTempFile(job.tempPath, job.path)
  closeProgressDialog(job.dialog)
  if finalizeError.len > 0:
    removeTempFile(job.tempPath)
    app.window.showError(finalizeError, "Export CSV")
    return
  app.window.showInfo("Exported " & $job.rowsWritten & " rows to " & job.path, "Export CSV")

proc stepCsvExportJob(job: CsvExportJob) =
  if job.done: return
  let app = job.app
  if job.cancelled:
    job.done = true
    finishCsvExportJob(job, cancelled = true)
    return
  let started = epochTime()
  var finished = false
  var chunk = 0
  try:
    while true:
      let part = fetchPage(app.state.driver, job.table, job.page,
                           ExportChunkRows, "", countTotal = false)
      if part.rows.len == 0:
        finished = true
        break
      for row in part.rows:
        var cells: seq[string]
        for value in row: cells.add csvCellValue(value)
        job.file.write(encodeCsvText(formatCsvRow(cells, job.options.delimiter) & "\n",
                                     job.options.encoding))
        inc job.rowsWritten
        inc chunk
      inc job.page
      if part.rows.len < ExportChunkRows:
        finished = true
        break
      if chunk >= ExportChunkRows or
         (epochTime() - started) * 1000.0 >= IoSliceMs:
        break
  except IOError as e:
    job.done = true
    finishCsvExportJob(job, cancelled = false,
      errorMsg = "Could not write CSV: " & e.msg)
    return
  except DbError as e:
    job.done = true
    finishCsvExportJob(job, cancelled = false, errorMsg = e.msg)
    return
  let percent =
    if finished: 100.0
    elif job.totalRows <= 0: 0.0
    else: min(99.0, 100.0 * float(job.rowsWritten) / float(job.totalRows))
  updateProgress(job.dialog, percent,
    "Exported " & $job.rowsWritten & " of " & $job.totalRows & " rows")
  if finished:
    job.done = true
    finishCsvExportJob(job, cancelled = false)
  else:
    let self = job
    callLater(proc() = stepCsvExportJob(self))

proc startCsvExportJob(app: TaboraApp, path: string,
                       options = CsvExportOptions(), tableName = "") =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Export CSV")
    return
  let name = if tableName.strip().len > 0: tableName.strip() else: app.state.currentTable
  let table = app.state.schema.schemaTable(name)
  if name.len == 0 or table.name.len == 0:
    app.window.showError("Select a table or view first.", "Export CSV")
    return
  if normalizeCsvEncoding(options.encoding).len == 0:
    app.window.showError("Unsupported CSV encoding: " & options.encoding, "Export CSV")
    return
  let tempPath = tempPathFor(path)
  removeTempFile(tempPath)
  var file: File
  if not open(file, tempPath, fmWrite):
    app.window.showError("Could not open file for writing: " & path, "Export CSV")
    return
  var totalRows: int64
  try:
    if options.includeHeader:
      var columns: seq[string]
      for col in table.columns: columns.add col.name
      file.write(encodeCsvText(formatCsvRow(columns, options.delimiter) & "\n",
                               options.encoding))
    totalRows = countRows(app.state.driver, table, "")
  except IOError as e:
    file.close()
    removeTempFile(tempPath)
    app.window.showError("Could not write CSV: " & e.msg, "Export CSV")
    return
  except DbError as e:
    file.close()
    removeTempFile(tempPath)
    app.window.showError(e.msg, "Export CSV")
    return
  let job = CsvExportJob(app: app, table: table, options: options,
                         path: path, tempPath: tempPath,
                         file: file, fileOpen: true, totalRows: totalRows)
  let self = job
  job.dialog = showProgressDialog("Export Table as CSV",
    "Exporting '" & table.name & "' to " & path,
    proc() = self.cancelled = true)
  stepCsvExportJob(job)

proc cleanupSqlExport(job: SqlExportJob, removeTemp: bool) =
  if job.fileOpen:
    try:
      job.file.close()
    except IOError:
      discard
    job.fileOpen = false
  if removeTemp: removeTempFile(job.tempPath)

proc finishSqlExportJob(job: SqlExportJob, cancelled: bool, errorMsg = "") =
  let app = job.app
  if cancelled or errorMsg.len > 0:
    cleanupSqlExport(job, removeTemp = true)
    closeProgressDialog(job.dialog)
    if cancelled:
      app.window.showInfo("Export cancelled.", "Export SQL")
    else:
      app.window.showError(errorMsg, "Export SQL")
    return
  cleanupSqlExport(job, removeTemp = false)
  let finalizeError = finalizeTempFile(job.tempPath, job.path)
  closeProgressDialog(job.dialog)
  if finalizeError.len > 0:
    removeTempFile(job.tempPath)
    app.window.showError(finalizeError, "Export SQL")
    return
  app.window.showInfo("Exported database to " & job.path, "Export SQL")

proc stepSqlExportJob(job: SqlExportJob) =
  if job.done: return
  let app = job.app
  if job.cancelled:
    job.done = true
    finishSqlExportJob(job, cancelled = true)
    return
  let started = epochTime()
  var finished = false
  var chunk = 0
  try:
    while job.tableIndex < job.tables.len:
      let table = job.tables[job.tableIndex]
      let (names, indices) = dumpDataColumns(table)
      let part = fetchPage(app.state.driver, table, job.page,
                           ExportChunkRows, "", countTotal = false)
      if part.rows.len == 0:
        inc job.tableIndex
        job.page = 0
        continue
      let prefix = "INSERT INTO " & quoteIdent(table.name) & " (" &
                   names.join(", ") & ") VALUES ("
      for row in part.rows:
        var values: seq[string]
        for i in indices: values.add sqlLiteral(row[i])
        job.file.write(prefix & values.join(", ") & ");\n")
        inc job.rowsWritten
        inc chunk
      inc job.page
      if part.rows.len < ExportChunkRows:
        inc job.tableIndex
        job.page = 0
      if chunk >= ExportChunkRows or
         (epochTime() - started) * 1000.0 >= IoSliceMs:
        break
    if job.tableIndex >= job.tables.len:
      if job.options.mode != sdmDataOnly:
        let selective = job.options.tables.len > 0
        var selectedNames: seq[string]
        for t in job.tables: selectedNames.add t.name
        if not selective:
          for view in app.state.schema.views:
            let sql = terminatedSql(view.sql)
            if sql.len > 0: job.file.write(sql & "\n")
        for idx in app.state.schema.indexes:
          if selective and idx.tableName notin selectedNames: continue
          let sql = terminatedSql(idx.sql)
          if sql.len > 0: job.file.write(sql & "\n")
        for trg in app.state.schema.triggers:
          if selective and trg.tableName notin selectedNames: continue
          let sql = terminatedSql(trg.sql)
          if sql.len > 0: job.file.write(sql & "\n")
      job.file.write("COMMIT;\n")
      finished = true
  except IOError as e:
    job.done = true
    finishSqlExportJob(job, cancelled = false,
      errorMsg = "Could not write SQL dump: " & e.msg)
    return
  except DbError as e:
    job.done = true
    finishSqlExportJob(job, cancelled = false, errorMsg = e.msg)
    return
  let percent =
    if finished: 100.0
    elif job.totalRows <= 0: 0.0
    else: min(99.0, 100.0 * float(job.rowsWritten) / float(job.totalRows))
  updateProgress(job.dialog, percent,
    "Exported " & $job.rowsWritten & " of " & $job.totalRows & " rows")
  if finished:
    job.done = true
    finishSqlExportJob(job, cancelled = false)
  else:
    let self = job
    callLater(proc() = stepSqlExportJob(self))

proc startSqlExportJob(app: TaboraApp, path: string,
                       options = SqlExportOptions()) =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Export SQL")
    return
  let (selectedTables, tableError) = resolveDumpTables(app, options)
  if tableError.len > 0:
    app.window.showError(tableError, "Export SQL")
    return
  let tempPath = tempPathFor(path)
  removeTempFile(tempPath)
  var file: File
  if not open(file, tempPath, fmWrite):
    app.window.showError("Could not open file for writing: " & path, "Export SQL")
    return
  var tables: seq[TableInfo]
  var totalRows: int64
  try:
    file.write("-- Tabora SQL dump\n")
    file.write("PRAGMA foreign_keys=OFF;\n")
    file.write("BEGIN TRANSACTION;\n")
    if options.mode != sdmDataOnly:
      for table in selectedTables:
        let createSql = terminatedSql(table.sql)
        if createSql.len > 0: file.write(createSql & "\n")
    if options.mode != sdmSchemaOnly:
      for table in selectedTables:
        let (_, indices) = dumpDataColumns(table)
        if indices.len == 0: continue
        tables.add table
        totalRows += countRows(app.state.driver, table, "")
  except IOError as e:
    file.close()
    removeTempFile(tempPath)
    app.window.showError("Could not write SQL dump: " & e.msg, "Export SQL")
    return
  except DbError as e:
    file.close()
    removeTempFile(tempPath)
    app.window.showError(e.msg, "Export SQL")
    return
  let job = SqlExportJob(app: app, options: options, path: path,
                         tempPath: tempPath, file: file, fileOpen: true,
                         tables: tables, totalRows: totalRows)
  let self = job
  job.dialog = showProgressDialog("Export Database as SQL",
    "Exporting database schema and data to " & path,
    proc() = self.cancelled = true)
  stepSqlExportJob(job)

const
  CsvReadChunk = 65536
  CsvFileChunkRows = 200
  SqlFileChunkStatements = 20

type
  CsvTypeAcc = object
    sawValue, sawInt, sawReal, isText: bool

  CsvFileImportJob = ref object
    app: TaboraApp
    path, tableName: string
    options: CsvImportOptions
    encoding: string
    delimiter: char
    file: File
    fileOpen: bool
    fileSize: int64
    bytesRead: int64
    firstChunk: bool
    parser: CsvStreamParser
    pendingRows: seq[seq[string]]
    pendingPos: int
    eof: bool
    parserFinished: bool
    stage: int # 0 = inspect, 1 = import rows
    optionsHasHeaderRow: bool
    sourceColumns: seq[string]
    maxColumns: int
    sourceAccs: seq[CsvTypeAcc]
    dataRowCount: int
    plan: CsvImportPlan
    sourceRowIndex: int
    inserted: int
    processed: int
    error: string
    startedHere: bool
    savepointActive: bool
    done, cancelled: bool
    dialog: ProgressDialog

  SqlFileImportJob = ref object
    app: TaboraApp
    path: string
    file: File
    fileOpen: bool
    fileSize: int64
    bytesRead: int64
    firstChunk: bool
    splitter: SqlStreamSplitter
    pending: seq[string]
    pendingPos: int
    eof: bool
    parserFinished: bool
    startedHere: bool
    executed: int
    lastStatementNo: int
    done, cancelled: bool
    dialog: ProgressDialog

proc feedCsvType(acc: var CsvTypeAcc, cell: string) =
  case classifyCsvCell(cell)
  of cccEmpty: discard
  of cccText:
    acc.sawValue = true
    acc.isText = true
  of cccInteger:
    acc.sawValue = true
    acc.sawInt = true
  of cccReal:
    acc.sawValue = true
    acc.sawReal = true

proc resolveCsvType(acc: CsvTypeAcc): CsvColumnType =
  if acc.isText or not acc.sawValue: cctText
  elif acc.sawReal: cctReal
  elif acc.sawInt: cctInteger
  else: cctText

proc closeCsvFileJob(job: CsvFileImportJob) =
  if job.fileOpen:
    try:
      job.file.close()
    except IOError:
      discard
    job.fileOpen = false

proc closeSqlFileJob(job: SqlFileImportJob) =
  if job.fileOpen:
    try:
      job.file.close()
    except IOError:
      discard
    job.fileOpen = false

proc abortCsvInspect(job: CsvFileImportJob, cancelled: bool, message = "") =
  job.done = true
  closeCsvFileJob(job)
  closeProgressDialog(job.dialog)
  if cancelled:
    job.app.window.showInfo("Import cancelled; no rows were added.", "Import CSV")
  else:
    job.app.window.showError(message, "Import CSV")
  job.app.updateStatus()

proc finishCsvFileImport(job: CsvFileImportJob, cancelled: bool, errorMsg = "") =
  job.done = true
  closeCsvFileJob(job)
  let app = job.app
  if cancelled or errorMsg.len > 0:
    let base = if cancelled: "Import cancelled; no rows were added." else: errorMsg
    let detail = if job.savepointActive:
                   abortImportTask(app, job.startedHere, base)
                 else: base
    closeProgressDialog(job.dialog)
    if cancelled: app.window.showInfo(detail, "Import CSV")
    else: app.window.showError(detail, "Import CSV")
    app.updateStatus()
    return
  let releaseError = releaseImportTask(app, job.startedHere)
  if releaseError.len > 0:
    closeProgressDialog(job.dialog)
    app.window.showError(releaseError, "Import CSV")
    app.updateStatus()
    return
  closeProgressDialog(job.dialog)
  app.refreshSchema()
  app.selectTable(job.tableName, true)
  app.window.showInfo("Imported " & $job.inserted & " rows into '" & job.tableName & "'.",
                      "Import CSV")
  app.updateStatus()

proc inspectCsvRow(job: CsvFileImportJob, row: seq[string]) =
  if job.options.hasHeader and not job.optionsHasHeaderRow:
    job.optionsHasHeaderRow = true
    var names: seq[string]
    for raw in row:
      let col = raw.strip()
      if col.len == 0:
        job.error = "CSV header contains an empty column name."
        return
      for existing in names:
        if existing.toLowerAscii() == col.toLowerAscii():
          job.error = "CSV header contains duplicate column '" & col & "'."
          return
      names.add col
    if names.len == 0:
      job.error = "CSV header contains no columns."
      return
    job.sourceColumns = names
    job.sourceAccs.setLen(names.len)
    return
  if not job.options.hasHeader and row.len > job.maxColumns:
    job.maxColumns = row.len
    job.sourceAccs.setLen(job.maxColumns)
  let count = if job.options.hasHeader: job.sourceColumns.len else: job.maxColumns
  inc job.dataRowCount
  for c in 0 ..< count:
    let cell = if c < row.len: row[c] else: ""
    feedCsvType(job.sourceAccs[c], cell)

proc inspectCsvChunkRows(job: CsvFileImportJob) =
  while job.pendingPos < job.pendingRows.len and job.error.len == 0:
    job.inspectCsvRow(job.pendingRows[job.pendingPos])
    inc job.pendingPos
  job.pendingRows.setLen(0)
  job.pendingPos = 0

proc csvInspectProgress(job: CsvFileImportJob) =
  let percent =
    if job.fileSize <= 0: 0.0
    else: min(99.0, 100.0 * float(job.bytesRead) / float(job.fileSize))
  updateProgress(job.dialog, percent,
    "Inspecting CSV · " & $job.dataRowCount & " data rows")

proc stepCsvFileImportData(job: CsvFileImportJob)

proc transitionCsvInspectToImport(job: CsvFileImportJob) =
  let app = job.app
  var sourceColumns: seq[string]
  if job.options.hasHeader:
    sourceColumns = job.sourceColumns
  else:
    for i in 1 .. job.maxColumns:
      sourceColumns.add "column" & $i
  if sourceColumns.len == 0:
    abortCsvInspect(job, false, "CSV contains no columns.")
    return
  var sourceTypes: seq[CsvColumnType]
  for i in 0 ..< sourceColumns.len:
    if job.options.inferTypes:
      sourceTypes.add resolveCsvType(job.sourceAccs[i])
    else:
      sourceTypes.add cctText
  let mapped = resolveCsvMapping(job.options.mapping, sourceColumns, sourceTypes)
  if mapped.error.len > 0:
    abortCsvInspect(job, false, mapped.error)
    return
  if mapped.columns.len == 0:
    abortCsvInspect(job, false, "Column mapping skipped every CSV column.")
    return
  var defs, colNames, marks: seq[string]
  for c, col in mapped.columns:
    defs.add quoteIdent(col) & " " & $mapped.types[c]
    colNames.add quoteIdent(col)
    marks.add "?"
  job.plan = CsvImportPlan(
    columns: mapped.columns, types: mapped.types,
    sourceIndices: mapped.sourceIndices,
    createSql: "CREATE TABLE " & quoteIdent(job.tableName) & " (" & defs.join(", ") & ")",
    insertSql: "INSERT INTO " & quoteIdent(job.tableName) & " (" &
               colNames.join(", ") & ") VALUES (" & marks.join(", ") & ")")

  var startedHere = false
  let beginError = beginImportTask(app, startedHere)
  if beginError.len > 0:
    abortCsvInspect(job, false, beginError)
    return
  job.startedHere = startedHere
  job.savepointActive = true
  try:
    discard app.state.driver.execute(job.plan.createSql)
  except DbError as e:
    abortCsvInspect(job, false, abortImportTask(app, startedHere, e.msg))
    return

  closeCsvFileJob(job)
  if not open(job.file, job.path, fmRead):
    finishCsvFileImport(job, cancelled = false,
      errorMsg = "Could not reopen CSV file: " & job.path)
    return
  job.fileOpen = true
  job.stage = 1
  job.parser = initCsvStreamParser(job.delimiter)
  job.pendingRows = @[]
  job.pendingPos = 0
  job.bytesRead = 0
  job.firstChunk = true
  job.eof = false
  job.parserFinished = false
  job.sourceRowIndex = 0
  job.inserted = 0
  job.processed = 0
  updateProgress(job.dialog, 0.0, "Importing rows...")
  stepCsvFileImportData(job)

proc stepCsvFileImportInspect(job: CsvFileImportJob) =
  if job.done: return
  if job.cancelled:
    abortCsvInspect(job, true)
    return
  let started = epochTime()
  while not job.eof and (epochTime() - started) * 1000.0 < IoSliceMs:
    var chunk = newString(CsvReadChunk)
    let n = job.file.readBuffer(addr chunk[0], CsvReadChunk)
    if n <= 0:
      job.eof = true
      break
    chunk.setLen(n)
    job.bytesRead += n
    var text = chunk
    if job.encoding == "latin-1":
      text = decodeCsvBytes(chunk, "latin-1")
    elif job.firstChunk:
      text = decodeCsvBytes(chunk, "utf-8")
    job.firstChunk = false
    let parseError = feedCsv(job.parser, text, job.pendingRows)
    if parseError.len > 0:
      abortCsvInspect(job, false, "Invalid CSV: " & parseError)
      return
    inspectCsvChunkRows(job)
    if job.error.len > 0:
      abortCsvInspect(job, false, job.error)
      return
    csvInspectProgress(job)
    if job.cancelled:
      abortCsvInspect(job, true)
      return
  if job.eof:
    if not job.parserFinished:
      job.parserFinished = true
      let parseError = finishCsv(job.parser, job.pendingRows)
      if parseError.len > 0:
        abortCsvInspect(job, false, "Invalid CSV: " & parseError)
        return
      inspectCsvChunkRows(job)
      if job.error.len > 0:
        abortCsvInspect(job, false, job.error)
        return
    transitionCsvInspectToImport(job)
  else:
    csvInspectProgress(job)
    let self = job
    callLater(proc() = stepCsvFileImportInspect(self))

proc stepCsvFileImportData(job: CsvFileImportJob) =
  if job.done: return
  if job.cancelled:
    finishCsvFileImport(job, cancelled = true)
    return
  let app = job.app
  let started = epochTime()
  var chunkRows = 0
  try:
    while true:
      if job.pendingPos < job.pendingRows.len:
        while job.pendingPos < job.pendingRows.len:
          let row = job.pendingRows[job.pendingPos]
          inc job.pendingPos
          if not (job.options.hasHeader and job.sourceRowIndex == 0):
            var values: seq[DbValue]
            for c in 0 ..< job.plan.columns.len:
              let src = job.plan.sourceIndices[c]
              let cell = if src < row.len: row[src] else: ""
              values.add csvDbValue(cell, job.plan.types[c])
            discard app.state.driver.execute(job.plan.insertSql, values)
            inc job.inserted
            inc job.processed
            inc chunkRows
          inc job.sourceRowIndex
          if job.cancelled:
            finishCsvFileImport(job, cancelled = true)
            return
          if chunkRows >= CsvFileChunkRows or
             (epochTime() - started) * 1000.0 >= IoSliceMs:
            break
        if job.pendingPos >= job.pendingRows.len:
          job.pendingRows.setLen(0)
          job.pendingPos = 0
        if chunkRows >= CsvFileChunkRows or
           (epochTime() - started) * 1000.0 >= IoSliceMs:
          let percent =
            if job.fileSize <= 0: 0.0
            else: min(99.0, 100.0 * float(job.bytesRead) / float(job.fileSize))
          updateProgress(job.dialog, percent,
            "Importing rows · " & $job.inserted & " inserted")
          let self = job
          callLater(proc() = stepCsvFileImportData(self))
          return
      if job.eof:
        break
      var chunk = newString(CsvReadChunk)
      let n = job.file.readBuffer(addr chunk[0], CsvReadChunk)
      if n <= 0:
        job.eof = true
        if not job.parserFinished:
          job.parserFinished = true
          let parseError = finishCsv(job.parser, job.pendingRows)
          if parseError.len > 0:
            finishCsvFileImport(job, cancelled = false,
              errorMsg = "Invalid CSV: " & parseError)
            return
        continue
      chunk.setLen(n)
      job.bytesRead += n
      var text = chunk
      if job.encoding == "latin-1":
        text = decodeCsvBytes(chunk, "latin-1")
      elif job.firstChunk:
        text = decodeCsvBytes(chunk, "utf-8")
      job.firstChunk = false
      let parseError = feedCsv(job.parser, text, job.pendingRows)
      if parseError.len > 0:
        finishCsvFileImport(job, cancelled = false,
          errorMsg = "Invalid CSV: " & parseError)
        return
  except DbError as e:
    finishCsvFileImport(job, cancelled = false, errorMsg = e.msg)
    return
  finishCsvFileImport(job, cancelled = false)

proc startCsvFileImportJob(app: TaboraApp, path, tableName: string,
                           options: CsvImportOptions) =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Import CSV")
    return
  let name = tableName.strip()
  if name.len == 0:
    app.window.showError("Table name is required.", "Import CSV")
    return
  for existing in app.state.tableNames():
    if existing.toLowerAscii() == name.toLowerAscii():
      app.window.showError("A table or view named '" & name & "' already exists.", "Import CSV")
      return
  let enc = normalizeCsvEncoding(options.encoding)
  if enc.len == 0:
    app.window.showError("Unsupported CSV encoding: " & options.encoding, "Import CSV")
    return
  if options.delimiter in {'"', '\r', '\n'}:
    app.window.showError("CSV delimiter cannot be a quote or newline.", "Import CSV")
    return
  var file: File
  if not open(file, path, fmRead):
    app.window.showError("Could not open CSV file: " & path, "Import CSV")
    return
  var fileSize: int64
  try:
    fileSize = getFileSize(path)
  except OSError:
    fileSize = 0
  let job = CsvFileImportJob(app: app, path: path, tableName: name,
                             options: options, encoding: enc,
                             delimiter: options.delimiter,
                             file: file, fileOpen: true, fileSize: fileSize,
                             firstChunk: true,
                             parser: initCsvStreamParser(options.delimiter))
  let self = job
  job.dialog = showProgressDialog("Import CSV",
    "Streaming CSV import into '" & name & "'",
    proc() = self.cancelled = true)
  stepCsvFileImportInspect(job)

proc finishSqlFileImportJob(job: SqlFileImportJob, cancelled: bool,
                            errorMsg = "") =
  job.done = true
  closeSqlFileJob(job)
  let app = job.app
  if cancelled or errorMsg.len > 0:
    let base = if cancelled: "Import cancelled; no changes were applied." else: errorMsg
    let detail = abortImportTask(app, job.startedHere, base)
    closeProgressDialog(job.dialog)
    if cancelled: app.window.showInfo(detail, "Import SQL")
    else: app.window.showError(detail, "Import SQL")
    app.updateStatus()
    return
  if job.lastStatementNo == 0:
    closeSqlFileJob(job)
    let detail = abortImportTask(app, job.startedHere, "SQL file contains no statements.")
    closeProgressDialog(job.dialog)
    app.window.showError(detail, "Import SQL")
    app.updateStatus()
    return
  let releaseError = releaseImportTask(app, job.startedHere)
  if releaseError.len > 0:
    closeProgressDialog(job.dialog)
    app.window.showError(releaseError, "Import SQL")
    app.updateStatus()
    return
  closeProgressDialog(job.dialog)
  app.refreshSchema()
  app.window.showInfo("SQL script imported (" & $job.executed &
    (if job.executed == 1: " statement" else: " statements") &
    ") into the open transaction. Use Save Changes to commit.", "Import SQL")
  app.updateStatus()

proc stepSqlFileImportJob(job: SqlFileImportJob) =
  if job.done: return
  if job.cancelled:
    finishSqlFileImportJob(job, cancelled = true)
    return
  let app = job.app
  let started = epochTime()
  var chunkStatements = 0
  try:
    while true:
      if job.pendingPos < job.pending.len:
        while job.pendingPos < job.pending.len:
          let stmt = job.pending[job.pendingPos]
          inc job.pendingPos
          inc job.lastStatementNo
          inc chunkStatements
          let kw = leadingKeyword(stmt)
          if kw notin ["BEGIN", "COMMIT", "END", "ROLLBACK", "SAVEPOINT", "RELEASE"]:
            discard app.state.driver.execute(stmt)
            inc job.executed
          if job.cancelled:
            finishSqlFileImportJob(job, cancelled = true)
            return
          if chunkStatements >= SqlFileChunkStatements or
             (epochTime() - started) * 1000.0 >= IoSliceMs:
            break
        if job.pendingPos >= job.pending.len:
          job.pending.setLen(0)
          job.pendingPos = 0
        if chunkStatements >= SqlFileChunkStatements or
           (epochTime() - started) * 1000.0 >= IoSliceMs:
          let percent =
            if job.fileSize <= 0: 0.0
            else: min(99.0, 100.0 * float(job.bytesRead) / float(job.fileSize))
          updateProgress(job.dialog, percent,
            "Executed " & $job.executed & " statements")
          let self = job
          callLater(proc() = stepSqlFileImportJob(self))
          return
      if job.eof:
        break
      var chunk = newString(CsvReadChunk)
      let n = job.file.readBuffer(addr chunk[0], CsvReadChunk)
      if n <= 0:
        job.eof = true
        if not job.parserFinished:
          job.parserFinished = true
          let tail = finishSql(job.splitter)
          for stmt in tail: job.pending.add stmt
        continue
      chunk.setLen(n)
      job.bytesRead += n
      var text = chunk
      if job.firstChunk:
        text = decodeCsvBytes(chunk, "utf-8")
      job.firstChunk = false
      let statements = feedSql(job.splitter, text)
      for stmt in statements: job.pending.add stmt
  except DbError as e:
    finishSqlFileImportJob(job, cancelled = false,
      errorMsg = "Statement " & $job.lastStatementNo & ": " & e.msg)
    return
  finishSqlFileImportJob(job, cancelled = false)

proc startSqlFileImportJob(app: TaboraApp, path: string) =
  if not app.state.isOpen():
    app.window.showError("Open a database first.", "Import SQL")
    return
  var file: File
  if not open(file, path, fmRead):
    app.window.showError("Could not open SQL file: " & path, "Import SQL")
    return
  var fileSize: int64
  try:
    fileSize = getFileSize(path)
  except OSError:
    fileSize = 0
  var startedHere = false
  let beginError = beginImportTask(app, startedHere)
  if beginError.len > 0:
    file.close()
    app.window.showError(beginError, "Import SQL")
    return
  if app.state.driver.capabilities.supportsDeferForeignKeys:
    try:
      discard app.state.driver.execute("PRAGMA defer_foreign_keys = ON")
    except DbError as e:
      file.close()
      let detail = abortImportTask(app, startedHere, e.msg)
      app.window.showError(detail, "Import SQL")
      app.updateStatus()
      return
  let job = SqlFileImportJob(app: app, path: path, file: file, fileOpen: true,
                             fileSize: fileSize, firstChunk: true,
                             splitter: initSqlStreamSplitter(),
                             startedHere: startedHere)
  let self = job
  job.dialog = showProgressDialog("Import SQL",
    "Streaming SQL script import into the open transaction",
    proc() = self.cancelled = true)
  stepSqlFileImportJob(job)

proc appendExtension(path, ext: string): string =
  if path.len == 0: return path
  if splitFile(path).ext.len == 0: path & ext else: path

proc parseDelimiterOption(text: string): (char, string) =
  if text == "\\t" or text.toLowerAscii() == "tab":
    return ('\t', "")
  if text.len == 1:
    if text[0] in {'"', '\r', '\n'}:
      return ('\0', "Delimiter cannot be a quote or newline.")
    return (text[0], "")
  ('\0', "Delimiter must be one character, tab, or \\t.")

proc parseYesNo(text: string, default: bool, errorPrefix: string): (bool, string) =
  let t = text.strip().toLowerAscii()
  if t.len == 0: return (default, "")
  if t in ["yes", "true", "1", "on"]: return (true, "")
  if t in ["no", "false", "0", "off"]: return (false, "")
  (default, errorPrefix & " must be yes or no.")

proc csvFilePreview(path: string): string =
  var f: File
  if not open(f, path, fmRead): return ""
  var buf = newString(4096)
  let n = f.readBuffer(addr buf[0], 4096)
  f.close()
  if n <= 0: return ""
  buf.setLen(n)
  buf = decodeCsvBytes(buf, "utf-8")
  var lines: seq[string]
  let rawLines = buf.splitLines()
  for i in 0 ..< min(4, rawLines.len):
    var line = rawLines[i]
    if line.len > 96: line = line[0 ..< 96] & "..."
    lines.add line
  lines.join("\n")

proc chooseExportCsv(app: TaboraApp) =
  if not app.state.isOpen(): return
  if app.state.currentTable.len == 0 or app.state.tableInfo().name.len == 0:
    app.window.showError("Select a table or view first.", "Export CSV")
    return
  let current = app.state.currentTable
  let suggested = current & ".csv"
  requestFileDialog(fdSaveFile, "Export Table as CSV",
    @[("CSV files", "csv"), ("All files", "*")], suggested, false,
    proc(paths: seq[string], cancelled: bool) =
      if cancelled or paths.len == 0: return
      let path = appendExtension(paths[0], ".csv")
      discard showFormDialog("Export Table as CSV",
        "Choose the table and CSV formatting. Export is written to a temporary file first.",
        @[
          FormField(label: "Table or view", value: current),
          FormField(label: "Delimiter", value: ",", hint: "One character, tab, or \\t"),
          FormField(label: "Include header", value: "yes", hint: "yes or no"),
          FormField(label: "Encoding", value: "utf-8", hint: "utf-8 or latin-1")
        ],
        proc(values: seq[string]) =
          let tableName = if values.len > 0: values[0].strip() else: current
          let delimText = if values.len > 1: values[1] else: ","
          let headerText = if values.len > 2: values[2] else: "yes"
          let encodingText = if values.len > 3: values[3].strip() else: "utf-8"
          let (delim, delimError) = parseDelimiterOption(delimText)
          if delimError.len > 0:
            app.window.showError(delimError, "Export CSV")
            return
          let (header, headerError) = parseYesNo(headerText, true, "Include header")
          if headerError.len > 0:
            app.window.showError(headerError, "Export CSV")
            return
          if normalizeCsvEncoding(encodingText).len == 0:
            app.window.showError("Unsupported CSV encoding: " & encodingText, "Export CSV")
            return
          let options = CsvExportOptions(delimiter: delim,
            includeHeader: header, encoding: encodingText)
          app.startCsvExportJob(path, options, tableName)))

proc chooseExportSql(app: TaboraApp) =
  if not app.state.isOpen(): return
  let base = if app.state.dbPath.len > 0:
               databaseDisplayName(app.state.dbPath, app.state.driver.kind).replace("/", "_")
             else: "database"
  requestFileDialog(fdSaveFile, "Export Database as SQL",
    @[("SQL files", "sql"), ("All files", "*")], base & ".sql", false,
    proc(paths: seq[string], cancelled: bool) =
      if cancelled or paths.len == 0: return
      let path = appendExtension(paths[0], ".sql")
      discard showFormDialog("Export Database as SQL",
        "Choose schema/data mode and optionally limit the export to specific tables.",
        @[
          FormField(label: "Mode", value: "schema+data",
                    hint: "schema+data, schema, or data"),
          FormField(label: "Tables", value: "",
                    hint: "Comma-separated table names; empty exports all tables")
        ],
        proc(values: seq[string]) =
          let modeText = if values.len > 0: values[0].strip().toLowerAscii() else: "schema+data"
          let tablesText = if values.len > 1: values[1].strip() else: ""
          var mode = sdmSchemaAndData
          case modeText
          of "schema+data", "both", "all", "": mode = sdmSchemaAndData
          of "schema", "schema-only", "schema only", "schemaonly": mode = sdmSchemaOnly
          of "data", "data-only", "data only", "dataonly": mode = sdmDataOnly
          else:
            app.window.showError("Mode must be schema+data, schema, or data.", "Export SQL")
            return
          var tables: seq[string]
          for part in tablesText.split(','):
            let name = part.strip()
            if name.len > 0: tables.add name
          let options = SqlExportOptions(mode: mode, tables: tables)
          app.startSqlExportJob(path, options)))

proc chooseImportCsv(app: TaboraApp) =
  if not app.state.isOpen(): return
  requestFileDialog(fdOpenFile, "Import CSV",
    @[("CSV files", "csv"), ("All files", "*")], "", false,
    proc(paths: seq[string], cancelled: bool) =
      if cancelled or paths.len == 0: return
      let path = paths[0]
      let base = extractFilename(path).changeFileExt("")
      let preview = csvFilePreview(path)
      let description = "Stream a CSV file into a new table with bound parameters.\n" &
        "Preview (first lines):\n" & (if preview.len > 0: preview else: "(empty file)")
      discard showFormDialog("Import CSV", description,
        @[
          FormField(label: "New table name", value: base,
                    hint: "Imports " & path),
          FormField(label: "First row is header", value: "yes",
                    hint: "yes or no (headerless files become column1, column2, ...)"),
          FormField(label: "Infer column types", value: "yes",
                    hint: "yes or no (no creates TEXT columns)"),
          FormField(label: "Delimiter", value: ",", hint: "One character, tab, or \\t"),
          FormField(label: "Encoding", value: "utf-8", hint: "utf-8 or latin-1"),
          FormField(label: "Column mapping", value: "",
                    hint: "Optional comma-separated output specs, e.g. name,age:INTEGER,,notes (empty skips a column)")
        ],
        proc(values: seq[string]) =
          let name = if values.len > 0: values[0].strip() else: ""
          let headerText = if values.len > 1: values[1].strip().toLowerAscii() else: "yes"
          let inferText = if values.len > 2: values[2].strip().toLowerAscii() else: "yes"
          let delimText = if values.len > 3: values[3] else: ","
          let encodingText = if values.len > 4: values[4].strip() else: "utf-8"
          let mapping = if values.len > 5: values[5].strip() else: ""
          let (header, headerError) = parseYesNo(headerText, true, "First row is header")
          if headerError.len > 0:
            app.window.showError(headerError, "Import CSV")
            return
          let (infer, inferError) = parseYesNo(inferText, true, "Infer column types")
          if inferError.len > 0:
            app.window.showError(inferError, "Import CSV")
            return
          let (delim, delimError) = parseDelimiterOption(delimText)
          if delimError.len > 0:
            app.window.showError(delimError, "Import CSV")
            return
          if normalizeCsvEncoding(encodingText).len == 0:
            app.window.showError("Unsupported CSV encoding: " & encodingText, "Import CSV")
            return
          let options = CsvImportOptions(hasHeader: header, inferTypes: infer,
            delimiter: delim, encoding: encodingText, mapping: mapping)
          app.startCsvFileImportJob(path, name, options)))

proc chooseImportSql(app: TaboraApp) =
  if not app.state.isOpen(): return
  requestFileDialog(fdOpenFile, "Import SQL",
    @[("SQL files", "sql"), ("All files", "*")], "", false,
    proc(paths: seq[string], cancelled: bool) =
      if cancelled or paths.len == 0: return
      app.startSqlFileImportJob(paths[0]))

proc compactDatabase(app: TaboraApp) =
  if not app.state.isOpen(): return
  if not app.state.driver.capabilities.supportsVacuum:
    app.window.showInfo($app.state.driver.kind &
      " has no Compact Database (VACUUM) operation.", "Compact Database")
    return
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
  if not app.state.driver.capabilities.supportsIntegrityCheck:
    app.window.showInfo($app.state.driver.kind &
      " has no PRAGMA integrity_check operation.", "Integrity Check")
    return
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
    "Browse page size, busy/query timeouts and default read-only opening. Timeouts apply to the open connection immediately; read-only applies to the next file opened.",
    @[
      FormField(label: "Rows per page (25–5000)", value: $app.state.settings.pageSize),
      FormField(label: "Busy timeout (ms)", value: $app.state.settings.busyTimeoutMs,
                hint: "How long to wait for a locked database (0–3600000)"),
      FormField(label: "Query timeout (ms)", value: $app.state.settings.queryTimeoutMs,
                hint: "Interrupt runaway queries; 0 disables the timeout"),
      FormField(label: "Open read-only by default", value: (if app.state.settings.openReadOnly: "yes" else: "no"),
                hint: "yes or no")
    ],
    proc(values: seq[string]) =
      let pageText = if values.len > 0: values[0].strip() else: ""
      let busyText = if values.len > 1: values[1].strip() else: ""
      let queryText = if values.len > 2: values[2].strip() else: ""
      let roText = if values.len > 3: values[3].strip().toLowerAscii() else: "no"
      var size, busy, query: int
      try:
        size = parseInt(pageText)
        busy = parseInt(busyText)
        query = parseInt(queryText)
      except ValueError:
        app.window.showError("Rows per page, busy timeout and query timeout must be numbers.", "Preferences")
        return
      if roText notin ["yes", "no", "true", "false", "1", "0"]:
        app.window.showError("Open read-only by default must be yes or no.", "Preferences")
        return
      let readOnly = roText in ["yes", "true", "1"]
      app.state.settings.error = ""
      if not app.state.settings.setPreferences(size, busy, query, readOnly):
        app.window.showError(app.state.settings.error, "Preferences")
        return
      if app.state.isOpen():
        app.state.driver.setTimeouts(busy, query)
        if app.state.currentTable.len > 0:
          app.loadBrowse(0)
      app.updateStatus())

proc documentation(app: TaboraApp) =
  showHelpDialog("Tabora Documentation", @[
    ("Opening databases", "File > Open Database selects SQLite, libSQL or DuckDB by file extension (.db/.sqlite/.libsql/.duckdb); File > Open as libSQL / Open Turso Remote Database / Open as DuckDB chooses the driver explicitly without fallback. Turso connects with a libsql:// URL and auth token; the token is hidden in the dialog, redacted from errors and only saved with owner-only permissions when Remember token is yes. Open Database Read-Only (or Ctrl+O) shows the connection state in the status bar and disables grid/schema writes. New Database creates a SQLite or libSQL file; New DuckDB Database creates a .duckdb file. URI filenames apply to SQLite only."),
    ("Browsing", "Select a table or view in the sidebar. Browse Data loads 200 rows per page; scrolling near the end appends the next page while Prev/Next still move between pages. Filter a specific column or all columns, sort ASC/DESC, and reset the loaded window on query changes. Insert, Edit Cell and Delete work when the table has a usable row key."),
    ("Editing model", "Writes stay inside one driver transaction. Save Changes commits them; Revert Changes rolls them back. The status bar shows whether changes are uncommitted, and closing the window with pending changes prompts Save/Revert/Cancel. Tables support Add Column, Rename Column and Drop Column from Tools or the sidebar context menu. The Edit menu provides Undo, Redo, Cut, Copy, Paste and Select All for the focused text input."),
    ("Execute SQL", "Ctrl+Enter runs the selection or statement at the caret; Ctrl+Shift+Enter / Execute All runs every statement as a script with per-statement classification. Long interactive statements run on a worker with a Cancel button that interrupts through the active driver (SQLite and DuckDB support interrupt; libSQL does not). Keywords, strings, comments, numbers, parameters and operators are syntax-highlighted. SELECT results are capped at 2,000 rows. Mutating statements join the same uncommitted transaction."),
    ("Import/export", "CSV import previews the file and supports delimiter, encoding, column mapping, header/headerless and type inference; CSV/SQL imports stream chunks from disk. CSV export supports table/delimiter/header/encoding; SQL dump supports schema/data/selective-table modes. Large operations show a progress dialog and can be cancelled; cancelled imports roll back and exports remove temporary output."),
    ("Preferences", "Rows per page, busy timeout, query timeout and default read-only opening are persisted and applied to opened connections."),
    ("Limits", "Views, WITHOUT ROWID tables with composite keys (SQLite/libSQL) and DuckDB tables without a single-column primary key are read-only in the grid. BLOBs are shown but not edited. Query timeouts interrupt runaway statements; explicit transaction-control statements in a script are honored as written. NimUI's sdl + pixie backend provides an in-window menu bar rather than a native OS menu, and uses in-window modal dialogs instead of multiple native windows.")
  ])

proc about(app: TaboraApp) =
  showAboutDialog(AppVersion,
    "A native desktop database browser and editor built with Nim and NimUI.\n" &
    "Tested drivers: SQLite, local libSQL (libsql-c 0.3.4) and DuckDB 1.5.2.\n" &
    "Turso remote (libsql-c 0.3.4) is implemented but not verified against a real Turso database, so it is not claimed.")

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
    app.openConfiguredDatabase(opened.path, false, detectKind = true)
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

proc pickSqlHistory*(app: TaboraApp, index: int) =
  if index < 0 or index >= app.state.settings.sqlHistory.len: return
  app.window.switchToSql()
  app.window.setSqlText(app.state.settings.sqlHistory[index])

proc clearSqlHistory*(app: TaboraApp) =
  app.state.settings.error = ""
  app.state.settings.clearSqlHistory()
  app.window.setSqlHistory(app.state.settings.sqlHistory)
  if app.state.settings.error.len > 0:
    let message = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(message, "SQL History")

proc browseAdd(app: TaboraApp) = app.addRow()
proc browseDelete(app: TaboraApp) = app.deleteSelectedRow()

proc install*(app: TaboraApp) =
  discard screen.instance().addComponent(app.window.rootComponent())
  app.window.setRecentDatabases(app.state.settings.recentPaths)
  app.window.setSqlHistory(app.state.settings.sqlHistory)
  app.resetUi()
  if app.state.settings.error.len > 0:
    let message = app.state.settings.error
    app.state.settings.error = ""
    app.window.showInfo(message, "Tabora Configuration")

proc makeWindowActions(self: TaboraApp): WindowActions =
  result = WindowActions()
  result.onOpenDatabase = proc() = self.chooseOpen()
  result.onOpenReadOnlyDatabase = proc() = self.chooseOpenReadOnly()
  result.onNewDatabase = proc() = self.chooseNew()
  result.onOpenLibSqlDatabase = proc() = self.chooseOpenAs(dkLibSQL)
  result.onOpenTursoDatabase = proc() = self.chooseOpenTurso()
  result.onOpenDuckDbDatabase = proc() = self.chooseOpenAs(dkDuckDB)
  result.onNewDuckDbDatabase = proc() = self.chooseNewAs(dkDuckDB)
  result.onOpenRecent = proc(path: string) = self.chooseRecent(path)
  result.onClearRecent = proc() = self.clearRecent()
  result.onCloseDatabase = proc() = self.closeWithPrompt(proc() = discard)
  result.onExit = proc() = self.exitApp()
  result.onSaveChanges = proc() = self.saveChanges()
  result.onRevertChanges = proc() = self.revertChanges()
  result.onRefresh = proc() = self.refreshSchema()
  result.onCreateTable = proc() = self.createTable()
  result.onCreateIndex = proc() = self.createIndex()
  result.onExecuteSql = proc() = self.window.switchToSql()
  result.onRunSql = proc() = self.executeSqlInteractive()
  result.onRunSqlScript = proc() = self.executeSqlScriptInteractive()
  result.onCompact = proc() = self.compactDatabase()
  result.onIntegrityCheck = proc() = self.integrityCheck()
  result.onPreferences = proc() = self.preferences()
  result.onDocumentation = proc() = self.documentation()
  result.onAbout = proc() = self.about()
  result.onViewStructure = proc() = self.window.switchToStructure()
  result.onViewBrowse = proc() = self.window.switchToBrowse()
  result.onViewSql = proc() = self.window.switchToSql()
  result.onToggleSidebar = proc() = self.window.toggleSidebar()
  result.onBrowseRefresh = proc() = self.reloadBrowseWindow()
  result.onBrowseSearch = proc() = self.browseSearch()
  result.onBrowseClear = proc() = self.browseClear()
  result.onBrowseFilterColumnChanged = proc() = self.browseFilterColumnChanged()
  result.onBrowseSortChanged = proc() = self.browseSortChanged()
  result.onBrowsePrev = proc() = self.browsePrev()
  result.onBrowseNext = proc() = self.browseNext()
  result.onBrowseScroll = proc() = self.browseScrolled()
  result.onBrowseAdd = proc() = self.browseAdd()
  result.onBrowseDelete = proc() = self.browseDelete()
  result.onBrowseCellApply = proc() = self.browseCellApply()
  result.onBrowseCellCancel = proc() = self.browseCellCancel()
  result.onBrowseCellEdit = proc() = self.browseCellEdit()
  result.onBrowseCellSetNull = proc() = self.browseCellSetNull()
  result.onCellSelected = proc(row, col: int) = self.browseCellSelected(row, col)
  result.onCellDoubleClicked = proc(row, col: int) = self.editCellAt(row, col)
  result.onBrowseTableChanged = proc() = self.browseTableChanged()
  result.onTableSelected = proc(table: string) = self.selectTable(table, true)
  result.onSqlHistoryPick = proc(index: int) = self.pickSqlHistory(index)
  result.onSqlHistoryClear = proc() = self.clearSqlHistory()
  result.onEditSchema = proc(kind, name: string) = self.editSchemaObject(kind, name)
  result.onDropSchema = proc(kind, name: string) = self.dropSchemaObject(kind, name)
  result.onCopySchemaSql = proc(kind, name: string) = self.copySchemaSql(kind, name)
  result.onImportCsv = proc() = self.chooseImportCsv()
  result.onImportSql = proc() = self.chooseImportSql()
  result.onExportCsv = proc() = self.chooseExportCsv()
  result.onExportSql = proc() = self.chooseExportSql()
  result.onCreateTrigger = proc() = self.createTrigger()
  result.onColumnOperation = proc(op, table: string) =
    self.editColumnsDialog(op, table)

proc rebuildWindowForScale*(app: TaboraApp) =
  ## NimUI calls onScaleChanged when the window moves to a display with another
  ## scale. Theme CSS is already re-applied by NimUI; Tabora rebuilds the main
  ## window so inline px sizes and XML geometry use the new scale too.
  let old = app.window
  var sql = ""
  var tab = 0
  var sidebarVisible = true
  if not old.isNil:
    sql = old.sqlText()
    tab = old.currentTab()
    sidebarVisible = old.sidebarIsVisible()
    disposeMainWindow(old)
  app.window = newMainWindow(app.makeWindowActions())
  discard screen.instance().addComponent(app.window.rootComponent())
  app.window.setRecentDatabases(app.state.settings.recentPaths)
  app.window.setSqlHistory(app.state.settings.sqlHistory)
  if app.state.isOpen():
    app.applySchemaUi()
    if app.state.sqlHasResult and app.state.sqlResult.columns.len > 0:
      app.presentSqlResult(app.state.sqlResult)
  else:
    app.resetUi()
  app.window.setSqlText(sql)
  if not sidebarVisible: app.window.toggleSidebar()
  case tab
  of 0: app.window.switchToStructure()
  of 1: app.window.switchToBrowse()
  of 2: app.window.switchToSql()
  else: discard

proc newTaboraApp*(quitHook: proc(): void = nil): TaboraApp =
  let settings = loadSettings()
  let state = newAppState(settings)
  result = TaboraApp(state: state, quitHook: quitHook)
  let self = result
  self.window = newMainWindow(self.makeWindowActions())
