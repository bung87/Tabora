# Oxygen Icons — attribution

Tabora uses artwork from **KDE Oxygen Icons**:

- Repository: https://github.com/KDE/oxygen-icons
- Copyright: Nuno Pinheiro, David Vignoni, David Miller, Johann Ollivier Lapeyre,
  Kenneth Wimer, Riccardo Iaconelli and others.
- License: **GNU Lesser General Public License, version 3 or later** (LGPL-3.0+).
  The full notice is in `resources/licenses/OXYGEN-COPYING.txt`.

Only the icons listed below are redistributed. Files were downloaded from the
upstream repository at sizes 16, 22, 32, 48 and 128. Some upstream entries are
symlinks; the target artwork was fetched and stored under a stable local name.

For NimUI's HiDPI asset convention, logical icons in `icons/16`, `icons/22` and
`icons/48` have `name@2x.png` siblings copied from the corresponding 32, 48 and
128 pixel artwork. The 2× files are the same KDE Oxygen artwork listed below.

| Local resource | Upstream artwork | Notes |
|---|---|---|
| `icons/*/document-open.png` | `actions/document-open.png` | Open database |
| `icons/*/document-new.png` | `actions/document-new.png` | New database |
| `icons/16/document-close.png` | `actions/document-close.png` | Close database |
| `icons/*/document-save.png` | `actions/document-save.png` | Save changes |
| `icons/*/document-revert.png` | `actions/document-revert.png` | Revert changes |
| `icons/16/document-open-recent.png` | `actions/document-open-recent.png` | Recent databases |
| `icons/16/application-exit.png` | `actions/application-exit.png` | Exit |
| `icons/16/edit-undo.png` | `actions/edit-undo.png` | Edit menu: Undo |
| `icons/16/edit-redo.png` | `actions/edit-redo.png` | Edit menu: Redo |
| `icons/16/edit-cut.png` | `actions/edit-cut.png` | Edit menu: Cut |
| `icons/16/edit-copy.png` | `actions/edit-copy.png` | Edit menu: Copy / context menu Copy |
| `icons/16/edit-paste.png` | `actions/edit-paste.png` | Edit menu: Paste |
| `icons/16/edit-select-all.png` | `actions/edit-select-all.png` | Edit menu: Select All |
| `icons/16/view-list-details.png` | `actions/view-list-details.png` | Database Structure |
| `icons/16/view-form-table.png` | `actions/view-form-table.png` | Browse Data / tables |
| `icons/16/view-list-text.png` | `actions/view-list-text.png` | Views |
| `icons/16/view-list-tree.png` | `actions/view-list-tree.png` | Toggle sidebar |
| `icons/16/utilities-terminal.png` | `apps/utilities-terminal.png` | Execute SQL tab |
| `icons/22/utilities-terminal.png` | `apps/utilities-terminal.png` | Execute SQL toolbar |
| `icons/*/system-run.png` | `actions/system-run.png` | Execute / triggers |
| `icons/*/view-refresh.png` | `actions/view-refresh.png` | Refresh |
| `icons/*/insert-table.png` | `actions/insert-table.png` | Create table |
| `icons/*/insert-table-row.png` | `actions/edit-table-insert-row-above.png` | Insert row |
| `icons/22/delete-table-row.png` | `actions/edit-table-delete-row.png` | Delete row (toolbar art) |
| `icons/16/edit-delete.png` | `actions/edit-delete.png` | Delete row |
| `icons/16/edit-clear.png` | `actions/edit-clear.png` | Clear filter / editor |
| `icons/16/edit-find.png` | `actions/edit-find.png` | Apply filter |
| `icons/*/go-previous.png` | `actions/go-previous.png` | Previous page |
| `icons/*/go-next.png` | `actions/go-next.png` | Next page |
| `icons/16/edit-rename.png` | `actions/edit-rename.png` | Edit cell |
| `icons/16/dialog-ok-apply.png` | `actions/dialog-ok-apply.png` | Integrity check |
| `icons/16/run-build-clean.png` | `actions/run-build-clean.png` | Compact database |
| `icons/16/configure.png` | `actions/configure.png` | Preferences |
| `icons/22/configure.png` | `actions/configure.png` | Preferences |
| `icons/16/help-contents.png` | `actions/help-contents.png` | Documentation |
| `icons/16/help-about.png` | `actions/help-about.png` | About |
| `icons/*/sqlite.png` | `mimetypes/application-vnd.oasis.opendocument.database.png` | Generic database identity (the upstream SQLite entry points here) |

The `icons/*/index.png`, `icons/*/trigger.png`, `icons/*/filter.png`, and
`icons/*/clear_filter.png` files are rasterized from user-provided SVG artwork.
PNG output preserves the intended colors, gradients, and filters consistently
at normal and HiDPI sizes. They are intentionally retained as the primary
artwork for these concepts (audited during Milestone 5); no verified better
upstream Oxygen equivalent was available for them.
