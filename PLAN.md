# Tabora — Implementation Plan

Status: **Phase 1 verified; SQLite MVP and Milestone 5 polish implemented.**
libSQL, DuckDB and Turso are planned but **not implemented or claimed** yet.
See `ROADMAP.md` for the database expansion order.

Tabora is a native desktop database browser/editor built with **NimUI** (Nim port of HaxeUI).
Rendering is SDL3 + Pixie (CPU raster). It is not a web app and has no browser UI.

---

## 1. Phase 1 — Framework verification (completed)

### 1.1 What was verified

| Item | Result |
|---|---|
| Repository inspected | `ghazalialshafi/nimui` at commit `cb8db94` (`v0.1.0-pre`, 2026-12-14) |
| Nim version | 2.2.12 (arm64) |
| Native dependencies | Pixie stack pinned by `tools/setup_deps.sh`; SDL3 3.4.22 installed via Homebrew |
| macOS arm64 build | **Passed**: `nim c -d:release --noNimblePath examples/hello/hello.nim` |
| Native window | **Passed**: the hello window started and stayed in the SDL event loop |
| HiDPI/Retina | Upstream NimUI 0.1 does not scale CSS/layout for backing pixels. A documented local patch adds high-density SDL windows, backing-pixel mouse mapping, CSS/UI scaling, 2× icons and a text-input size sync. Verified at 2× on macOS (screen 2400×1600 for a 1200×800-point window). |
| Headless rendering | **Passed**: Pixie `renderScreen` renders the component tree without a window |
| Platform status in upstream | Only Linux x64 is listed as tested by upstream; macOS was verified for this project. Windows remains unverified. |

Build notes:

- NimUI is not yet installable with Nimble. It is vendored under `.deps/nimui` and pinned by
  `scripts/setup.sh`.
- The native binary loads `libSDL3.dylib` / `libSDL3.so` / `SDL3.dll` at runtime.
  On macOS: `DYLD_LIBRARY_PATH=/opt/homebrew/lib` unless SDL3 is in a system loader path.
- Compile with `--noNimblePath` and `-mm:arc`, as required by NimUI.

### 1.2 NimUI capabilities confirmed in source

- XML → component tree at runtime (`fromString`), or programmatic constructors.
- CSS engine with variables, classes, pseudo-states and theme switching (`default`, `dark`).
- Layouts: `vbox`, `hbox`, `grid`, `box`, `splitter`, `scrollview`, absolute and virtual layouts.
- Components: `menubar` / `menu` / `menuitem`, toolbar-style buttons with `icon` and `tooltip`,
  `tabview`, `treeview`, `tableview`, `textfield`, `textarea`, `dropdown`, `checkbox`,
  `dialog`, `messagebox`, `label`, `image`, `progress`, `rule`.
- `tableview` is virtualised, supports columns, sorting, selection, horizontal/vertical scrolling.
- `treeview` supports expand/collapse, icons, node selection and programmatic nodes.
- `splitter` supports a resizable horizontal sidebar.
- Native file dialogs via SDL3 (`requestFileDialog`), including open/save filters.
- SVG and PNG decode through Pixie; Oxygen PNG artwork works unchanged.
- Tooltips through the `tooltip` property.
- Keyboard events on components; text fields handle editing, selection and clipboard shortcuts.
- Native `MessageBox` for errors, confirmations and information.

### 1.3 NimUI limitations relevant to Tabora

These are framework limitations, not hidden by Tabora:

1. **No native menu bar.** `menubar` is an in-window component. It looks like a desktop menu bar
   and opens real popup menus, but it is not an OS menu bar.
2. **No syntax highlighting in `textarea` upstream.** Tabora's local
   `patches/nimui-text-colors.patch` adds rune-indexed color spans to the pixie
   editor; `src/app/sql_highlight.nim` tokenizes SQL and the Execute SQL editor
   colors keywords, strings, comments, numbers, parameters and operators.
3. **No built-in cell editing in `tableview`.** Cells are labels. Tabora implements explicit
   edit dialogs and parameterized `UPDATE` statements instead.
4. **No row header widget.** The browse grid uses a synthetic `#` column for row numbers.
5. **No undo/redo or select-all API** for text inputs. Edit-menu items that need these APIs are
   disabled rather than faked. Native text fields still support Ctrl/Cmd+C/X/V/A while focused.
6. **Native font support is limited.** Pixie has no bold face and NimUI ships a proprietary Arial
   file. Tabora bundles a freely licensed UI font and uses a single regular weight.
