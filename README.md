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

Requirements: Nim ≥ 2.2, git, Homebrew, SDL3.

```sh
scripts/setup.sh                 # pinned NimUI 3c6a85c + Pixie stack + local bugfix patches
brew install sdl3                # system dependency
scripts/build.sh
scripts/run.sh
```

NimUI is now a proper package (`src/nimui.nim` umbrella + `src/nimui/…`) and
Tabora uses the unified `import nimui` API where the umbrella covers the
components it needs (the rest use `import nimui/<module>`).

To build a self-contained macOS application bundle (resources, app icon and
`libSDL3.dylib` inside `Contents/`, ad-hoc signed):

```sh
scripts/package_macos.sh
open dist/Tabora.app
```

Open `examples/shop.db` (create it with `scripts/make_sample_db.sh` if needed)
to explore the demo schema: tables, views, indexes and a trigger.

### Running without the scripts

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
SDL_LIB="/custom/prefix/lib" scripts/run.sh
```

Linux: install SDL3 and SQLite through the distribution and set `SDL_LIB` if the
loader cannot find `libSDL3.so`. Windows: provide `SDL3.dll` and `sqlite3.dll`
(official SQLite prebuilt binaries) next to the executable or on `PATH`. The
application code itself is platform-neutral.

## Tests

```sh
scripts/run_all.sh
```

- `tests/db_test.nim` — real SQLite file: schema metadata, parameters, paging,
  CRUD, transactions, error paths, query caps, prepared-statement cache,
  read-only/URI/busy-timeout opens, query timeout and cross-thread interrupt,
  and reopening.
- `tests/recent_test.nim` — recent databases and SQL history stored as JSON,
  ordering, deduplication, caps, stale-entry pruning and clearing.
- `tests/sql_text_test.nim` — SQL splitting and statement-at-caret, including
  comments, quoted semicolons and trigger bodies with `CASE ... END`.
- `tests/sql_highlight_test.nim` — SQL tokenizer spans for keywords, strings,
  comments, numbers, parameters, operators and quoted identifiers.
- `tests/streaming_test.nim` — chunk-boundary tests for the streaming CSV parser
  and SQL script splitter, encoding conversion and CSV column mapping.
- `tests/sql_script_test.nim` — Execute All multi-statement scripts, per-statement
  classification, rollback atomicity, explicit transactions and read-only mode.
- `tests/import_export_test.nim` — CSV and SQL dump export/import round trip
  through the real application and SQLite, including transaction semantics,
  multi-chunk tables, foreign-key ordering and ignored transaction commands,
  plus CSV type inference and headerless imports.
- `tests/import_export_gui_test.nim` — native file-dialog hooks, import forms,
  export menu enablement, cancellation, CSV/SQL GUI import/export flows and
  chunked progress/cancel for large operations.
- `tests/schema_ui_test.nim` — rename/edit/drop of tables, views, indexes and
  triggers, savepoint rollback on error, revert and clipboard copy.
- `tests/app_integration_test.nim` — opens the real sample database through the
  application controller, checks the sidebar/filter/grid wiring and executes SQL.
- `tests/long_text_ui_test.nim` — 300 rows of ~15 KB text: grid previews stay
  short, rows stay single-line, and scrolling offsets 500–50000 complete quickly.
- `tests/hybrid_browse_test.nim` — 240-row `events` table with 50-row pages:
  scroll appends pages, Prev/Next navigate and fetch on demand, pager labels,
  row numbers and loaded-window state stay consistent.
- `tests/large_table_test.nim` — 100,000-row table: page-load latency, RSS stays
  bounded, and the UI page/window realizes only visible rows.
- `tests/polish_ui_test.nim` — context menus and dismissal, SQL gutter scroll
  sync, history popup, tab shortcuts, current-statement execution and Edit-menu
  undo/redo/cut/copy/paste/select-all commands.
- `tests/window_lifecycle_test.nim` — window-close guard for uncommitted
  changes (Save/Revert/Cancel prompt) and rebuilding the UI after a display
  scale change while preserving database/SQL state.
- `tests/render_test.nim` — headless render at 1200×800, including edge-to-edge
  workspace tab pages and splitter gripper idle/hover/down state checks.
- `tests/render_hidpi_test.nim` — 2× render at 2400×1600 and 1800×1200 using
  NimUI's upstream UI scale and `@2x` icon assets.

Native screenshots can be produced without screen-recording permission:

```sh
TABORA_DEMO_DB="$PWD/examples/shop.db" \
TABORA_SCREENSHOT=/tmp/tabora.png \
DYLD_LIBRARY_PATH="$(brew --prefix sdl3)/lib" build/tabora
```

`TABORA_DEBUG=1` prints the detected backing scale.

## Architecture

```
src/tabora.nim              composition root, resource roots, UI scale, window loop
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
src/ui/main_window.nim      shell, context menus, SQL gutter and view updates
src/ui/grid.nim             dense TableView construction
src/ui/dialogs.nim          form/about/help dialogs
src/ui/theme.nim            Tabora CSS overrides (regular + bold UI font, monospace SQL)
tests/                      real-database, lifecycle, scale and headless rendering tests
patches/                    remaining local NimUI bugfix patches for the pinned 3c6a85c
scripts/package_macos.sh    macOS .app bundle (resources, icon, SDL3)
```

Rules kept by the code:

- `ui/` never imports SQLite; `database/` never imports UI.
- User values are bound with `sqlite3_bind_*`; identifiers are quoted.
- SQLite errors become explicit `DbError`s with code/message/SQL.
- Writes stay in an explicit transaction; Save commits, Revert rolls back.
- Large tables use a hybrid pager: 200 rows per page, Prev/Next page navigation,
  and scroll-near-the-end appends the next page. Filtering resets the loaded
  window. Arbitrary SQL results are capped at 2,000 rows. Loaded pages are kept
  in memory until the table/query is reset (see known performance limitations).
- Grid cells show a 160-character, single-line preview; the full value stays in
  the database and in the Edit Cell dialog. Cells clip to their column width.
- Workspace tab pages fill `tabview-content` edge-to-edge via `no-padding
  no-border` on `workspaceTabs`, overriding NimUI's default padded/bordered tab
  panel (upstream issue #3).
- Splitter grippers use a visible idle background (`#ececec`) with hover
  (`#e3e9f0`) and drag (`#d6e0ea`) tints matching the rest of the desktop theme
  (upstream issue #4).

## Shortcuts, context menus and editing

- `Ctrl+O` / `Ctrl+N` open or create a database; `File > Open Database
  Read-Only...` opens without write access; `Ctrl+S` saves, `Ctrl+R` reverts,
  `Ctrl+W` closes and `Ctrl+Q` exits. `F5` refreshes. (On macOS the labels show
  `Cmd+` and NimUI maps Command to the same toolkit modifier.)
- `Ctrl+1` / `Ctrl+2` / `Ctrl+3` switch between Database Structure, Browse Data
  and Execute SQL.
- The Edit menu drives the focused text input: Undo, Redo, Cut, Copy, Paste and
  Select All are enabled/disabled with focus, selection and undo history.
  Programmatic SQL loads reset the caret and undo history.
- In Execute SQL, `Ctrl+Enter` runs the selected text if there is a selection,
  otherwise the single statement containing the cursor. `Ctrl+Shift+Enter` or
  `Execute All` runs every statement in the selection/editor as a script, with
  per-statement classification before execution. SQL keywords, strings,
  comments, numbers, parameters and operators are syntax-highlighted as you
  type through NimUI styled text spans (`setStyleSpans`); the SQL editor and
  gutter use a monospace font. Long-running interactive statements run on a
  worker thread and show a progress dialog whose Cancel button calls
  `sqlite3_interrupt`. The `History` button opens the last 20 distinct
  statements (persisted in the config directory).
- Closing the native window with uncommitted changes uses the same
  Save/Revert/Cancel prompt as File > Exit (`options.onCloseRequest`).
- Browse data has a per-column filter selector, sort selector (ASC/DESC) and
  free-text filter. Right-click a sidebar table/view/index/trigger for Browse,
  Copy Name, Copy CREATE SQL, Edit/Rename, Add/Rename/Drop Column (tables) and
  Drop. Schema edits are applied inside a savepoint and remain part of the
  current transaction until Save/Revert.
- Right-click a browse grid cell for Edit Cell, Set NULL, Insert/Delete Row and
  Copy Cell; destructive/unavailable actions are disabled on read-only views.
- `File > Import CSV...`, `Import SQL...`, `Export Table as CSV...` and
  `Export Database as SQL...` operate on the open database through the normal
  transaction model. CSV import shows a preview and supports delimiter,
  encoding, header/type inference and column mapping; CSV export supports table
  selection, delimiter, header and encoding; SQL export supports
  schema/data/selective-table modes. CSV/SQL imports stream chunks from disk,
  and all large operations run in UI slices with a progress dialog and Cancel;
  cancelled imports roll back their savepoint and exports remove their
  temporary output.

## HiDPI on macOS/Retina

NimUI 3c6a85c handles HiDPI upstream: the SDL3 window is created with
`WINDOW_HIGH_PIXEL_DENSITY`, the renderer draws at backing-store pixel size,
mouse coordinates are converted from window points to backing pixels, and one
UI scale is applied to CSS `px` values, theme variables, XML dimensions, inline
styles and bitmaps. Tabora sets `options.minWidth/minHeight = 900/600`, sizes
programmatic dimensions with `px()` from `nimui/styles/composite_style_sheet`,
and ships `name@2x.png` Oxygen artwork next to each logical icon so NimUI picks
the 2× file on high-density displays. No HiDPI patch is needed any more.

Grid cells no longer wrap (NimUI clips table cells to one line), and Tabora
still caps previews at 160 single-line characters for very wide values; the
full value stays in the database and the Edit Cell dialog. The window minimum is
enforced by NimUI from the toolkit options.

When the window moves to a display with a different scale, NimUI re-applies the
theme and calls `options.onScaleChanged`. Tabora re-applies its custom CSS and
rebuilds the main window at the new scale, preserving the open database, current
table, SQL editor text/result, active tab and sidebar visibility; open dialogs
are in-window modals and should be completed/closed before moving displays.

## Known performance limitations

- **Browse grid memory growth on very large tables** — incremental page append
  keeps all loaded pages in `app.state.browse.rows`, `browseGridModel.rows` and
  the grid `ArrayDataSource`; scrolling through a 100k-row table can grow RSS by
  hundreds of MB. Wide tables (many columns) also have higher per-scroll
  validation cost because every visible cell is a NimUI widget. Tracked in
  [#1](https://github.com/bung87/Tabora/issues/1).
- **SQL editor highlighting on large files** — syntax highlighting and the
  gutter update re-scan the full document synchronously on every edit, and
  NimUI styled spans / text validation / undo snapshots are full-document too;
  files of thousands of lines can lag per keystroke. Tracked in
  [#2](https://github.com/bung87/Tabora/issues/2).

## Known NimUI limitations

- In-window menu bar, not an OS-native menu bar. NimUI has no native menu hook
  for the sdl + pixie backend (maintainer response: not planned), so this
  remains a documented framework limitation.
- Single native window; dialogs are in-window modals. Multi-window support is
  planned upstream but needs deeper changes.
- No column resizing or column reordering APIs in `header`/`tableview`;
  columns use computed starting widths.
- No native accessibility API (roles/labels/VoiceOver bridge on sdl + pixie).
  NimUI's DOM backend emits ARIA attributes, but the native backend does not.
- Tabora still uses explicit Edit Cell dialogs and a compact `#` column for
  row numbers. NimUI now supports editable table cells via item-renderer
  templates and a synchronized row-header widget (`newRowHeader`), so these
  are Tabora's choices rather than framework limitations.

Local bugfix patches still carried in `patches/` for pinned NimUI `3c6a85c`
(upstream fixes not yet merged):

- `nimui-focus-dispose.patch` — focus manager retains a disposed focused
  component; opening a dialog after closing one can SIGSEGV.
- `nimui-messagebox-close.patch` — `MessageBoxBase` never wires
  `EventDialogClosed` to `onClosedCallback`, so `messageBox` callbacks do not
  run.
- `nimui-menubar-hover.patch` — switching top-level menus can leave a stale
  `:hover` state on the previous menu button.
- `nimui-dialog-later-dispose.patch` — guard deferred dialog centering callbacks
  and double-close after disposal.
- `nimui-textfield-click.patch` — clicks on an overlapping popup menu/modal
  are routed to a text field underneath, resetting the caret/selection before
  Edit-menu Cut/Copy/Paste runs.
- `nimui-splitter-hover.patch` — splitter grippers track `:hover` from pointer
  enter/leave instead of only adding it after a drag, and resync the pointer
  flag on release so hover clears reliably.

Upstream tracking for these and related issues:

- [nimui#1](https://github.com/ghazalialshafi/nimui/issues/1) — tooltip
  use-after-dispose; verified fixed in `3c6a85c` and closed.
- [nimui#2](https://github.com/ghazalialshafi/nimui/issues/2) — focus disposal,
  messageBox close bridge, menubar hover and deferred dialog callbacks (first
  four local patches above).
- [nimui#3](https://github.com/ghazalialshafi/nimui/issues/3) — default
  `tabview-content` white padded frame (worked around in Tabora with
  `no-padding no-border`).
- [nimui#4](https://github.com/ghazalialshafi/nimui/issues/4) — default splitter
  gripper transparent idle background vs filled hover/down (worked around in
  Tabora's theme).
- [nimui#5](https://github.com/ghazalialshafi/nimui/issues/5) — splitter gripper
  `:hover` tracking and clearing (`nimui-splitter-hover.patch`).
- [nimui#6](https://github.com/ghazalialshafi/nimui/issues/6) — text-field mouse
  down resets selection under overlapping popups/modals
  (`nimui-textfield-click.patch`).

Upstream now provides HiDPI scaling, styled text spans / syntax highlighting,
native bold fonts with a Bold sibling, monospace fallbacks, select-all /
undo / redo, close-request callbacks, scale-change callbacks and dirty-rectangle
rendering; the former `nimui-hidpi`, `nimui-text-colors` and
`nimui-tooltip-dispose` patches were removed.

## Icons and font

- Oxygen Icons — LGPL-3.0+; see `resources/icons/ATTRIBUTION.md` and
  `resources/licenses/OXYGEN-COPYING.txt`. 2× variants are stored as
  `name@2x.png` next to logical icons for NimUI's HiDPI asset selection.
- Source Sans 3 Regular + Bold — SIL OFL 1.1; see `resources/fonts/`.
- NimUI (MIT), Pixie stack (MIT), SDL3 (zlib), SQLite (public domain).

## License

Application code: MIT. Third-party assets retain their own licenses as above.
