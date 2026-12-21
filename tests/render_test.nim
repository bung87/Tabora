## Headless UI smoke test: builds the real Tabora shell with mock data and
## renders it at the design size and the minimum target size.

import std/[os, options]
import pixie
import nimui/core/[component, screen]
import nimui/components/label
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/backend/input_impl
import nimui/backend/frame_pump
import ../src/ui/theme
import ../src/ui/main_window
import ../src/ui/grid

proc buildAndRender(width, height: int, path: string) =
  addAssetRoot(getCurrentDir() / "resources")
  applyTaboraTheme()
  let scr = screen.instance()
  scr.width = float(width)
  scr.height = float(height)
  let w = newMainWindow(WindowActions())
  discard scr.addComponent(w.rootComponent())

  var tables: seq[SidebarNode]
  for name in ["users", "products", "orders"]:
    tables.add SidebarNode(kind: "table", name: name, tableName: name,
                           icon: "icons/16/view-form-table.png")
  var views: seq[SidebarNode]
  views.add SidebarNode(kind: "view", name: "adult_users", tableName: "adult_users",
                        icon: "icons/16/view-list-text.png")
  var indexes: seq[SidebarNode]
  indexes.add SidebarNode(kind: "index", name: "idx_users_name", tableName: "users",
                          icon: "icons/16/index.svg")
  w.setSidebar(SidebarModel(databaseLabel: "shop.db", tables: tables, views: views,
                            indexes: indexes, triggers: @[]))

  w.setStructureGrid(GridModel(
    columns: @[
      GridColumn(key: "table", title: "Table", width: 120),
      GridColumn(key: "column", title: "Column", width: 140),
      GridColumn(key: "type", title: "Data Type", width: 110),
      GridColumn(key: "pk", title: "PK", width: 45),
      GridColumn(key: "notnull", title: "Not Null", width: 65),
      GridColumn(key: "default", title: "Default", width: 150),
      GridColumn(key: "fk", title: "Foreign Key", width: 140)
    ],
    rows: @[
      @["users", "id", "INTEGER", "1", "No", "", ""],
      @["users", "name", "TEXT", "No", "Yes", "", ""],
      @["users", "email", "TEXT", "No", "No", "", ""],
      @["orders", "user_id", "INTEGER", "No", "Yes", "", "users(id)"]
    ]), "3 tables · 12 columns")

  w.setBrowseTables(@["users", "products", "orders"], "users")
  var rows: seq[seq[string]]
  for i in 1 .. 40:
    rows.add @[$i, "user" & $i & "@example.com", "User " & $i, $(20 + i mod 30), "2026-12-14"]
  w.setBrowseGrid(GridModel(
    columns: @[
      GridColumn(key: "rownum", title: "#", width: 46),
      GridColumn(key: "id", title: "id", width: 60),
      GridColumn(key: "email", title: "email", width: 210),
      GridColumn(key: "name", title: "name", width: 160),
      GridColumn(key: "age", title: "age", width: 70),
      GridColumn(key: "created", title: "created_at", width: 150)
    ], rows: rows))
  w.setBrowseAvailability(true, true)
  w.setPagerWindow(0, 0, 0, 200, 40, 40)
  w.switchToBrowse()
  settle()

  # Cell selection highlight and NULL status
  w.setSelectedCell(2, 1, "user2@example.com", false, true)
  let highlighted = findComponents[Component](w.rootComponent(), "cell-selected", maxDepth = 12)
  doAssert highlighted.len > 0, "selected cell should carry the cell-selected class"
  w.setSelectedCell(0, 2, "", true, true)
  let status = findComponent[Label](w.rootComponent(), "browseCellStatus")
  doAssert status != nil and status.text == "NULL", "NULL cells should show a NULL status"

  w.setSqlText("SELECT id, name, email\nFROM users\nWHERE age >= 18\nORDER BY name;")
  w.setSqlResult(GridModel(
    columns: @[
      GridColumn(key: "id", title: "id", width: 60),
      GridColumn(key: "name", title: "name", width: 160),
      GridColumn(key: "email", title: "email", width: 240)
    ],
    rows: @[
      @["1", "Ann", "ann@example.com"],
      @["2", "Bob", "bob@example.com"]
    ]))
  w.setSqlStatus("2 rows · 1.3 ms")
  w.setStatus("shop.db", "/tmp/shop.db", "Connected · SQLite 3.54.0", "users",
              "40 rows", "Saved")
  w.setDatabaseActions(true, false, true)

  settle()
  let img = newImage(width, height)
  renderScreen(img)
  img.writeFile(path)
  echo "rendered ", path, "  root=", w.rootComponent().width(), "x", w.rootComponent().height()

  # Structural assertions
  doAssert w.rootComponent().width() > 0 and w.rootComponent().height() > 0
  doAssert w.sidebarIsVisible()
  doAssert findComponent[Component](w.rootComponent(), "workspaceTabs") != nil
  doAssert findComponent[Component](w.rootComponent(), "browseGrid") != nil
  doAssert findComponent[Component](w.rootComponent(), "structureGrid") != nil
  # The workspace tab pages fill the tab content edge-to-edge (no default
  # NimUI tabview 8px white padding / 1px border around every page).
  let tabContent = findComponent[Component](w.rootComponent(), "tabview-content")
  let browsePage = findComponent[Component](w.rootComponent(), "browsePage")
  doAssert tabContent != nil and browsePage != nil
  doAssert abs(browsePage.width() - tabContent.width()) < 1.0,
    "browse page should fill tab content width"
  doAssert abs(browsePage.height() - tabContent.height()) < 1.0,
    "browse page should fill tab content height"
  # Splitter grippers have a visible idle background (not transparent on white);
  # hover/down states use the theme accent tint.
  w.switchToSql()
  settle()
  let vSplitterGripper = findComponent[Component](w.rootComponent(), "vertical-splitter-gripper")
  doAssert vSplitterGripper != nil and vSplitterGripper.style != nil
  doAssert vSplitterGripper.style.backgroundColor == some(0xECECEC),
    "vertical splitter gripper should be visible at rest, got " &
    $vSplitterGripper.style.backgroundColor

  # Gripper hover/down follow the pointer and clear after dragging away.
  let gx = vSplitterGripper.screenLeft() + vSplitterGripper.width() / 2.0
  let gy = vSplitterGripper.screenTop() + vSplitterGripper.height() / 2.0
  handleMouseMove(gx, gy)
  settle()
  doAssert vSplitterGripper.hasClass(":hover"), "gripper should hover under the pointer"
  handleMouseButton(true, mouseLeft, gx, gy)
  handleMouseMove(gx, gy + 12.0)
  settle()
  doAssert vSplitterGripper.hasClass(":down"), "dragged gripper should be :down"
  handleMouseButton(false, mouseLeft, gx, gy + 12.0)
  settle()
  handleMouseMove(1100.0, 700.0)
  settle()
  doAssert not vSplitterGripper.hasClass(":hover"),
    "gripper hover must clear after the pointer leaves"
  doAssert not vSplitterGripper.hasClass(":down")

buildAndRender(1200, 800, "/tmp/tabora_1200.png")
let scr = screen.instance()
scr.width = 900
scr.height = 600
scr.resizeRootComponents()
settle()
let small = newImage(900, 600)
renderScreen(small)
small.writeFile("/tmp/tabora_900.png")
echo "UI smoke test passed"