7. **Only one window** in the SDL backend; dialogs are in-window modal components.
8. **Whole-window redraw while animating.** Tabora avoids decorative animation.
9. **No nimble package.** The app carries a pinned NimUI checkout and local path config.
10. **No close hook.** Unsaved edits are protected by an explicit transaction; exiting the process
    makes SQLite roll it back. Tabora shows the uncommitted state in the status bar.
11. **No upstream HiDPI/layout scale.** NimUI rendered logical pixels at 1×; macOS then scaled the
    window, making text blurry. Tabora carries a small compatibility patch
    (`patches/nimui-hidpi.patch`) that adds backing-store sizing, scaled CSS/theme values,
    mouse-coordinate conversion, 2× icons and a minimum window size. The backend text input
    also had a stale default 200×100 editor size that painted a white rectangle outside the
    Filter field; the patch keeps its size in sync with the component layout.
12. **No built-in single-line/clipped grid cells.** TableView's default labels wrapped long
    values into multi-line rows; a real 8,556-row database with 1–9 KB JSON documents in
    `_json` froze while scrolling at offset 1000. Tabora truncates grid previews to 160
    characters and the compatibility patch makes grid cells non-wrapping and clipped to
    their column width (ordinary labels still wrap). Full values remain in the app state
    and the Edit Cell dialog.
13. **No dynamic DPI migration.** The scale is chosen at startup; moving the window between
    displays with different pixel densities requires a restart.
14. **No column resizing or column reordering** in `header`/`tableview`. Columns use computed
    starting widths; changing this requires upstream support or replacing the grid component.
15. **No accessibility API** (roles, labels, screen-reader/VoiceOver bridge). Labels and tooltips
    are visible and keyboard shortcuts cover the main actions, but a native accessibility pass is
    blocked on NimUI support.

### 1.4 Dependencies and licenses

- NimUI: MIT; port of HaxeUI (MIT). Local documented patches in `patches/` cover HiDPI/text
  layout, menu hover, tooltip/focus disposal, message-box close callbacks and related fixes.
