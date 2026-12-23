## Driver factory and deterministic file-type detection.
## No silent fallback between drivers: a path is routed to exactly one driver
## based on its extension or the explicit menu action chosen by the user.

import std/[os, strutils]
import ./[driver, types]
import ./sqlite/driver
import ./libsql/driver
import ./duckdb/driver

proc newDriver*(kind: DriverKind): DatabaseDriver =
  case kind
  of dkSQLite: newSqliteDriver()
  of dkLibSQL: newLibSqlDriver()
  of dkDuckDB: newDuckDbDriver()
  of dkTurso: newTursoDriver()

proc detectDriverKind*(path: string): DriverKind =
  let ext = extractFilename(path).splitFile().ext.toLowerAscii()
  case ext
  of ".duckdb", ".ddb": dkDuckDB
  of ".libsql": dkLibSQL
  else: dkSQLite

proc fileFiltersFor*(kind: DriverKind): seq[(string, string)] =
  case kind
  of dkSQLite: @[("SQLite databases", "db;sqlite;sqlite3"), ("All files", "*")]
  of dkLibSQL: @[("libSQL databases", "db;libsql;sqlite"), ("All files", "*")]
  of dkDuckDB: @[("DuckDB databases", "duckdb;ddb"), ("All files", "*")]
  of dkTurso: @[("All files", "*")]
