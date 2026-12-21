# Tabora — Implementation Plan

Status: **Phase 1 verified; SQLite MVP and Milestone 5 polish implemented.**
Updated to the NimUI revision pinned in `tabora.nimble` (a fork commit from upstream `c0a20d3`:
proper `nimui` package layout with unified `import nimui`, upstream HiDPI, styled text spans,
bold fonts, text edit commands, close/scale hooks, dirty-rectangle rendering, native multi-window
support and merged lifecycle fixes, plus strict Nimble dependency pins and an optional-assets
change so the library installs and compiles without bundling repo assets; Tabora copies the
theme assets it needs under `resources/`). libSQL, DuckDB and Turso are planned but **not
implemented or claimed** yet. See `ROADMAP.md` for the database expansion order.

Tabora is a native desktop database browser/editor built with **NimUI** (Nim port of HaxeUI).
Rendering is SDL3 + Pixie (CPU raster). It is not a web app and has no browser UI.

---

## 1. Phase 1 — Framework verification (completed)

### 1.1 What was verified

| Item | Result |
|---|---|
| Repository inspected | `ghazalialshafi/nimui` at commit `c0a20d3` (native multi-window support, optimized syntax highlighting and merged Tabora lifecycle fixes; previous pin `3c6a85c`, 2026-12-21) |
| Nim version | 2.2.12 (arm64) |
| Native dependencies | Pixie stack pinned in `nimui.nimble` and installed by Nimble; SDL3 3.4.22 installed via Homebrew |
| macOS arm64 build | **Passed**: Tabora builds with `import nimui` via the Nimble package path |
| Native window | **Passed**: 1200×800 window with scale detection, minimum 900×600, close hook |
| HiDPI/Retina | **Upstream**: high-density SDL window, backing-pixel renderer and mouse mapping, UI scale for CSS/theme/XML/bitmaps, `@2x` asset convention, scale-change callback. Verified at 2× on macOS (screen 2400×1600 for a 1200×800-point window). |
| Headless rendering | **Passed**: Pixie `renderScreen` renders the component tree without a window |
| Platform status in upstream | Only Linux x64 is listed as tested by upstream; macOS was verified for this project. Windows remains unverified. |

Build notes:

- NimUI is a Nimble package (`nimui.nimble`, `src/nimui.nim` umbrella and
  `src/nimui/…`). Tabora declares the pinned NimUI commit in `tabora.nimble`;
  `nimble install --depsOnly` installs NimUI and its dependencies, and
  application code uses `import nimui` where the umbrella covers the components
  and `import nimui/<module>` for the rest.
- NimUI does not ship or embed theme assets in installed packages. Tabora copies
  the subset it needs (module XML, `kha_module.xml`, English locale, default/shared/
  atlas styles, Roboto fallback font) into `resources/haxeui-core/` and
  `resources/styles/`, registers its resource root before `app.init`, and is then
  served by NimUI's disk asset lookup (`assetsDirOnDisk`, `<exe dir>/assets`,
  `addAssetRoot` roots). The same assets are copied into the macOS bundle by
  `nimpacker/post_build.nims`.
- NimUI's `nimui.nimble` pins the full Pixie stack (pixie 6.1.0, vmath 3.0.0,
  chroma 1.0.0, bumpy 1.1.3, flatty 0.4.0, zippy 0.10.20, nimsimd 1.3.2,
  crunchy 0.1.11) with exact versions, replacing the old setup script and
  `nim.cfg` path configuration. Tabora is an application, so it only uses Nimble
  to install dependencies and is not itself installed as a Nimble package.
- The native binary loads `libSDL3.dylib` / `libSDL3.so` / `SDL3.dll` at runtime.
  On macOS: `DYLD_LIBRARY_PATH=/opt/homebrew/lib` unless SDL3 is in a system loader path.
- Compile with Nim's normal Nimble package path and no project-specific `--mm` override.
  NimPacker drives application builds and packaging (`nimble macos` / `nimpacker build`):
  `tabora.nimble` provides `srcDir`/`bin` metadata for NimPacker and only declares
  dependencies for `nimble install --depsOnly`. `nimpacker/post_build.nims` copies
  resources, bundles SDL3, installs the macOS launcher and ad-hoc signs the bundle.

### 1.2 NimUI capabilities confirmed in source

- XML → component tree at runtime (`fromString`), or programmatic constructors.
- CSS engine with variables, classes, pseudo-states and theme switching (`default`, `dark`).
- Layouts: `vbox`, `hbox`, `grid`, `box`, `splitter`, `scrollview`, absolute and virtual layouts.
- Components: `menubar` / `menu` / `menuitem`, toolbar-style buttons with `icon` and `tooltip`,
  `tabview`, `treeview`, `tableview`, `textfield`, `textarea`, `dropdown`, `checkbox`,
  `dialog`, `messagebox`, `label`, `image`, `progress`, `rule`.