- Pixie stack: MIT (fetched by NimUI's setup script).
- SDL3: zlib. Linked dynamically as a system dependency in development builds; the macOS
  `.app` bundle script copies `libSDL3.dylib` and its license into the bundle.
- Oxygen Icons: LGPL-3.0+; attribution and license are in `resources/icons/`. Index, trigger and
  filter icons are documented user-provided SVG-derived artwork.
- Bundled UI font: SIL Open Font License 1.1; license text is in `resources/fonts/`.
- SQLite: public domain.

---

## 2. Product shape

### 2.1 Window

- Default 1200 × 800, minimum 900 × 600.
- In-window menu bar ≈ 28 px, toolbar ≈ 40 px, status bar ≈ 24 px.
- Left sidebar starts at 240 px and is resizable with a splitter.
- Central workspace uses standard tabs:
  1. Database Structure
  2. Browse Data
  3. Execute SQL

### 2.2 Visual language

- Light neutral-gray shell (`#ececec`–`#f5f5f5`), white data panels.
- 1 px separators, square or 2 px corners, no cards, no gradients on panels.
- Compact controls: 4/8/12/16 px spacing scale.
- 12–13 px table text; 13 px body text.
- Oxygen icons: 16 px menus/sidebar, 22 px toolbar, 48 px application/database identity.

### 2.3 Information architecture

- Menus: File, Edit, View, Tools, Help.
- Toolbar groups: file actions | refresh | schema actions | SQL.
- Sidebar: Database → Tables / Views / Indexes / Triggers.
- Status bar: filename · connection · current table · record count · modification state.

---

## 3. Architecture

```
src/
  tabora.nim                    application entry point
  app/
    application.nim             composition root + SQLite actions
    state.nim                   UI-independent application state
    recent.nim                  recent databases, preferences, SQL history (JSON)
    sql_text.nim                SQL splitting and statement-at-caret helpers
    security_scoped_bookmarks.nim  macOS security-scoped file bookmarks
  database/
    types.nim                   DbValue, schema, query result, DbError
    driver.nim                  small driver contract (4 future targets)
    identifiers.nim, records.nim  shared SQL construction helpers
    csv.nim                     CSV encode/parse helpers
    dump.nim                    SQL literal/dump helpers
    sqlite/
      raw.nim                   explicit SQLite C API bindings
      driver.nim                SQLite driver: open/query/schema/transactions
  ui/
    main_window.nim             shell construction + view updates + context menus
    theme.nim                   Tabora CSS overrides
    grid.nim                    QueryResult → TableView data mapping
    dialogs.nim                 edit/create/error dialogs
    scale.nim                   HiDPI layout/icon scaling
resources/                      icons, font, licenses
patches/                        documented local NimUI compatibility/bugfix patches
tests/
  db_test.nim                   real SQLite integration tests
  recent_test.nim               recent databases + SQL history persistence
  sql_text_test.nim             statement splitting + cursor statement selection
  import_export_test.nim        CSV/SQL dump import/export (FKs, chunking)
  schema_ui_test.nim            view/index/trigger/table edit/drop/revert
  app_integration_test.nim      real database through the application controller
  long_text_ui_test.nim         300 rows of ~15 KB text: row height + scroll regression
  hybrid_browse_test.nim        pager + scroll-append behavior on a 240-row table
  large_table_test.nim          100k rows: latency, RSS and bounded UI loading
  polish_ui_test.nim            context menus, gutter, history, shortcuts
  render_test.nim               headless UI render smoke test (1x)
  render_hidpi_test.nim         headless UI render smoke test (2x)
examples/
  sample.sql                    demo schema/data (scripts/make_sample_db.sh)
scripts/
  setup.sh, build.sh, run.sh, make_sample_db.sh, run_all.sh, package_macos.sh
```

Rules enforced by the implementation:

- UI code never imports SQLite bindings.
- Database code never imports UI modules.
- Every user value is bound with `sqlite3_bind_*`; identifiers are quoted separately.
- Every SQLite failure becomes an explicit `DbError` with the SQLite message and code.
- Large tables use `LIMIT/OFFSET` pages with a hybrid interaction: Prev/Next navigate pages
  (fetching on demand) while scrolling near the end appends the next page to the grid.
  Filtering and table switches reset the loaded window; arbitrary SQL results are capped at
  2,000 rows.
- Grid cells are single-line 160-character previews clipped to their column; the full value
  is retained by the application state and used by Edit Cell.
- Writes run inside an explicit transaction. The status bar distinguishes:
  - `Read-only / not open`
  - `Saved` (autocommit / no pending transaction)
  - `Modified — uncommitted`
- Save = `COMMIT`; Revert = `ROLLBACK`; both are disabled when there is no pending transaction.

### 3.1 Driver contract

`database/driver.nim` exposes only what all four targets can reasonably provide:

- open / openWithOptions (read-only, URI, busy/query timeout) / close / `isOpen`
- `query(statement, params, maxRows)` → columns, rows, elapsed time, truncated flag
- `execute(statement, params)` → affected rows, last insert rowid
- `isReadOnlyStatement()` and `interrupt()`
- `readSchema()` → tables, views, indexes, triggers, columns, generated/hidden columns, strict/checks/
  collations, expression-index terms, foreign keys
- `begin` / `commit` / `rollback` / `inTransaction`

SQLite is the only implemented driver. libSQL will be a separate driver using libSQL's own
library/API, not a rebranded SQLite driver. DuckDB and Turso will preserve this contract where
their capabilities genuinely match; unsupported operations will be reported explicitly.

---

## 4. SQLite MVP scope

Implemented operations:

- Open an existing database file (read/write or read-only), URI filenames, configurable busy
  and query timeouts.
- Create a new database file.
- Read tables, views, indexes, triggers, columns, primary keys, nullability, defaults, foreign
  keys, generated/hidden columns, STRICT tables, CHECK constraints, collations, expression-index
  terms and virtual-table metadata.
- Structure grid for every table/view.
- Browse a table with paging, filtering, row numbers and scroll.
- Insert a row through a generated form (defaults allowed).
- Edit a field through a parameterized `UPDATE`.
- Delete the selected row after confirmation.
- Execute SQL with bound parameters only where the UI provides values; ad-hoc SQL is executed as
  written, exactly like DB Browser's Execute SQL tab. Execute All runs multi-statement scripts
  with per-statement classification; writes stay in one transaction unless the script has
  explicit transaction control, and runtime errors roll back a transaction started by the script.
- Out-of-process/interrupt cancellation (`sqlite3_interrupt`) and progress-handler query timeouts;
  interactive Execute SQL runs on a worker thread with a cancellable progress dialog; prepared
  statements are cached and the cache is cleared on schema-changing statements.
- Show result grids, status, elapsed time and errors.
- Save and revert uncommitted changes.
- Compact (`VACUUM`) and integrity check (`PRAGMA integrity_check`).
- Recent databases (persisted in the platform config directory).
- Preferences: rows per page, busy timeout, query timeout and default read-only opening
  (persisted).
- SQL editor syntax highlighting (keywords, strings, comments, numbers, parameters and operators)
  with live updates on edit; line-number gutter; execute selection or statement at cursor;
  persisted SQL history.
- Sidebar and grid context menus; keyboard shortcuts matching menu labels.
- Per-column filter selector and ASC/DESC sort selector in Browse Data.
- Structure grid exposes collation, generated/hidden flags, STRICT/VIRTUAL/WITHOUT ROWID
  table metadata and CHECK expressions.
- Schema editing: rename table, add/rename/drop column, edit view/index/trigger SQL via
  drop+recreate in a savepoint, create unique/regular index, create trigger, drop with
  confirmation.
- Streaming CSV import (delimiter, encoding, column mapping, preview, header/headerless,
  optional type inference to INTEGER/REAL/TEXT), CSV export options (table, delimiter,
  header, encoding) and SQL dump options (schema/data/selective tables); imports participate
  in the normal transaction. Large GUI operations run in chunks with a progress dialog,
  Cancel rollback/cleanup and atomic temp-file finalization for exports.

Explicit non-goals for the SQLite MVP:

- Full visual table designer with arbitrary constraint/type rebuilds; column editing supports
  add/rename/drop through SQLite ALTER TABLE and creation uses a column-definition SQL fragment.
- Native OS menu, grid column resizing/reordering and screen-reader accessibility (blocked by
  NimUI 0.1 APIs; documented rather than faked).
- Attachments, encryption and remote database access.
- WITHOUT ROWID editing is detected and disabled unless a single-column primary key exists.
- No binary-cell editor: BLOBs are displayed as `<BLOB n bytes>` and are read-only in the grid.

---

## 5. Database support plan (four targets)

| Target | Status | Approach |
|---|---|---|
| SQLite | Implemented and tested | SQLite C API through explicit Nim bindings |
| libSQL (local) | Not started | Investigate libSQL C API and its SQLite compatibility layer; separate driver and separate dynamic library. Do not silently use system SQLite. |
| DuckDB | Not started | Official DuckDB C API with a pinned library; analytical schema/result UI reuse where semantics match. |
| Turso (remote) | Not started | Must use a supported libSQL/Turso client or protocol library; no hand-written Hrana/HTTP protocol. Network/auth/error semantics documented before claiming support. |

The common UI reuses schema/result models only where capabilities genuinely match. Database-
specific SQL and transaction behavior stays in each driver.

---

## 6. Verification plan

Automated:

- `tests/db_test.nim`: create a real database file, create schema, insert/update/delete, query,
  page/filter, verify schema metadata, verify transaction commit/rollback, verify errors are raised.
- `tests/import_export_test.nim`, `tests/schema_ui_test.nim`, `tests/large_table_test.nim` and
  `tests/polish_ui_test.nim`: import/export round trips, schema editing and revert, 100k-row
  bounded loading, context menus, SQL gutter/history and keyboard shortcuts.
- `tests/render_test.nim`: build the main window with mock data and render it headlessly at
  1200×800 and 900×600; assert that the shell/tabs/sidebar/status bar exist.
- `tests/render_hidpi_test.nim`: headless UI render at 2× (2400×1600 and 1800×1200), writing
  PNGs to `/tmp` for visual inspection without a window.
- `TABORA_SCREENSHOT=/path/to/out.png build/tabora`: capture the native framebuffer at startup.
- `scripts/package_macos.sh`: assemble `dist/Tabora.app`, validate `Info.plist`, ad-hoc sign and
  verify the bundle; smoke-tested by running the bundled executable and writing a screenshot.

Manual on macOS:

- Launch, open the sample database, inspect the tree, switch tabs, browse pages, edit a cell,
  save, revert, run SQL, trigger an error, compact, integrity check.
- HiDPI check: text and 16/22 px Oxygen artwork must be crisp at 2× (verified via a native
  framebuffer screenshot written by `TABORA_SCREENSHOT`).

Cross-platform:

- macOS arm64: verified in this environment.
- Linux x64: build expected (upstream's primary platform); run pending.
- Windows x64: build expected (NimUI uses `SDL3.dll`); run pending.

No platform is called supported until it has been built and exercised.

---

## 7. Acceptance criteria mapping

| Criterion | Status |
|---|---|
| Build with NimUI | Yes (macOS arm64) |
| Retina/HiDPI rendering | Yes, 2× backing store verified; 2× screenshots in `docs/screenshots/` |
| Open a desktop window | Yes |
| Show Tabora interface | Yes |
| Working menu and toolbar | Yes; unsupported Edit items are disabled |
| Sidebar structure | Yes |
| Three workspace tabs | Yes |
| Oxygen icons | Yes |
| Open a real SQLite database | Yes |
| Show real schema and table data | Yes |
| UI/database separation | Yes (`ui/` never imports SQLite) |

Only SQLite is claimed. libSQL, DuckDB and Turso remain roadmap work until each passes the
connection/schema/query/data-operation tests against a real database.
