## Minimal database-driver contract.
##
## Only capabilities that all planned targets can reasonably provide are here.
## A target that cannot implement one of these must report it explicitly; it
## must never silently fall back to another driver.

import ./types

type
  DatabaseDriver* = ref object of RootObj
    kind*: DriverKind
    path*: string
    readOnly*: bool
    busyTimeoutMs*: int
    queryTimeoutMs*: int

  OpenOptions* = object
    createNew*: bool
    readOnly*: bool
    uri*: bool
    busyTimeoutMs*: int = 5000
    queryTimeoutMs*: int = 30000

const
  DefaultBusyTimeoutMs* = 5000
  DefaultQueryTimeoutMs* = 30000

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