- `tableview` is virtualised, supports columns, sorting, selection, horizontal/vertical scrolling,
  editable cells via item-renderer templates (`EventItemComponentChangeEvent`) and a synchronized
  `newRowHeader` widget for row numbers.
- `treeview` supports expand/collapse, icons, node selection and programmatic nodes.
- `splitter` supports a resizable horizontal sidebar.
- Native file dialogs via SDL3 (`requestFileDialog`), including open/save filters.
- SVG and PNG decode through Pixie; Oxygen PNG artwork works unchanged, with `name@2x.png`
  selection on HiDPI displays.
- Tooltips through the `tooltip` property; disposed components are cleaned from the tooltip
  manager via the component dispose hook.
- Keyboard events on components; text fields handle editing, selection and clipboard shortcuts.
  `text_edit_commands` exposes `selectAll`, `undo`, `redo`, `canUndo`, `canRedo`; bounded undo
  history (200 steps) and Ctrl/Cmd+Z/Y/Shift+Z work while focused. `clearHistory` resets it after
  programmatic loads.
- Styled text spans for syntax highlighting (`setStyleSpans` / `TextSpan`; SQL via Tabora's
  tokenizer, built-in lexer for nim/xml/css/json).
- Native font support includes a bold face when `Foo-Bold.ttf` sits next to `Foo-Regular.ttf`,
  Roboto Regular/Bold as embedded defaults, and system monospace fallbacks for `monospace`.
- `AppImpl` options expose `minWidth/minHeight`, `onCloseRequest` (veto close for unsaved changes),
  `onScaleChanged (oldScale, newScale)` and `scaleX/scaleY` override; dirty-rectangle rendering
  tracks changed components and skips unchanged frames.
- Native `MessageBox` for errors, confirmations and information.

### 1.3 NimUI limitations relevant to Tabora

These are framework limitations in NimUI `c0a20d3`, not hidden by Tabora:

1. **No native menu bar.** `menubar` is an in-window component. The sdl + pixie backend has no OS
   menu hook; the maintainer stated native menus are not planned for that backend.
2. **No column resizing or column reordering** in `header`/`tableview`. Columns use computed
   starting widths; changing this requires upstream support or replacing the grid component.
3. **No native accessibility API** (roles, labels, screen-reader/VoiceOver bridge) for sdl + pixie.
   The DOM backend emits ARIA metadata, but the native backend has no equivalent. Labels and
   tooltips are visible and keyboard shortcuts cover the main actions, but a native accessibility
   pass is blocked on NimUI native support.
4. **No italic face** in the native Pixie renderer (bold is supported via a Bold sibling font).
5. **Animated whole-window frames** still redraw when an animation is active; steady-state frames
   use dirty rectangles. Tabora avoids decorative animation.

NimUI `c0a20d3` adds native multi-window support (`NativeWindow`, `openWindow`,
`withWindow`, per-window `Screen`/focus/damage state). Tabora still runs one workspace
window with in-window modal dialogs; adopting multiple workspaces is tracked in `ROADMAP.md`.
Deferred callbacks (`callLater`, timers, validation, file-dialog results) execute in the
main-window context, so any future secondary-window UI work must wrap updates in
`app.withWindow`.

Previously listed limitations that are gone in `c0a20d3`: no syntax highlighting in `textarea`,
no cell editing/row headers, no undo/redo/select-all, no bold font, no close hook, no HiDPI or
dynamic DPI migration, no package/unified import, no single-line/clipped table cells, and no
tooltip-dispose safety. Tabora still uses explicit Edit Cell dialogs and a compact `#` column
by choice (full-value transaction editing), rather than inline cell editors/row header.

### 1.4 Dependencies and licenses

- NimUI: MIT; port of HaxeUI (MIT). Tabora consumes a pinned fork commit via
  `tabora.nimble`: upstream `c0a20d3` plus NimUI's strict Nimble dependency pins
  and a library-consumer change that makes theme assets optional/disk-loaded
  instead of compile-time embedded.
  HiDPI, text-colors/syntax highlighting, tooltip disposal and the lifecycle fixes
  (focus disposal, message-box close bridge, menu-bar hover, deferred-dialog guards,
  text-field click routing, splitter gripper hover) are all upstream.
- HaxeUI theme assets copied into `resources/` (stylesheets, images, locale
  strings) and the Roboto fallback font: HaxeUI MIT / Roboto SIL OFL 1.1; see
  `resources/licenses/HAXEUI-MIT.txt` and `resources/styles/default/Roboto-OFL.txt`.
- Pixie stack: MIT (exact versions pinned in `nimui.nimble`, installed by Nimble).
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
    sql_highlight.nim           allocation-free SQL tokenizer for styled spans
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
    main_window.nim             shell construction + view updates + context menus + Edit commands
    theme.nim                   Tabora CSS overrides (Source Sans 3 regular/bold, monospace SQL)
    grid.nim                    QueryResult → TableView data mapping
    dialogs.nim                 edit/create/error dialogs
    variant_helpers.nim         DbValue ↔ NimUI variant conversion helpers
