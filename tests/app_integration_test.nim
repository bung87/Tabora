## End-to-end (headless) application test against a real SQLite file:
## opens the sample database, reads the real schema, browses a real table,
## executes SQL, and renders the Browse and SQL tabs.

import std/os
import pixie
import nimui/core/screen
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import ../src/ui/theme
import ../src/app/application
import ../src/app/state
import ../src/ui/main_window
import nimui/containers/tree_view
import nimui/components/text_field as uiTextField
import nimui/components/drop_down
import nimui/backend/renderer/pixie/text_field as pixieTextField
import ../src/database/driver

const Resources = currentSourcePath().parentDir().parentDir() / "resources"
const SampleDb = currentSourcePath().parentDir().parentDir() / "examples" / "shop.db"

let configDir = getTempDir() / ("tabora_test_config_" & $getCurrentProcessId())
createDir(configDir)
putEnv("XDG_CONFIG_HOME", configDir)

applyTaboraTheme()
addAssetRoot(Resources)
let scr = screen.instance()
scr.width = 1200
scr.height = 800

let app = newTaboraApp()
app.install()
settle()
doAssert not app.state.isOpen()

# Status bar text is vertically centered with the bar.
let statusBar = findComponent[Component](app.window.rootComponent(), "statusBar")
let statusDb = findComponent[Component](app.window.rootComponent(), "statusDb")
doAssert abs((statusDb.screenTop() + statusDb.height() / 2.0) -
             (statusBar.screenTop() + statusBar.height() / 2.0)) < 1.0

app.openDatabase(SampleDb)
settle()
doAssert app.state.isOpen()
doAssert app.state.schema.tables.len == 5, $app.state.schema.tables.len
doAssert app.state.schema.views.len == 2
doAssert app.state.schema.indexes.len == 2
doAssert app.state.schema.triggers.len == 1
doAssert app.state.tableNames().len == 7

app.selectTable("events", true)
settle()
doAssert app.state.currentTable == "events"
doAssert app.state.browse.total == 240, $app.state.browse.total
doAssert app.state.browse.rows.len == 200
doAssert app.state.browsePageIndex == 0

app.loadBrowse(1)
settle()
doAssert app.state.browsePageIndex == 1
doAssert app.state.browse.rows.len == 40

# The filter is wired through the real TextField and action callback.
app.loadBrowse(0)
findComponent[uiTextField.TextField](app.window.rootComponent(), "browseFilter").text = "open"
app.window.actions.onBrowseSearch()
settle()
doAssert app.state.browseFilter == "open"
doAssert app.state.browse.total == 80, $app.state.browse.total

# Per-column filtering and sorting controls are wired to the browse query.
let filterColumnDd = findComponent[DropDown](app.window.rootComponent(), "browseFilterColumn")
let sortDd = findComponent[DropDown](app.window.rootComponent(), "browseSort")
doAssert filterColumnDd != nil and sortDd != nil
filterColumnDd.selectedIndex = 2 # kind
app.window.actions.onBrowseFilterColumnChanged()
settle()
doAssert app.state.browseFilterColumn == "kind", app.state.browseFilterColumn
doAssert app.state.browse.total == 80, $app.state.browse.total
filterColumnDd.selectedIndex = 3 # payload
app.window.actions.onBrowseFilterColumnChanged()
settle()
doAssert app.state.browseFilterColumn == "payload"
doAssert app.state.browse.total == 0, $app.state.browse.total
filterColumnDd.selectedIndex = 0 # all columns
app.window.actions.onBrowseFilterColumnChanged()
settle()
doAssert app.state.browse.total == 80, $app.state.browse.total
app.window.actions.onBrowseClear()
settle()
doAssert app.state.browse.total == 240
sortDd.selectedIndex = 3 # kind ASC
app.window.actions.onBrowseSortChanged()
settle()
doAssert app.state.browseSortColumn == "kind" and not app.state.browseSortDesc
doAssert app.state.browse.rows[0][1].textVal == "click", app.state.browse.rows[0][1].textVal
sortDd.selectedIndex = 4 # kind DESC
app.window.actions.onBrowseSortChanged()
settle()
doAssert app.state.browseSortDesc
doAssert app.state.browse.rows[0][1].textVal == "open", app.state.browse.rows[0][1].textVal

# Selecting a sidebar table loads it and switches to Browse Data.
let tree = findComponent[TreeView](app.window.rootComponent(), "dbTree")
let ordersNode = tree.findNode("orders", "text")
doAssert not ordersNode.isNil
tree.selectedNode = ordersNode
settle()
doAssert app.state.currentTable == "orders"
doAssert app.window.currentTab() == 1

let browseImg = newImage(1200, 800)
renderScreen(browseImg)
browseImg.writeFile("/tmp/tabora_browse.png")
# Regression: the backend editor must not keep its default 200x100 size.
let filterField = findComponent[uiTextField.TextField](app.window.rootComponent(), "browseFilter")
let filterInput = filterField.getTextInput()
doAssert pixieTextField.width(filterInput.tf) == filterInput.widthVal
doAssert pixieTextField.height(filterInput.tf) == filterInput.heightVal

app.window.switchToSql()
app.window.setSqlText("SELECT id, name, email, age FROM users ORDER BY name LIMIT 5")
app.executeSql()
settle()
doAssert app.state.sqlHasResult
doAssert app.state.sqlResult.rows.len == 5, $app.state.sqlResult.rows.len
let sqlImg = newImage(1200, 800)
renderScreen(sqlImg)
sqlImg.writeFile("/tmp/tabora_sql.png")

# Mutating SQL joins the explicit transaction; Save commits it.
app.window.setSqlText("UPDATE users SET age = age + 1 WHERE id = 1")
app.executeSql()
settle()
doAssert app.state.driver.inTransaction()
app.saveChanges()
doAssert not app.state.driver.inTransaction()

# A manual ROLLBACK is honored and refreshes the schema view.
app.window.setSqlText("UPDATE users SET age = age + 1 WHERE id = 1")
app.executeSql()
doAssert app.state.driver.inTransaction()
app.window.setSqlText("ROLLBACK")
app.executeSql()
doAssert not app.state.driver.inTransaction()

# Errors are reported without crashing.
app.window.setSqlText("SELECT * FROM definitely_missing")
app.executeSql()
settle()
let errorImg = newImage(1200, 800)
renderScreen(errorImg)
errorImg.writeFile("/tmp/tabora_sql_error.png")

doAssert app.closeDatabase()
doAssert not app.state.isOpen()

removeDir(configDir)
echo "application integration test passed"
