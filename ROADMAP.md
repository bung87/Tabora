# Tabora — Roadmap

Tabora is built in capability gates, not by adding database logos to a menu. A database target is
only marked supported after **connection, schema inspection, SQL execution, and the supported data
operations** pass against a real instance and the result is documented.

Legend: **[x]** done · **[~]** in progress · **[ ]** planned · **[!]** blocked on an upstream/client
decision

---

## Milestone 0 — Framework verification [x]

- [x] Read NimUI README, ARCHITECTURE, BACKENDS, USAGE, THIRD_PARTY.
- [x] Inspect component implementations: tableview, treeview, tabview, menubar, splitter,
      scrollview, textarea, dialogs, image/assets, events.
- [x] Verify build instructions and pinned Pixie stack.
- [x] Build and run a native window on macOS arm64.
- [x] Verify headless Pixie rendering for screenshot-based review.
- [x] Record actual capabilities and limitations in `PLAN.md`.
- [x] Verify SVG decoding and PNG asset paths.
- [x] Verify Oxygen Icons license and attribution requirements.

Exit gate: a minimal native window runs and the actual framework surface is documented.

---

## Milestone 1 — SQLite desktop MVP [~]

### 1.1 UI foundation [x]

- [x] Main window: 1200×800, resizable; 900×600 minimum via NimUI toolkit options.
- [x] In-window menu bar: File / Edit / View / Tools / Help.
- [x] Compact toolbar with Oxygen icons, tooltips and group separators.
- [x] Database sidebar tree: Database → Tables / Views / Indexes / Triggers.
- [x] Resizable sidebar through NimUI's horizontal splitter.
- [x] Workspace tab view: Database Structure / Browse Data / Execute SQL.
- [x] Status bar: file, connection, table, record count, modification state.
- [x] Light desktop theme overrides; no SaaS cards or gradients.
- [x] Edit actions follow focus, selection, read-only state and undo history; disabled when unavailable.
- [x] HiDPI/Retina: NimUI upstream UI scale, backing-pixel mouse mapping, `@2x` Oxygen art
      (`name@2x.png`), native 2× screenshot check and scale-change rebuild.

### 1.2 SQLite data layer [x]

- [x] Explicit C API bindings, errors surfaced as `DbError`.
- [x] Open existing file and create a new database.
- [x] Schema inspection: tables, views, indexes, triggers, columns, PK, NOT NULL, defaults, FKs,
      generated/hidden columns, STRICT tables, CHECK constraints, collations, expression-index terms;
      Structure grid displays collations, flags, table options and CHECK expressions.
- [x] Open options: read-only, URI filenames, configurable busy and query timeouts; query interrupt
      and progress-handler timeout; prepared-statement cache cleared on schema changes.
- [x] Parameterized `SELECT` / `INSERT` / `UPDATE` / `DELETE`.
- [x] Paged browsing (`LIMIT/OFFSET`), total count, text filter.
- [x] Hybrid pager: Prev/Next page navigation plus scroll-near-end incremental page append;
      loaded window is reset on table/filter changes and refreshed after writes.
- [x] JSON-ish value model preserving NULL, integer, float, text and blob.
- [x] Explicit transaction model: uncommitted edits, commit, rollback.
- [x] Result cap for arbitrary SQL (2,000 rows) with a truncation notice.
- [x] Integrity check and `VACUUM` support.

### 1.3 UI <-> data wiring [x]

- [x] Open/new dialogs wired to real files.
- [x] Structure grid populated from the real schema.
- [x] Browse grid populated from the real table, including row numbers.
- [x] Page controls, filter, refresh.
- [x] Insert row form, edit cell dialog, delete selected row.
- [x] SQL editor + Execute/Execute All actions + result grid + timing + error display; interactive
      execution runs on a worker thread with a cancellable progress dialog.
