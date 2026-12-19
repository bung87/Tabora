## Explicit SQLite C API bindings.
##
## This module deliberately does not use db_sqlite/db_connector: Tabora needs
## precise control over prepared statements, bound parameters, column types,
## error codes and transaction state. The same shape will be reused by the
## libSQL driver with libSQL's own library.

when defined(windows):
  const SqliteLib* = "sqlite3.dll"
elif defined(macosx):
  const SqliteLib* = "libsqlite3.dylib"
else:
  const SqliteLib* = "libsqlite3.so"

type
  Sqlite3* = pointer
  Stmt* = pointer
  Destructor* = proc(p: pointer) {.cdecl.}
  ProgressHandler* = proc(arg: pointer): cint {.cdecl.}

const
  SQLITE_OK* = 0.cint
  SQLITE_ERROR* = 1.cint
  SQLITE_INTERNAL* = 2.cint
  SQLITE_PERM* = 3.cint
  SQLITE_ABORT* = 4.cint
  SQLITE_BUSY* = 5.cint
  SQLITE_LOCKED* = 6.cint
  SQLITE_NOMEM* = 7.cint
  SQLITE_READONLY* = 8.cint
  SQLITE_INTERRUPT* = 9.cint
  SQLITE_IOERR* = 10.cint
  SQLITE_CORRUPT* = 11.cint
  SQLITE_NOTFOUND* = 12.cint
  SQLITE_FULL* = 13.cint
  SQLITE_CANTOPEN* = 14.cint
  SQLITE_PROTOCOL* = 15.cint
  SQLITE_EMPTY* = 16.cint
  SQLITE_SCHEMA* = 17.cint
  SQLITE_TOOBIG* = 18.cint
  SQLITE_CONSTRAINT* = 19.cint
  SQLITE_MISMATCH* = 20.cint
  SQLITE_MISUSE* = 21.cint
  SQLITE_NOLFS* = 22.cint
  SQLITE_AUTH* = 23.cint
  SQLITE_FORMAT* = 24.cint
  SQLITE_RANGE* = 25.cint
  SQLITE_NOTADB* = 26.cint
  SQLITE_ROW* = 100.cint
  SQLITE_DONE* = 101.cint

  SQLITE_OPEN_READONLY* = 0x00000001.cint
  SQLITE_OPEN_READWRITE* = 0x00000002.cint
  SQLITE_OPEN_CREATE* = 0x00000004.cint
  SQLITE_OPEN_URI* = 0x00000040.cint

  SQLITE_INTEGER* = 1.cint
  SQLITE_FLOAT* = 2.cint
  SQLITE_TEXT* = 3.cint
  SQLITE_BLOB* = 4.cint
  SQLITE_NULL* = 5.cint

let SQLITE_TRANSIENT* = cast[Destructor](cast[pointer](-1))

proc sqlite3_open_v2*(filename: cstring, db: ptr Sqlite3, flags: cint, vfs: cstring): cint {.
  importc: "sqlite3_open_v2", cdecl, dynlib: SqliteLib.}
proc sqlite3_close_v2*(db: Sqlite3): cint {.
  importc: "sqlite3_close_v2", cdecl, dynlib: SqliteLib.}
proc sqlite3_errmsg*(db: Sqlite3): cstring {.
  importc: "sqlite3_errmsg", cdecl, dynlib: SqliteLib.}
proc sqlite3_errcode*(db: Sqlite3): cint {.
  importc: "sqlite3_errcode", cdecl, dynlib: SqliteLib.}
proc sqlite3_extended_errcode*(db: Sqlite3): cint {.
  importc: "sqlite3_extended_errcode", cdecl, dynlib: SqliteLib.}
proc sqlite3_libversion*(): cstring {.
  importc: "sqlite3_libversion", cdecl, dynlib: SqliteLib.}
proc sqlite3_busy_timeout*(db: Sqlite3, ms: cint): cint {.
  importc: "sqlite3_busy_timeout", cdecl, dynlib: SqliteLib.}
proc sqlite3_get_autocommit*(db: Sqlite3): cint {.
  importc: "sqlite3_get_autocommit", cdecl, dynlib: SqliteLib.}
proc sqlite3_db_readonly*(db: Sqlite3, zDbName: cstring): cint {.
  importc: "sqlite3_db_readonly", cdecl, dynlib: SqliteLib.}
proc sqlite3_interrupt*(db: Sqlite3) {.
  importc: "sqlite3_interrupt", cdecl, dynlib: SqliteLib.}
