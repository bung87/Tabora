# Tabora

A native desktop **database browser and editor** built with **Nim** and
**[NimUI](https://github.com/ghazalialshafi/nimui)** (SDL3 + Pixie). The visual
and interaction model follows DB Browser for SQLite: menu bar, compact toolbar,
database tree, tabbed workspace, dense data grid and a status bar.

![Tabora Browse Data at 2× backing resolution](docs/screenshots/browse-data-2x.png)

## Current status

- **SQLite**: implemented and tested. Open/create (including read-only, URI
  filenames and configurable busy/query timeouts), schema inspection (tables,
  views, indexes, triggers, columns, generated/hidden columns, strict tables,
  CHECK constraints, collations, expression indexes and foreign keys), paged
  browsing, filtering, insert/update/delete, single-statement and script SQL
  execution, transactions, save/revert, integrity check and vacuum. Also CSV
  import (delimiter/encoding/column mapping, type inference, preview and
  headerless support) and SQL import/export (schema/data/selective tables),
  schema object and column editing (add/rename/drop column; rename tables,
  edit/drop views, indexes and triggers), per-column filtering and sorting,
  SQL history with current-statement execution, syntax highlighting,
  line-number gutter, sidebar/grid context menus and keyboard shortcut parity
  with the menus. Structure details show collations, generated/hidden flags,
  STRICT/VIRTUAL/WITHOUT ROWID metadata and CHECK expressions. Prepared
  statements are cached with schema-change invalidation; busy/query timeouts
  and default read-only opening are persisted in Preferences. Interactive
  Execute SQL runs on a worker with a cancellable progress dialog. CSV/SQL
  file imports stream in chunks and exports use progress dialogs with atomic
  temporary-file finalization.
- **libSQL (local)**: implemented and tested with the Nimble `libsql` package
  (`nim-community/libsql`, MIT) and `libsql-c` v0.3.4. Separate driver with its
  own open options, schema inspection, parameterized queries, paging, edits,
  transactions, savepoints, integrity check and vacuum. File menu > "Open as
  libSQL Database..." selects it explicitly for any path; `.libsql` files are
  also detected by extension. Differences: no URI filenames, no query interrupt
  API in libsql-c 0.3.4, no column collation metadata from the C API.
- **DuckDB**: implemented and tested with the Nimble `duckdb` package
  (`nimbase/duckdb-nim`, MIT) and `libduckdb` 1.5.2. Separate driver with
  prepared-statement binding, analytical query results, schema inspection from
  DuckDB's catalog views, browsing/editing for tables with a single-column
  primary key, transactions, interrupt, read-only opening and VACUUM. File menu
  > "Open DuckDB Database..." / "New DuckDB Database..." or `.duckdb` extension.
  Differences: no `SAVEPOINT`, no `PRAGMA integrity_check`, no `rowid`, no
  triggers, no `last_insert_rowid`; DECIMAL/HUGEINT/date/time/composite values
  display as exact text and grid edits require a single-column primary key.
- **Turso (remote)**: connection layer, credential storage and driver are
  implemented but **not verified against a real Turso database and therefore
  not claimed**. `File > Open Turso Remote Database...` connects with a
  `libsql://` URL and auth token through the Nimble `libsql` package's
  `remoteDbConfig`. The token is masked in the dialog, redacted from error
  messages, and only persisted when "Remember token" is enabled; remembered
  credentials live in `<config>/tabora/turso_credentials.json` with owner-only
  permissions (0600 file, 0700 directory). Remote capabilities are conservative:
  VACUUM, integrity check, read-only opening and deferred foreign keys are
  disabled, and remote failures never fall back to a local database. The remote
  driver and headless app path were verified against a local `sqld 0.24.32`
  started with `--auth-jwt-key-file` JWT authentication (valid, wrong, expired
  and read-only tokens, token redaction, no fallback, and mid-session outage /
  reopen recovery), but the real hosted Turso cloud endpoint (TLS, hosted token
  policies, latency) is still **unverified**; run `nimble testCloud` with
  `TURSO_URL` and `TURSO_TOKEN` to execute the remote capability gate
  (`tests/turso_cloud_test.nim`). See `ROADMAP.md` Milestone 4.
- Platforms: **macOS arm64 verified** in this workspace, including a packaged
  `Tabora.app` bundle. Linux and Windows builds are expected but not yet
  verified. No platform is claimed until it has been built and exercised.

Read `PLAN.md` for the verified NimUI capabilities/limitations and `ROADMAP.md`
for the database expansion order.

## Quick start (macOS)

Requirements: Nim ≥ 2.2, nimble, NimPacker, git, Homebrew, SDL3, plus the
pinned native libraries for the optional libSQL and DuckDB drivers.

```sh
nimble install --depsOnly -y    # NimUI, libsql, duckdb + exact Pixie stack
nimble vendorLibs               # downloads liblibsql.dylib and libduckdb.dylib into build/vendor/
brew install sdl3               # system dependency
nimble macos                    # nimpacker build -> build/macos/Release/Tabora.app
open build/macos/Release/Tabora.app
```

If GitHub is slow, run the download commands behind your local proxy (for
example with `http_proxy=http://127.0.0.1:7897 https_proxy=http://127.0.0.1:7897`).
To use libraries installed elsewhere, set `TABORA_LIBSQL_LIB` and
`TABORA_DUCKDB_LIB` to the directories containing the shared library (DuckDB
also needs `duckdb.h` there). `config.nims` passes those paths to the compiler;
`nimpacker/post_build.nims` bundles the dylibs into `Contents/Frameworks` of
the macOS `.app`.

NimPacker builds a self-contained macOS application bundle with resources, app
icon and `libSDL3.dylib` inside `Contents/`, ad-hoc signed by
`nimpacker/post_build.nims`. The direct command is:

```sh
nimpacker build --target macos --release --icon=resources/icons/128/sqlite.png
```

To package a `.dmg`, run `nimpacker pack --target macos --release
--icon=resources/icons/128/sqlite.png` (requires `create-dmg`).

Open `examples/shop.db` (recreate it with `nimble sampleDb` if needed)
to explore the demo schema: tables, views, indexes and a trigger.

### Running without NimPacker

Raw `nim c -r src/tabora.nim` does **not** work on macOS: Nim's `-r` runner
clears `DYLD_LIBRARY_PATH`, so the child process cannot find Homebrew's
`libSDL3.dylib`. Compile and run as two steps instead:

```sh
nim c -d:release src/tabora.nim
DYLD_LIBRARY_PATH="$(brew --prefix sdl3)/lib" ./src/tabora
```

If Homebrew is installed elsewhere, point `SDL_LIB` at the folder containing
`libSDL3.dylib`:

```sh
SDL_LIB="/custom/prefix/lib" nimble macos
```

Linux: install SDL3 and SQLite through the distribution and set `SDL_LIB` if the
loader cannot find `libSDL3.so`. Windows: provide `SDL3.dll` and `sqlite3.dll`
(official SQLite prebuilt binaries) next to the executable or on `PATH`. The
application code itself is platform-neutral.

## Tests

```sh
nimble sampleDb   # recreate examples/shop.db from examples/sample.sql
nimble test
```

`nimble test` builds and runs the headless suite in `tests/` against real
SQLite, libSQL and DuckDB databases, covering all three tested drivers, SQL
parsing/highlighting, script execution, CSV/SQL import/export, UI flows,
large-table paging, window lifecycle and rendering. `tests/turso_test.nim`
covers Turso credential storage permissions, secret redaction, URL/token
validation, explicit driver errors and the no-fallback open path without
contacting a remote server. `tests/turso_cloud_test.nim` is the remote
capability gate: it prints a skip line under `nimble test` unless credentials
are present, and runs the full connect/schema/SQL/paging/transaction/error and
headless UI checks via:

```sh
TURSO_URL="libsql://your-db.turso.io" TURSO_TOKEN="..." nimble testCloud
```

The same gate can run against a local `sqld` with `--auth-jwt-key-file`; set
`TURSO_EXPIRED_TOKEN` and `TURSO_READONLY_TOKEN` to include expiry and read-only
write-rejection checks, or `TURSO_LOCAL_NOAUTH=1` for an auth-less dev server.

Each test prints its own assertions as it runs.

Native screenshots can be produced without screen-recording permission:

```sh
TABORA_DEMO_DB="$PWD/examples/shop.db" \
TABORA_SCREENSHOT=/tmp/tabora.png \
build/macos/Release/Tabora.app/Contents/MacOS/tabora
```

`TABORA_DEBUG=1` prints the detected backing scale.

## Architecture

```
src/tabora.nim              composition root, resource roots, window loop
src/app/application.nim     actions and UI↔database orchestration
src/app/state.nim           application state (no NimUI imports)
src/app/recent.nim          recent databases + preferences + SQL history (JSON)
src/app/turso_credentials.nim  Turso URL/token store (owner-only permissions, secret redaction)
src/app/sql_text.nim        SQL statement splitting and statement-at-caret
src/app/sql_highlight.nim   SQL tokenizer → NimUI styled text spans
src/app/security_scoped_bookmarks.nim  macOS security-scoped file bookmarks
src/database/               driver contract, capabilities, shared values/schema, records
src/database/csv.nim        CSV encoding/parsing helpers (pure)
src/database/dump.nim       SQL literal and dump helpers (pure)
src/database/sqlite_sql.nim pure SQL parsing helpers shared by SQLite and libSQL
src/database/factory.nim    driver selection by kind + extension detection (no silent fallback)
src/database/sqlite/        explicit SQLite C API bindings + driver
src/database/libsql/        libSQL local + Turso remote driver on the Nimble `libsql` package
src/database/duckdb/        DuckDB driver on the Nimble `duckdb` package
src/ui/main_window.nim      shell, context menus, Edit commands, SQL gutter and view updates
src/ui/grid.nim             dense TableView construction
src/ui/dialogs.nim          form/about/help dialogs
src/ui/theme.nim            Tabora CSS overrides (regular + bold UI font, monospace SQL)
tests/                      real-database, lifecycle, scale and headless rendering tests
tabora.nimble               build dependencies, app metadata, `vendorLibs`, `nimble sampleDb`, `nimble test` and `nimble macos` tasks
nimpacker/                  NimPacker metadata and macOS post-build resource/SDL3/dylib bundling
```

Rules kept by the code:

- `ui/` never imports any database driver; `database/` never imports UI.
- User values are bound with the active driver's parameterized-bind API; identifiers are quoted.
- Driver failures become explicit `DbError`s with code/message/SQL; Turso auth tokens are
  redacted from those messages and never stored in application state or logs.
- `DriverCapabilities` gates engine-specific actions in the UI; missing features are disabled or
  reported explicitly rather than silently falling back to SQLite semantics.
- Writes stay in an explicit transaction; Save commits, Revert rolls back.
- Large tables use a hybrid pager: 200 rows per page, Prev/Next page navigation,
  and scroll-near-the-end appends the next page. Filtering resets the loaded
  window. Arbitrary SQL results are capped at 2,000 rows. Loaded pages are kept
  in memory until the table/query is reset.
- Grid cells do not wrap and clip to their column width; Tabora shows a
  160-character, single-line preview while the full value stays in the database
  and in the Edit Cell dialog.
- Workspace tab pages fill `tabview-content` edge-to-edge via `no-padding
  no-border` on `workspaceTabs`, overriding HaxeUI/NimUI's default padded and
  bordered tab panel.
- Splitter grippers override HaxeUI/NimUI's default transparent gripper style
  with a visible idle background (`#ececec`) and hover (`#e3e9f0`) / drag
  (`#d6e0ea`) tints matching the rest of the desktop theme.

## Shortcuts and editing

| Action | Shortcut |
|---|---|
| Open database / New database | `Ctrl+O` / `Ctrl+N` |
| Save changes / Revert changes | `Ctrl+S` / `Ctrl+R` |
| Close database / Exit | `Ctrl+W` / `Ctrl+Q` |
| Refresh | `F5` |
| Database Structure / Browse Data / Execute SQL | `Ctrl+1` / `Ctrl+2` / `Ctrl+3` |
| Execute SQL: run selection, or statement at cursor | `Ctrl+Enter` |
| Execute SQL: run all statements as a script | `Ctrl+Shift+Enter` |

On macOS the labels show `Cmd+`, which NimUI maps to the same modifier. `File > Open
Database Read-Only...` has no shortcut.

The Edit menu drives the focused text input (Undo, Redo, Cut, Copy, Paste, Select
All are enabled/disabled from focus, selection and undo history). In Execute SQL,
SQL is syntax-highlighted in a monospace editor with a line-number gutter; long
statements run on a worker thread behind a progress dialog whose Cancel invokes
the active driver's interrupt (`sqlite3_interrupt` / `duckdb_interrupt`, disabled
for libSQL 0.3.4), and the History button lists the last 20 distinct statements.
Closing the window with uncommitted changes prompts Save/Revert/Cancel. Right-click a
sidebar object for Browse, Copy Name, Copy CREATE SQL, Rename/Edit and Drop, or a
grid cell for Edit Cell, Set NULL, Insert/Delete Row and Copy Cell; schema edits are
applied in a savepoint and stay part of the transaction until Save/Revert.

## Icons and font

- Oxygen Icons — LGPL-3.0+; see `resources/icons/ATTRIBUTION.md` and
  `resources/licenses/OXYGEN-COPYING.txt`. 2× variants are stored as
  `name@2x.png` next to logical icons.
- Source Sans 3 Regular + Bold — SIL OFL 1.1; see `resources/fonts/`.
- HaxeUI/NimUI theme assets (CSS, images, English locale strings, Roboto
  font) embedded by NimUI — HaxeUI MIT, Roboto SIL OFL 1.1; see
  `resources/licenses/HAXEUI-MIT.txt` and `resources/licenses/Roboto-OFL.txt`.
- NimUI (MIT), Pixie stack (MIT), SDL3 (zlib), SQLite (public domain),
  `libsql-nim` / `libsql-c` (MIT), `duckdb-nim` / DuckDB (MIT).

## License

Application code: MIT. Third-party assets retain their own licenses as above.
