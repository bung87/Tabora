# Tabora

A native desktop **database browser and editor** built with **Nim** and
**[NimUI](https://github.com/ghazalialshafi/nimui)** (SDL3 + Pixie). The visual
and interaction model follows DB Browser for SQLite: menu bar, compact toolbar,
database tree, tabbed workspace, dense data grid and a status bar.

![Tabora Browse Data at 2× backing resolution](docs/screenshots/browse-data-2x.png)

## Current status

- **SQLite**: implemented and tested. Open/create, schema inspection, paged
  browsing, filtering, insert/update/delete, SQL execution, transactions,
  save/revert, integrity check and vacuum.
- **libSQL, DuckDB, Turso**: planned, **not implemented and not claimed**.
  See `ROADMAP.md`. Each will be a separate driver and must pass the same
  real-database test gates before it is called supported.
- Platforms: **macOS arm64 verified** in this workspace. Linux and Windows
  builds are expected but not yet verified. No platform is claimed until it has
  been built and exercised.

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

- `tests/db_test.nim` — real SQLite file: schema, parameters, paging, CRUD,
  transactions, error paths, query caps and reopening.
- `tests/recent_test.nim` — recent databases stored as JSON bookmarks, ordering,
  stale-entry pruning, clearing, reload and legacy `recent.txt` migration.
- `tests/app_integration_test.nim` — opens the real sample database through the
  application controller, checks the sidebar/filter/grid wiring and executes SQL.
- `tests/long_text_ui_test.nim` — 300 rows of ~15 KB text: grid previews stay
  short, rows stay single-line, and scrolling offsets 500–50000 complete quickly.
- `tests/hybrid_browse_test.nim` — 240-row `events` table with 50-row pages:
  scroll appends pages, Prev/Next navigate and fetch on demand, pager labels,
  row numbers and loaded-window state stay consistent.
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
src/app/recent.nim          recent databases (JSON bookmarks) + preferences
src/app/security_scoped_bookmarks.nim  macOS security-scoped file bookmarks
src/database/               driver contract, shared values/schema, records
src/database/sqlite/        explicit SQLite C API bindings + driver
src/ui/main_window.nim      shell and view updates
src/ui/grid.nim             dense TableView construction
src/ui/dialogs.nim          form/about/help dialogs
src/ui/theme.nim            Tabora CSS overrides
src/ui/scale.nim            HiDPI layout/icon scaling
tests/                      real-database and headless rendering tests
patches/nimui-hidpi.patch   local NimUI compatibility patch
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

- In-window menu bar, not an OS-native menu bar.
- No SQL syntax highlighting.
- No cell-editing widget in `tableview`; Tabora uses explicit edit dialogs.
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