proc sqlite3_progress_handler*(db: Sqlite3, nOps: cint,
                               handler: ProgressHandler, arg: pointer) {.
  importc: "sqlite3_progress_handler", cdecl, dynlib: SqliteLib.}
proc sqlite3_table_column_metadata*(db: Sqlite3, zDbName, zTableName,
                                    zColumnName: cstring,
                                    pzDataType, pzCollSeq: ptr cstring,
                                    pNotNull, pPrimaryKey, pAutoinc: ptr cint): cint {.
  importc: "sqlite3_table_column_metadata", cdecl, dynlib: SqliteLib.}
proc sqlite3_stmt_readonly*(stmt: Stmt): cint {.
  importc: "sqlite3_stmt_readonly", cdecl, dynlib: SqliteLib.}

proc sqlite3_prepare_v2*(db: Sqlite3, sql: cstring, nByte: cint,
                         stmt: ptr Stmt, tail: ptr cstring): cint {.
  importc: "sqlite3_prepare_v2", cdecl, dynlib: SqliteLib.}
proc sqlite3_finalize*(stmt: Stmt): cint {.
  importc: "sqlite3_finalize", cdecl, dynlib: SqliteLib.}
proc sqlite3_step*(stmt: Stmt): cint {.
  importc: "sqlite3_step", cdecl, dynlib: SqliteLib.}
proc sqlite3_reset*(stmt: Stmt): cint {.
  importc: "sqlite3_reset", cdecl, dynlib: SqliteLib.}
proc sqlite3_clear_bindings*(stmt: Stmt): cint {.
  importc: "sqlite3_clear_bindings", cdecl, dynlib: SqliteLib.}

proc sqlite3_bind_parameter_count*(stmt: Stmt): cint {.
  importc: "sqlite3_bind_parameter_count", cdecl, dynlib: SqliteLib.}
proc sqlite3_bind_null*(stmt: Stmt, index: cint): cint {.
  importc: "sqlite3_bind_null", cdecl, dynlib: SqliteLib.}
proc sqlite3_bind_int64*(stmt: Stmt, index: cint, value: int64): cint {.
  importc: "sqlite3_bind_int64", cdecl, dynlib: SqliteLib.}
proc sqlite3_bind_double*(stmt: Stmt, index: cint, value: float64): cint {.
  importc: "sqlite3_bind_double", cdecl, dynlib: SqliteLib.}
proc sqlite3_bind_text*(stmt: Stmt, index: cint, value: cstring, n: cint,
                        destructor: Destructor): cint {.
  importc: "sqlite3_bind_text", cdecl, dynlib: SqliteLib.}
proc sqlite3_bind_blob*(stmt: Stmt, index: cint, value: pointer, n: cint,
                        destructor: Destructor): cint {.
  importc: "sqlite3_bind_blob", cdecl, dynlib: SqliteLib.}

proc sqlite3_column_count*(stmt: Stmt): cint {.
  importc: "sqlite3_column_count", cdecl, dynlib: SqliteLib.}
proc sqlite3_column_name*(stmt: Stmt, index: cint): cstring {.
  importc: "sqlite3_column_name", cdecl, dynlib: SqliteLib.}
proc sqlite3_column_type*(stmt: Stmt, index: cint): cint {.
  importc: "sqlite3_column_type", cdecl, dynlib: SqliteLib.}
proc sqlite3_column_int64*(stmt: Stmt, index: cint): int64 {.
  importc: "sqlite3_column_int64", cdecl, dynlib: SqliteLib.}
proc sqlite3_column_double*(stmt: Stmt, index: cint): float64 {.
  importc: "sqlite3_column_double", cdecl, dynlib: SqliteLib.}
proc sqlite3_column_text*(stmt: Stmt, index: cint): cstring {.
  importc: "sqlite3_column_text", cdecl, dynlib: SqliteLib.}
proc sqlite3_column_blob*(stmt: Stmt, index: cint): pointer {.
  importc: "sqlite3_column_blob", cdecl, dynlib: SqliteLib.}
proc sqlite3_column_bytes*(stmt: Stmt, index: cint): cint {.
  importc: "sqlite3_column_bytes", cdecl, dynlib: SqliteLib.}

proc sqlite3_changes*(db: Sqlite3): cint {.
  importc: "sqlite3_changes", cdecl, dynlib: SqliteLib.}
proc sqlite3_last_insert_rowid*(db: Sqlite3): int64 {.
  importc: "sqlite3_last_insert_rowid", cdecl, dynlib: SqliteLib.}
