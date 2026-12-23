## Minimal database-driver contract.
##
## Only capabilities that all planned targets can reasonably provide are here.
## A target that cannot implement one of these must report it explicitly; it
## must never silently fall back to another driver.

import ./types

type
  DriverCapabilities* = object
    ## Capabilities checked by the application before offering an action.
    ## An unsupported action is reported explicitly, never silently skipped.
    supportsSavepoints*: bool
    supportsVacuum*: bool
    supportsIntegrityCheck*: bool
    supportsUriFilenames*: bool
    supportsInterrupt*: bool
    supportsTriggers*: bool
    supportsGeneratedColumns*: bool
    supportsAlterColumn*: bool
    supportsDeferForeignKeys*: bool
    supportsCreateIndex*: bool
    supportsRowid*: bool
    supportsReadOnlyOpen*: bool
    supportsTransactions*: bool
    supportsRemote*: bool

  DatabaseDriver* = ref object of RootObj
    kind*: DriverKind
    path*: string
    readOnly*: bool
    busyTimeoutMs*: int
    queryTimeoutMs*: int
    capabilities*: DriverCapabilities

  OpenOptions* = object
    kind*: DriverKind = dkSQLite
    createNew*: bool
    readOnly*: bool
    uri*: bool
    busyTimeoutMs*: int = 5000
    queryTimeoutMs*: int = 30000
    authToken*: string        ## Turso remote auth token (never logged or stored in state)

const
  DefaultBusyTimeoutMs* = 5000
  DefaultQueryTimeoutMs* = 30000

proc sqliteLikeCapabilities*(): DriverCapabilities =
  DriverCapabilities(
    supportsSavepoints: true,
    supportsVacuum: true,
    supportsIntegrityCheck: true,
    supportsUriFilenames: true,
    supportsInterrupt: true,
    supportsTriggers: true,
    supportsGeneratedColumns: true,
    supportsAlterColumn: true,
    supportsDeferForeignKeys: true,
    supportsCreateIndex: true,
    supportsRowid: true,
    supportsReadOnlyOpen: true,
    supportsTransactions: true,
    supportsRemote: false)

proc duckdbCapabilities*(): DriverCapabilities =
  DriverCapabilities(
    # DuckDB 1.5.2 has no SAVEPOINT / ROLLBACK TO / RELEASE and no
    # PRAGMA integrity_check; VACUUM is supported.
    supportsSavepoints: false,
    supportsVacuum: true,
    supportsIntegrityCheck: false,
    supportsUriFilenames: false,
    supportsInterrupt: true,
    supportsTriggers: false,
    supportsGeneratedColumns: false,
    supportsAlterColumn: true,      # ALTER TABLE ... ADD/DROP/RENAME COLUMN
    supportsDeferForeignKeys: false,
    supportsCreateIndex: true,
    supportsRowid: false,
    supportsReadOnlyOpen: true,
    supportsTransactions: true,
    supportsRemote: false)

method open*(self: DatabaseDriver, path: string, createNew: bool) {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement open()")

method openWithOptions*(self: DatabaseDriver, path: string, options: OpenOptions) {.base.} =
  if options.readOnly or options.uri or
     options.busyTimeoutMs != DefaultBusyTimeoutMs or
     options.queryTimeoutMs != DefaultQueryTimeoutMs:
    raise newDbError("Driver " & $self.kind & " does not support extended open options")
  self.open(path, options.createNew)

method interrupt*(self: DatabaseDriver) {.base.} =
  discard

method setTimeouts*(self: DatabaseDriver, busyTimeoutMs, queryTimeoutMs: int) {.base.} =
  if busyTimeoutMs >= 0: self.busyTimeoutMs = busyTimeoutMs
  if queryTimeoutMs >= 0: self.queryTimeoutMs = queryTimeoutMs

method close*(self: DatabaseDriver) {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement close()")

method isOpen*(self: DatabaseDriver): bool {.base.} =
  false

method inTransaction*(self: DatabaseDriver): bool {.base.} =
  false

method beginTransaction*(self: DatabaseDriver) {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement transactions")

method commitTransaction*(self: DatabaseDriver) {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement transactions")

method rollbackTransaction*(self: DatabaseDriver) {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement transactions")

method readSchema*(self: DatabaseDriver): Schema {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement schema inspection")

method runSql*(self: DatabaseDriver, statement: string, params: seq[DbValue],
               maxRows: int): SqlResult {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement SQL execution")

method isReadOnlyStatement*(self: DatabaseDriver, statement: string): bool {.base.} =
  raise newDbError("Driver " & $self.kind & " does not implement statement classification")

method version*(self: DatabaseDriver): string {.base.} =
  $self.kind

proc execute*(self: DatabaseDriver, statement: string, params: seq[DbValue] = @[]): SqlResult =
  ## Execute a statement that must not return rows. Used for all writes and DDL.
  result = self.runSql(statement, params, 0)
  if result.columns.len > 0:
    raise newDbError("Statement returns rows; use runSql() instead", 0, statement)

proc query*(self: DatabaseDriver, statement: string, params: seq[DbValue] = @[],
            maxRows: int = 2000): SqlResult =
  self.runSql(statement, params, maxRows)

proc beginReadTransactionIfNeeded*(self: DatabaseDriver) =
  if not self.inTransaction:
    self.beginTransaction()
