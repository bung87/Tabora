## Tabora entry point. Composition root only: resources, theme, window loop.

import std/os
import pixie
import nimui
import nimui/backend/embedded_assets
import nimui/styles/composite_style_sheet
import nimui/util/timer
import ./ui/theme
import app/application
import app/state
import ./ui/main_window

const ProjectRoot = currentSourcePath().parentDir().parentDir()

proc addResourceRoots() =
  var found = false
  let exeDir = getAppDir()
  # macOS app bundle: Contents/MacOS/tabora -> Contents/Resources.
  let bundleResources = exeDir.parentDir / "Resources"
  if dirExists(bundleResources / "icons"):
    addAssetRoot(bundleResources)
    found = true
  let exeResources = exeDir / "resources"
  if dirExists(exeResources):
    addAssetRoot(exeResources)
    found = true
  let devResources = ProjectRoot / "resources"
  if dirExists(devResources):
    addAssetRoot(devResources)
    found = true
  if not found:
    raise newException(IOError,
      "Tabora resources were not found. Expected ./resources next to the executable, " &
      "Contents/Resources in a macOS app bundle, or at " & devResources & ".")

# Register Tabora's resource roots before NimUI initialises the toolkit: app.init
# loads the built-in themes/module data from the asset roots (NimUI is a library
# package and no longer ships its assets).
addResourceRoots()

let app = newAppImpl()
app.options.title = "Tabora"
app.options.width = 1200
app.options.height = 800
app.options.minWidth = 900
app.options.minHeight = 600
app.init(proc() =
  # NimUI detects the backing-store scale, applies it to CSS/XML/bitmaps and
  # keeps screen.width/height in backing pixels; Tabora's own code uses px()
  # and @2x assets from the same scale.
  if getEnv("TABORA_DEBUG").len > 0:
    let scr = screen.instance()
    echo "Tabora UI scale: ", uiScale(), "  screen: ", scr.width, "x", scr.height,
         "  window: ", app.options.width, "x", app.options.height
  applyTaboraTheme()
  let tabora = newTaboraApp(proc() = app.exit())
  app.options.onCloseRequest = proc(): bool = tabora.requestWindowClose()
  app.options.onScaleChanged = proc(oldScale, newScale: float) =
    applyTaboraTheme()
    tabora.rebuildWindowForScale()
  tabora.install()
  let demo = getEnv("TABORA_DEMO_DB")
  if demo.len > 0:
    tabora.openDatabase(demo)
    if "events" in tabora.state.tableNames():
      tabora.selectTable("events", true)
  if getEnv("TABORA_DEMO_SQL").len > 0:
    tabora.window.switchToSql()
    tabora.window.setSqlText("SELECT id, name, email, age FROM users ORDER BY age DESC")
    tabora.executeSql()
  let shot = getEnv("TABORA_SCREENSHOT")
  if shot.len > 0:
    discard delay(proc() =
      if not app.screenImage.isNil:
        app.screenImage.writeFile(shot)
      app.exit(), 1500))
app.start()