- [x] Browse Data per-column filter selector and ASC/DESC sort selector.
- [x] Open database read-only menu action; read-only status and write-action guards.
- [x] Save / Revert toolbar and menu states.
- [x] Recent databases.
- [x] Preferences (rows per page, busy/query timeouts, default read-only opening).
- [x] About / Documentation dialogs.

### 1.4 Verification [~]

- [x] Database integration tests against a real SQLite file.
- [x] Long-value grid regression (`long_text_ui_test`): 300 rows × ~15 KB, scrolling offsets
      500–50000 complete without stalls; row height stays single-line.
- [x] Real-world reproduction on a copy of an 8,556-row `assignment` table (1–9 KB JSON
      per row): scroll offset 1000 went from >20 s/stall to a few milliseconds.
- [x] Headless UI render test at 1200×800 and 900×600.
- [x] Native application launch on macOS arm64.
- [x] Native 2× framebuffer screenshot through `TABORA_SCREENSHOT` (no screen-recording permission).
- [ ] Manual click-through on macOS with the sample database (mouse, menus, dialogs, cell editing).
- [ ] Linux x64 build and run.
- [ ] Windows x64 build and run.
- [ ] Fix any cross-platform path, font or dialog issues found.

Exit gate: all acceptance criteria in `PLAN.md` pass on at least one platform; remaining platform
gaps are documented, not claimed.

---

## Milestone 2 — libSQL (local) [ ]

Development order: SQLite first, then local libSQL.

- [ ] Investigate maintained Nim bindings and libSQL's official C API.
- [ ] Decide between the libSQL C client and the `libsql-sqlite3` compatibility layer based on
      transaction, local-file, encryption and API coverage.
- [ ] Add a **separate** `database/libsql/` driver; do not alias SQLite.
- [ ] Load the libSQL library explicitly; report a clear error if unavailable.
- [ ] Reuse shared schema/result types and UI only where semantics match.
- [ ] Test against a real local libSQL database file:
  - connection/open
  - schema inspection
  - query results
  - insert/update/delete
  - commit/rollback
- [ ] Document differences (e.g. encryption, embedded replicas, unsupported PRAGMAs).

Exit gate: all four capability checks pass against a real local libSQL database. Until then the
About dialog and connection UI say "SQLite only".

---

## Milestone 3 — DuckDB [ ]

- [ ] Evaluate the official DuckDB C API and maintained Nim bindings.
- [ ] Pin a DuckDB library version for macOS/Linux/Windows.
- [ ] Implement `database/duckdb/` with its own connection and transaction semantics.
- [ ] Map schema metadata (tables, views, columns, PK/FK where available).
- [ ] Reuse the result grid and SQL editor; keep DuckDB-specific SQL behavior in the driver.
- [ ] Test against a real `.duckdb` file:
  - connection
  - schema
  - analytical queries
  - insert/update/delete
  - transaction behavior
- [ ] Document unsupported SQLite-isms (PRAGMA, VACUUM, rowid editing).

Exit gate: tested against a real DuckDB database; no SQLite-only assumptions in the shared UI.

---

## Milestone 4 — Turso (remote libSQL) [ ]

This milestone is gated on a supported client library. Implementing the remote protocol by hand
is explicitly out of scope.

- [ ] Select a supported libSQL/Turso client or protocol library with a clear license and
      cross-platform story.
- [ ] Define credential storage that does not log secrets; reuse the OS config location with
      restricted permissions where possible.
- [ ] Implement connection, schema, query, and supported mutations against a real Turso database.
- [ ] Surface network/auth/timeout errors explicitly; never silently fall back to local SQLite.
- [ ] Document latency, transaction and data-type differences.
- [ ] Test offline/error states and token expiry.

Exit gate: connection/schema/query/data operations tested against a real remote Turso database
using the supported client.

---

## Milestone 5 — Polish and desktop integration [~]

