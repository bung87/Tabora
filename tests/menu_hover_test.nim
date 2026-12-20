## Regression: switching top-level menus left the previous MenuBar button stuck
## in the :hover state (its MouseOut handler is skipped while the toggle button
## is selected, so the class was never removed on deselect).

import std/os
import nimui/core/screen
import nimui/backend/input_impl
import nimui/backend/frame_pump
import nimui/backend/screen_impl
import nimui/backend/embedded_assets
import nimui/containers/menus/[menu_bar, menu, menu_item]
import nimui/components/button
import ../src/ui/theme

const Root = currentSourcePath().parentDir().parentDir()

applyTaboraTheme()
addAssetRoot(Root / "resources")
let scr = screen.instance()
scr.width = 1200
scr.height = 800

let bar = newMenuBar()
for title in ["File", "Edit", "View"]:
  let m = newMenu(title)
  discard m.addComponent(newMenuItem(title & " item"))
  discard bar.addComponent(m)
discard scr.addComponent(bar)
settle()

let buttons = findComponents[Button](bar)
doAssert buttons.len == 3, "expected 3 menubar buttons, got " & $buttons.len

proc center(c: Component): (float, float) =
  (c.screenLeft() + c.width() / 2.0, c.screenTop() + c.height() / 2.0)

let a = buttons[0]
let b = buttons[1]
let (ax, ay) = center(a)
let (bx, by) = center(b)

# Open the first menu by clicking its button.
handleMouseMove(ax, ay)
settle()
doAssert a.hasClass(":hover"), "button under the mouse should be :hover"
handleMouseButton(true, mouseLeft, ax, ay)
handleMouseButton(false, mouseLeft, ax, ay)
settle()
doAssert a.selected, "click should select the toggle button and open its menu"

# Move across to the next menu: the bar auto-switches the open menu.
handleMouseMove(bx, by)
settle()
doAssert b.selected, "hovering the next button should switch the open menu"
doAssert not a.selected, "previous button should be deselected"
doAssert b.hasClass(":hover"), "button under the mouse should be :hover"
doAssert not a.hasClass(":hover"),
  "stale :hover left on the previous menubar button after switching menus"

# Move away from the bar entirely: nothing may keep :hover.
handleMouseMove(600.0, 700.0)
settle()
doAssert not a.hasClass(":hover"), "File button still :hover after the mouse left the bar"
doAssert not b.hasClass(":hover"), "Edit button still :hover after the mouse left the bar"

echo "menu hover test passed"
