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
- **libSQL, DuckDB, Turso**: planned, **not implemented and not claimed**.
  See `ROADMAP.md`. Each will be a separate driver and must pass the same
  real-database test gates before it is called supported.
- Platforms: **macOS arm64 verified** in this workspace, including a packaged
  `Tabora.app` bundle. Linux and Windows builds are expected but not yet
  verified. No platform is claimed until it has been built and exercised.

Read `PLAN.md` for the verified NimUI capabilities/limitations and `ROADMAP.md`
for the database expansion order.

## Quick start (macOS)

Requirements: Nim ≥ 2.2, nimble, NimPacker, git, Homebrew, SDL3.

```sh
nimble install --depsOnly -y    # NimUI (pinned commit) + exact Pixie stack
brew install sdl3               # system dependency
nimble macos                    # nimpacker build -> build/macos/Release/Tabora.app
open build/macos/Release/Tabora.app
```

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

`nimble test` builds and runs the headless suite in `tests/` against a real
SQLite database, covering the driver, SQL parsing/highlighting, script
execution, CSV/SQL import/export, UI flows, large-table paging, window
lifecycle and rendering. Each test prints its own assertions as it runs.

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
src/app/sql_text.nim        SQL statement splitting and statement-at-caret
src/app/sql_highlight.nim   SQL tokenizer → NimUI styled text spans
src/app/security_scoped_bookmarks.nim  macOS security-scoped file bookmarks
src/database/               driver contract, shared values/schema, records
src/database/csv.nim        CSV encoding/parsing helpers (pure)
src/database/dump.nim       SQL literal and dump helpers (pure)
src/database/sqlite/        explicit SQLite C API bindings + driver
src/ui/main_window.nim      shell, context menus, Edit commands, SQL gutter and view updates
src/ui/grid.nim             dense TableView construction
src/ui/dialogs.nim          form/about/help dialogs
src/ui/theme.nim            Tabora CSS overrides (regular + bold UI font, monospace SQL)
tests/                      real-database, lifecycle, scale and headless rendering tests
tabora.nimble               build dependencies, app metadata, `nimble sampleDb`, `nimble test` and `nimble macos` tasks
nimpacker/                  NimPacker metadata and macOS post-build resource/SDL3 bundling
```

Rules kept by the code:

- `ui/` never imports SQLite; `database/` never imports UI.
- User values are bound with `sqlite3_bind_*`; identifiers are quoted.
- SQLite errors become explicit `DbError`s with code/message/SQL.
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
statements run on a worker thread behind a progress dialog whose Cancel calls
`sqlite3_interrupt`, and the History button lists the last 20 distinct statements.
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
- NimUI (MIT), Pixie stack (MIT), SDL3 (zlib), SQLite (public domain).

## License

Application code: MIT. Third-party assets retain their own licenses as above.