- [!] Native application menu on macOS/Windows if NimUI gains a platform hook; otherwise keep the
      in-window menu documented as a framework limitation.
      **Blocked:** NimUI `c0a20d3` has no native OS menu hook for the sdl + pixie backend; the
      maintainer does not plan to add one there. The in-window File/Edit/View/Tools/Help menu
      remains and is documented in `README.md` and `PLAN.md`.
- [ ] Native multi-window workspaces; dialogs remain in-window modals per window.
      NimUI `c0a20d3` provides `NativeWindow`/`openWindow`/`withWindow` and per-window
      `Screen`, focus, tooltips and damage state. Tabora still runs one workspace window;
      adopting separate workspaces requires per-window session state plus wrapping deferred
      callbacks (`callLater`, worker results, file dialogs) in `app.withWindow`.
- [x] Text editing commands: Edit menu drives the focused text input with Undo, Redo, Cut, Copy,
      Paste and Select All using NimUI's `text_edit_commands`/clipboard hooks; enablement follows
      focus, selection, read-only state and undo history. Programmatic SQL loads clear history and
      reset caret/selection. Covered by `tests/polish_ui_test.nim`.
- [x] Window lifecycle: `options.onCloseRequest` prompts Save/Revert/Cancel when a transaction is
      uncommitted; `options.onScaleChanged` re-applies Tabora's CSS and rebuilds the main window at
      the new display scale while preserving database/SQL state. Covered by
      `tests/window_lifecycle_test.nim` and `tests/render_hidpi_test.nim`.
- [x] Adopt upstream NimUI `c0a20d3` (`import nimui` umbrella), HiDPI/`@2x` assets, styled text
      spans, bold font (Source Sans 3 Bold), monospace SQL editor fallback, dirty-rectangle
      renderer and native multi-window capable backend. All six lifecycle fixes previously carried
      in `patches/` are merged upstream, so the patch directory was removed; `README.md` and
      `PLAN.md` document the new pin.
- [x] Use upstream `ghazalialshafi/nimui` directly at pinned commit `ad0db46` (PR #9 merged:
      `srcDir = "src"` plus assets under `src/assets`, so Nimble installs them and NimUI embeds
      them at compile time); dropped the fork pin and the duplicated theme assets under
      `resources/`.
- [x] Keyboard shortcut audit (open/new/save/revert/refresh/tab switching/SQL execute).
      Ctrl+O/N/S/R/W/Q, F5, Ctrl+1/2/3 and SQL Ctrl+Enter match the menu/tooltip labels and are
      covered by `tests/polish_ui_test.nim` (selection or statement at caret in SQL editor).
- [x] Context menus for sidebar nodes and grid rows.
      Sidebar: Browse, Copy Name, Copy CREATE SQL, Edit/Rename, Drop. Grid: Edit Cell, Set NULL,
      Insert/Delete Row, Copy Cell (read-only actions disabled on views). Outside-click dismissal
      and item actions are covered by `tests/polish_ui_test.nim`.
- [!] Column resizing and reordering in the data grid (requires NimUI support or a local grid).
      **Blocked:** NimUI `c0a20d3`'s `header`/`tableview` exposes no column resize or reorder API.
      Columns use computed starting widths; implementing this requires upstream support or a
      local grid replacement.
- [x] SQL editor improvements: syntax highlighting, line numbers, current-statement execution, history.
      Keywords, strings, comments, numbers, parameters and operators are colored live through
      NimUI styled text spans (`setStyleSpans`) fed by Tabora's SQL tokenizer. The tokenizer walks
      UTF-8 bytes without per-token allocations and matches keywords in place; gutter/span refresh
      work is coalesced to one pass per pump and unchanged spans skip invalidation. Covered by
      `tests/sql_highlight_test.nim`, `tests/sql_highlight_perf_test.nim` and
      `tests/polish_ui_test.nim`. The editor/gutter use a monospace font. Line-number gutter tracks
      vertical scroll; selection runs verbatim, otherwise the statement at the caret runs
      (trigger-aware). History persists as JSON (`sql_history.json`, newest first, deduplicated,
      capped at 20) and has a History popup with Clear. Covered by `tests/sql_text_test.nim`,
      `tests/recent_test.nim` and `tests/polish_ui_test.nim`.
