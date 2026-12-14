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

- [x] Main window: 1200×800, resizable; 900×600 minimum enforced by the SDL patch.
- [x] In-window menu bar: File / Edit / View / Tools / Help.
- [x] Compact toolbar with Oxygen icons, tooltips and group separators.
- [x] Database sidebar tree: Database → Tables / Views / Indexes / Triggers.
- [x] Resizable sidebar through NimUI's horizontal splitter.
- [x] Workspace tab view: Database Structure / Browse Data / Execute SQL.
- [x] Status bar: file, connection, table, record count, modification state.
- [x] Light desktop theme overrides; no SaaS cards or gradients.
- [x] Unsafe/unavailable Edit actions are disabled rather than faked.
- [x] HiDPI/Retina: high-density SDL window, CSS/theme px scale, 2× Oxygen art,
      backing-pixel mouse mapping, text-input size sync, native 2× screenshot check.

### 1.2 SQLite data layer [x]

- [x] Explicit C API bindings, errors surfaced as `DbError`.
- [x] Open existing file and create a new database.
- [x] Schema inspection: tables, views, indexes, triggers, columns, PK, NOT NULL, defaults, FKs.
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
- [x] SQL editor + Execute action + result grid + timing + error display.
- [x] Save / Revert toolbar and menu states.
- [x] Recent databases.
- [x] Preferences (rows per page).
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

## Milestone 5 — Polish and desktop integration [ ]

- [ ] Native application menu on macOS/Windows if NimUI gains a platform hook; otherwise keep the
      in-window menu documented as a framework limitation.
- [ ] Keyboard shortcut audit (open/new/save/revert/refresh/tab switching/SQL execute).
- [ ] Context menus for sidebar nodes and grid rows.
- [ ] Column resizing and reordering in the data grid (requires NimUI support or a local grid).
- [ ] SQL editor improvements: line numbers, current-statement execution, history.
- [ ] Import/export (CSV/SQL dump).
- [ ] Trigger/editor dialogs, index editor, schema editing.
- [ ] Memory/density checks on 100k+ row tables.
- [ ] Accessibility pass for the native backend.
- [ ] Windows and Linux packaging; macOS `.app` bundle with icons and font.
- [ ] Replace remaining Oxygen fallbacks if better Oxygen artwork exists.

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
