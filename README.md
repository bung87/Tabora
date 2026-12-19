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
scripts/setup.sh                 # pinned NimUI + Pixie stack + HiDPI patch
brew install sdl3                # system dependency
scripts/build.sh
scripts/run.sh
```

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
  sync, history popup, tab shortcuts and current-statement execution.
- `tests/render_test.nim` — headless render at 1200×800.
- `tests/render_hidpi_test.nim` — 2× render at 2400×1600 and 1800×1200.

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
src/app/security_scoped_bookmarks.nim  macOS security-scoped file bookmarks
src/database/               driver contract, shared values/schema, records
src/database/csv.nim        CSV encoding/parsing helpers (pure)
src/database/dump.nim       SQL literal and dump helpers (pure)
src/database/sqlite/        explicit SQLite C API bindings + driver
src/ui/main_window.nim      shell, context menus, SQL gutter and view updates
src/ui/grid.nim             dense TableView construction
src/ui/dialogs.nim          form/about/help dialogs
src/ui/theme.nim            Tabora CSS overrides
src/ui/scale.nim            HiDPI layout/icon scaling
tests/                      real-database, scale and headless rendering tests
patches/                    local NimUI compatibility/bugfix patches
scripts/package_macos.sh    macOS .app bundle (resources, icon, SDL3)
```

Rules kept by the code:

- `ui/` never imports SQLite; `database/` never imports UI.
- User values are bound with `sqlite3_bind_*`; identifiers are quoted.
- SQLite errors become explicit `DbError`s with code/message/SQL.
- Writes stay in an explicit transaction; Save commits, Revert rolls back.
- Large tables use a hybrid pager: 200 rows per page, Prev/Next page navigation,
  and scroll-near-the-end appends the next page. Filtering resets the loaded
  window. Arbitrary SQL results are capped at 2,000 rows.
- Grid cells show a 160-character, single-line preview; the full value stays in
  the database and in the Edit Cell dialog. Cells clip to their column width.

## Shortcuts, context menus and editing

- `Ctrl+O` / `Ctrl+N` open or create a database; `File > Open Database
  Read-Only...` opens without write access; `Ctrl+S` saves, `Ctrl+R` reverts,
  `Ctrl+W` closes and `Ctrl+Q` exits. `F5` refreshes.
- `Ctrl+1` / `Ctrl+2` / `Ctrl+3` switch between Database Structure, Browse Data
  and Execute SQL.
- In Execute SQL, `Ctrl+Enter` runs the selected text if there is a selection,
  otherwise the single statement containing the cursor. `Ctrl+Shift+Enter` or
  `Execute All` runs every statement in the selection/editor as a script, with
  per-statement classification before execution. SQL keywords, strings,
  comments, numbers, parameters and operators are syntax-highlighted as you
  type. Long-running interactive statements run on a worker thread and show a
  progress dialog whose Cancel button calls `sqlite3_interrupt`. The `History`
  button opens the last 20 distinct statements (persisted in the config
  directory).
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

Upstream NimUI 0.1 always rendered a 1200×800 window into a 1200×800 texture;
macOS then scaled it to a 2400×1600 backing store, which made text and icons
blurry. Tabora applies a small, documented local patch
(`patches/nimui-hidpi.patch`, applied by `scripts/setup.sh`):

1. SDL3 window uses `WINDOW_HIGH_PIXEL_DENSITY` and the real backing-store size.
2. Mouse coordinates are converted from window points to backing pixels.
3. CSS `px` values and theme variables are scaled by the display scale; Tabora
   scales its own fixed dimensions and selects 2× Oxygen artwork.
4. The backend text input keeps its size in sync with the component layout, so
   its white background cannot paint outside the field (this was the rectangle
   covering the bottom of the Filter input).
5. The window minimum is set to 900×600 points.
6. Grid cells do not word-wrap and clip to their column width; `TextDisplay`
   honors `wordWrap` while ordinary labels keep wrapping. Combined with the
   160-character preview in `ui/grid.nim`, this prevents multi-kilobyte JSON
   values from turning rows into huge wrapped blocks and stalling scrolling.
7. Virtual scroll contents keep a zero vertical clip offset because their row
   positions already include the scroll offset. This prevents double-offset
   rendering and blank viewports while scrolling.
8. Mouse-wheel events do not reach roots below a modal overlay. Scrollable
   controls inside the active dialog continue to receive them.
9. Text inputs invalidate the text-input display pipeline instead of the plain
   text-display pipeline, so scrollbar changes reach the editor's `scrollTop`.
10. Clicking a text editor focuses that editor instead of reactivating the
    previously focused field.

The scale is detected at startup. Moving the window to a display with a different
DPI requires restarting the application.

## Known NimUI limitations

- In-window menu bar, not an OS-native menu bar. NimUI 0.1 exposes no native
  menu hook, so this remains a documented framework limitation.
- No SQL syntax highlighting in `textarea` upstream. Tabora carries a local
  `patches/nimui-text-colors.patch` that adds per-span text colors to the
  native editor; the SQL editor colors keywords, strings, comments, numbers,
  parameters and operators as you type.
- No cell-editing widget in `tableview`; Tabora uses explicit edit dialogs.
- No column resizing or column reordering APIs in `header`/`tableview`;
  columns use computed starting widths.
- No accessibility API (roles, labels, VoiceOver/screen-reader bridge).
- No undo/redo or select-all APIs for text inputs; unsupported Edit menu items
  are disabled rather than faked.
- Single native window; dialogs are in-window modals.
- No close callback; uncommitted changes are protected by SQLite transactions,
  and the status bar shows when a transaction is pending.

## Icons and font

- Oxygen Icons — LGPL-3.0+; see `resources/icons/ATTRIBUTION.md` and
  `resources/licenses/OXYGEN-COPYING.txt`.
- Source Sans 3 — SIL OFL 1.1; see `resources/fonts/`.
- NimUI (MIT), Pixie stack (MIT), SDL3 (zlib), SQLite (public domain).

## License

Application code: MIT. Third-party assets retain their own licenses as above.