resources/                      icons (logical + @2x), Source Sans 3, HaxeUI theme assets, licenses
tests/
  db_test.nim                   real SQLite integration tests
  recent_test.nim               recent databases + SQL history persistence
  sql_text_test.nim             statement splitting + cursor statement selection
  sql_highlight_test.nim        SQL tokenizer spans and quoting rules
  sql_highlight_perf_test.nim   large-script highlighting latency/scaling
  streaming_test.nim            CSV streaming, encoding and column mapping
  sql_script_test.nim           multi-statement scripts and rollback atomicity
  import_export_test.nim        CSV/SQL dump import/export (FKs, chunking)
  import_export_gui_test.nim    file-dialog hooks, import/export UI and cancel
  schema_ui_test.nim            view/index/trigger/table edit/drop/revert
  app_integration_test.nim      real database through the application controller
  long_text_ui_test.nim         300 rows of ~15 KB text: row height + scroll regression
  hybrid_browse_test.nim        pager + scroll-append behavior on a 240-row table
  large_table_test.nim          100k rows: latency, RSS and bounded UI loading
  polish_ui_test.nim            context menus, gutter, history, shortcuts, Edit commands
  window_lifecycle_test.nim     close guard prompt + scale-change UI rebuild
  menu_hover_test.nim           menubar hover state cleanup
  render_test.nim               headless UI render smoke test (1x)
  render_hidpi_test.nim         headless UI render smoke test (2x)
examples/
  sample.sql                    demo schema/data (scripts/make_sample_db.sh)
scripts/
  make_sample_db.sh, run_all.sh
nimpacker/
  meta.nims, post_build.nims
tabora.nimble                 dependencies, app metadata and `nimble macos` task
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
- SQL editor syntax highlighting through NimUI styled text spans (keywords, strings, comments,
  numbers, parameters and operators) with live updates on edit; allocation-free UTF-8 SQL
  tokenizer, per-frame coalesced gutter/span refresh and unchanged-span skipping; monospace
  editor/gutter; line-number gutter; execute selection or statement at cursor; persisted SQL
  history. Performance covered by `tests/sql_highlight_perf_test.nim`.
- Edit menu commands (undo, redo, cut, copy, paste, select all) for the focused text input,
  with dynamic enablement; programmatic SQL loads reset caret/selection/history.
- Window close guard: uncommitted changes prompt Save/Revert/Cancel via `onCloseRequest`;
  display scale changes rebuild the main window at the new scale via `onScaleChanged`.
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
- Native OS menu, grid column resizing/reordering and native screen-reader accessibility
  (not available in NimUI c0a20d3; documented rather than faked). Multi-window support exists
  in NimUI c0a20d3; Tabora currently runs a single workspace window with in-window modal dialogs.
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
- `tests/import_export_test.nim`, `tests/schema_ui_test.nim`, `tests/large_table_test.nim`,
  `tests/polish_ui_test.nim` and `tests/window_lifecycle_test.nim`: import/export round trips,
  schema editing and revert, 100k-row bounded loading, context menus, SQL gutter/history,
  keyboard shortcuts, Edit-menu commands, close guard and scale-change rebuild.
- `tests/render_test.nim`: build the main window with mock data and render it headlessly at
  1200×800 and 900×600; assert that the shell/tabs/sidebar/status bar exist.
- `tests/render_hidpi_test.nim`: headless UI render at 2× (2400×1600 and 1800×1200), writing
  PNGs to `/tmp` for visual inspection without a window.
- `TABORA_SCREENSHOT=/path/to/out.png build/tabora`: capture the native framebuffer at startup.
- `nimpacker build --target macos --release --icon=resources/icons/128/sqlite.png`
  (also exposed as `nimble macos`): produce `build/macos/Release/Tabora.app`;
  `nimpacker/post_build.nims` copies resources, bundles `libSDL3.dylib` and its
  license, installs the launcher, then signs and verifies the bundle.

Manual on macOS:

- Launch, open the sample database, inspect the tree, switch tabs, browse pages, edit a cell,
  save, revert, run SQL, trigger an error, compact, integrity check.
- HiDPI check: text and 16/22 px Oxygen artwork must be crisp at 2× (verified via a native
  framebuffer screenshot written by `TABORA_SCREENSHOT`, with `@2x` assets managed by NimUI).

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
| Working menu and toolbar | Yes; Edit menu drives focused text input (including undo/redo/cut/copy/paste/select-all) |
| Sidebar structure | Yes |
| Three workspace tabs | Yes |
| Oxygen icons | Yes |
| Open a real SQLite database | Yes |
| Show real schema and table data | Yes |
| UI/database separation | Yes (`ui/` never imports SQLite) |

Only SQLite is claimed. libSQL, DuckDB and Turso remain roadmap work until each passes the
connection/schema/query/data-operation tests against a real database.
