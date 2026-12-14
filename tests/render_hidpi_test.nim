## Headless 2x render of the real window with real sample data.

import std/os
import pixie
import ui/core/screen
import ui/backend/screen_impl
import ui/backend/embedded_assets
import ui/styles/composite_style_sheet
import ../src/ui/theme
import ../src/ui/scale
import ../src/app/application
import ../src/ui/main_window

const Resources = currentSourcePath().parentDir().parentDir() / "resources"
const SampleDb = currentSourcePath().parentDir().parentDir() / "examples" / "shop.db"

let cfg = getTempDir() / ("tabora_hidpi_cfg_" & $getCurrentProcessId())
createDir(cfg); putEnv("XDG_CONFIG_HOME", cfg)

setUiScale(2.0)
setStyleScale(2.0)
applyTaboraTheme()
addAssetRoot(Resources)
let scr = screen.instance()
scr.width = 2400
scr.height = 1600

let app = newTaboraApp()
app.install()
app.openDatabase(SampleDb)
app.selectTable("events", true)
settle()

let browse = newImage(2400, 1600)
renderScreen(browse)
browse.writeFile("/tmp/tabora_hidpi_browse.png")

app.window.switchToSql()
app.window.setSqlText("SELECT id, name, email, age FROM users ORDER BY age DESC")
app.executeSql()
settle()
let sql = newImage(2400, 1600)
renderScreen(sql)
sql.writeFile("/tmp/tabora_hidpi_sql.png")

# Same window at the 900x600-point minimum: 1800x1200 backing pixels.
scr.width = 1800
scr.height = 1200
scr.resizeRootComponents()
settle()
let small = newImage(1800, 1200)
renderScreen(small)
small.writeFile("/tmp/tabora_hidpi_small.png")

removeDir(cfg)
echo "HiDPI render test passed: main=2400x1600, minimum=1800x1200"
