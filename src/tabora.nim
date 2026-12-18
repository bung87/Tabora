## Tabora entry point. Composition root only: resources, theme, window loop.

import std/os
import pixie
import ui/core/screen
import ui/styles/composite_style_sheet
import ui/backend/app_impl
import ui/backend/embedded_assets
import ui/theme
import ui/scale
import ui/util/timer
import app/application
import app/state
import ui/main_window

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

let app = newAppImpl()
app.options.title = "Tabora"
app.options.width = 1200
app.options.height = 800
app.init(proc() =
  addResourceRoots()
  # The SDL patch makes screen.width the real backing-store pixel width, while
  # app.options.width is the window's point width. Their ratio is the UI scale
  # that keeps 13 px text at 13 points and renders it at native resolution.
  var scale = 1.0
  let scr = screen.instance()
  if app.options.width > 0 and scr.width > 0:
    scale = scr.width / float(app.options.width)
  scale = clamp(scale, 1.0, 4.0)
  if getEnv("TABORA_DEBUG").len > 0:
    echo "Tabora UI scale: ", scale, "  screen: ", scr.width, "x", scr.height,
         "  window: ", app.options.width, "x", app.options.height
  setUiScale(scale)
  setStyleScale(scale)
  applyTaboraTheme()
  let tabora = newTaboraApp(proc() = app.exit())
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
