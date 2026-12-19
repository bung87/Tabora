## Application state, independent of NimUI. Drivers, schema and paging data
## live here; widgets are updated through the presentation layer.

import ../database/[driver, types, records]
import ./recent

type
  AppState* = ref object
    driver*: DatabaseDriver
    settings*: Settings
    schema*: Schema
    dbPath*: string
    currentTable*: string
    browsePageIndex*: int        ## page currently at the top of the grid
    browseBasePage*: int         ## first page held in browse.rows
    browseLoadedThrough*: int    ## last page held in browse.rows (inclusive)
    browse*: BrowsePage
    browseFilter*: string
    browseFilterColumn*: string
    browseSortColumn*: string
    browseSortDesc*: bool
    sqlResult*: SqlResult
    sqlHasResult*: bool
    lastError*: string

proc newAppState*(settings: Settings): AppState =
  AppState(settings: settings, browsePageIndex: 0, browseBasePage: 0, browseLoadedThrough: 0)

proc isOpen*(state: AppState): bool =
  not state.driver.isNil and state.driver.isOpen()

proc isModified*(state: AppState): bool =
  state.isOpen() and state.driver.inTransaction()

proc tableInfo*(state: AppState): TableInfo =
  if not state.isOpen() or state.currentTable.len == 0: return TableInfo()
  state.schema.schemaTable(state.currentTable)

proc tableNames*(state: AppState): seq[string] =
  for t in state.schema.tables: result.add t.name
  for v in state.schema.views: result.add v.name