- [x] Import/export (CSV/SQL dump).
      File menu actions for CSV import, SQL import, table CSV export and database SQL dump.
      CSV import supports delimiter/encoding/column mapping, preview, header/headerless and
      optional type inference; CSV/SQL imports stream chunks from disk. CSV export supports
      table/delimiter/header/encoding; SQL dump supports schema/data/selective tables.
      Large operations run in chunked UI slices with a progress dialog and Cancel; cancelled
      imports roll back and exports discard their temporary file before atomic rename.
      Exports include schema + data (tables, indexes, views, triggers); all tables are created
      before data is inserted, foreign-key checks are deferred during import, and imports respect
      the current transaction. Covered by `tests/import_export_test.nim`,
      `tests/import_export_gui_test.nim` and `tests/streaming_test.nim`.
- [x] Trigger/editor dialogs, index editor, schema editing and column editing.
      Tools > Create Trigger..., Add/Rename/Drop Column, unique/regular index creation,
      edit view/index/trigger SQL via drop+recreate inside a write savepoint, rename table,
      drop with confirmation, and Copy CREATE SQL. Covered by `tests/schema_ui_test.nim`.
- [x] Memory/density checks on 100k+ row tables.
      `tests/large_table_test.nim` builds a 100,000-row table and checks paged access and UI
      loading with bounded RSS. Measured on macOS arm64 (release): insert ~95 ms; first/last page
      ~1–2 ms; 20 paged fetches ~13 ms (RSS ~8 → ~16 MB); UI opens first page in ~22 ms and
      realizes 26 visible rows (app RSS ~35 MB total). The grid holds only the loaded page/window.
- [!] Accessibility pass for the native backend.
      **Blocked:** NimUI `c0a20d3` only emits ARIA metadata in its DOM backend; the sdl + pixie
      backend has no accessibility API (roles, accessible names, VoiceOver/screen reader bridge).
      Visible labels, button tooltips and keyboard shortcuts were audited, but a native
      accessibility pass cannot be completed until NimUI exposes native accessibility support.
- [~] Windows and Linux packaging; macOS `.app` bundle with icons and font.
      macOS `.app` bundle is built by NimPacker (`nimble macos` / `nimpacker build`) and
      verified locally (`build/macos/Release/Tabora.app`: `Info.plist`, app icon, bundled
      font/icons and resources, bundled `libSDL3.dylib` + license, ad-hoc signed; bundled
      executable launched and wrote a smoke screenshot). Windows and Linux packaging builds
      are not verified on this macOS arm64 machine; no support is claimed for them yet.
- [x] Replace remaining Oxygen fallbacks if better Oxygen artwork exists.
      Audited `index`, `trigger`, `filter` and `clear_filter`: they are documented user-provided
      SVG-derived artwork in `resources/icons/ATTRIBUTION.md`. No verified better upstream
      Oxygen equivalent was found for these concepts, so they remain the primary artwork; no
      undocumented fallback remains.

---

## Deliberate non-goals

- No web/SaaS dashboard, Electron, Tauri or Qt shell.
- No fake menu items, fake schema data or fake database support badges.
- No hand-written Turso wire protocol.
- No "supports X" claim without a real test database and recorded result.
- No automatic silent fallback from libSQL/DuckDB/Turso to SQLite.

---

## Verification matrix

| Capability | SQLite | libSQL | DuckDB | Turso |
|---|---|---|---|---|
| Open/connect | tested | — | — | — |
| Schema inspection | tested | — | — | — |
| SQL execution | tested | — | — | — |
| Browse/paging | tested | — | — | — |
| Insert/update/delete | tested | — | — | — |
| Transactions | tested | — | — | — |
| Integrity check | tested | — | — | — |
| Compact/vacuum | tested | — | — | — |

`—` means not implemented and not claimed.
