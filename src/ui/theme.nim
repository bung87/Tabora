## Tabora's desktop theme: neutral light shell, white data panels, compact text.
## Built on NimUI's default theme; only overrides are added here.

import nimui/toolkit
import nimui/styles/composite_style_sheet
import nimui/themes/theme_manager
import nimui/backend/toolkit_init

const TaboraCss = """
.component {
    font-name: "fonts/SourceSans3-Regular.ttf";
    font-size: 13px;
}

.label, .button, .textfield, .textarea, .column, .tabbar-button, .menuitem-label {
    font-name: "fonts/SourceSans3-Regular.ttf";
}

.app-shell {
    background-color: #ececec;
}

.app-menubar {
    background-color: #f3f3f3;
    border-bottom: 1px solid #c6c6c6;
    padding: 1px 4px;
    spacing: 1px;
}

.app-menubar .menubar-button {
    background-color: #f3f3f3;
    border: none;
    border-radius: 2px;
    padding: 4px 9px;
    color: #333333;
}

.app-menubar .menubar-button:hover {
    background-color: #e3e9f0;
}

.app-menubar .menubar-button:down, .app-menubar .menubar-button:active {
    background-color: #d7e1ec;
}

.menu {
    background-color: #ffffff;
    border: 1px solid #b9b9b9;
    padding: 3px;
    spacing: 0px;
}

.menu .menuitem {
    background-color: #ffffff;
    border: none;
    border-radius: 0px;
    padding: 4px 8px;
    min-width: 190px;
}

.menu .menuitem:hover, .menu .menuitem:selected {
    background-color: #dbe6f2;
}

.menu .menuitem:disabled {
    background-color: #ffffff;
    color: #aaaaaa;
}

.menuitem-shortcut-label {
    color: #888888;
    font-size: 12px;
}

.toolbar {
    background-color: #f2f2f2;
    border-bottom: 1px solid #c6c6c6;
    padding: 5px 8px;
    spacing: 3px;
}

.toolbar .toolbutton {
    background-color: transparent;
    border: 1px solid transparent;
    border-radius: 2px;
    width: 30px;
    height: 30px;
    padding: 3px;
}

.toolbar .toolbutton:hover {
    background-color: #e2e8ef;
    border-color: #c4ced9;
}

.toolbar .toolbutton:down, .toolbar .toolbutton:active {
    background-color: #d4dee8;
    border-color: #aab8c6;
}

.toolbar .toolbutton:disabled {
    background-color: transparent;
    border-color: transparent;
    opacity: 0.45;
}

.toolbar-separator {
    background-color: #c9c9c9;
    width: 1px;
    height: 22px;
    margin: 4px 5px;
}

.sidebar-pane {
    background-color: #f7f7f7;
    border-right: 1px solid #c6c6c6;
}

.sidebar-header {
    background-color: #efefef;
    border-bottom: 1px solid #d2d2d2;
    padding: 5px 8px;
    spacing: 6px;
}

.sidebar-title {
    color: #333333;
    font-size: 13px;
}

.db-tree {
    background-color: #f7f7f7;
    border: none;
    padding: 4px 3px;
}

.db-tree .itemrenderer {
    background-color: #f7f7f7;
    padding: 3px 5px;
}

.db-tree .itemrenderer:hover {
    background-color: #e5ebf2;
}

.db-tree .itemrenderer:node-selected {
    background-color: #c8d9ea;
}

.db-tree .itemrenderer:node-selected .label {
    color: #1d2b3a;
}

.db-tree .label {
    font-size: 13px;
    color: #333333;
}

.workspace {
    background-color: #ffffff;
}

.vertical-splitter-gripper, .horizontal-splitter-gripper {
    background-color: #ececec;
}

.vertical-splitter-gripper:hover, .horizontal-splitter-gripper:hover {
    background-color: #e3e9f0;
}

.vertical-splitter-gripper:down, .horizontal-splitter-gripper:down {
    background-color: #d6e0ea;
}

.workspace .tabbar {
    background-color: #ececec;
    border-bottom: 1px solid #c6c6c6;
    padding: 0px;
    spacing: 0px;
    height: 31px;
}

.workspace .tabbar-button {
    background-color: #e8e8e8;
    border: 1px solid #c9c9c9;
    border-left-width: 0px;
    border-radius: 0px;
    padding: 7px 16px;
    color: #444444;
}

.workspace .tabbar-button.first {
    border-left-width: 1px;
}

.workspace .tabbar-button:hover {
    background-color: #f2f2f2;
}

.workspace .tabbar-button-selected {
    background-color: #ffffff;
    border-bottom-color: #ffffff;
    border-top: 2px solid #4d7eae;
    padding-top: 6px;
    color: #1f2d3d;
}

.sectionbar {
    background-color: #f7f7f7;
    border-bottom: 1px solid #d2d2d2;
    padding: 5px 8px;
    spacing: 8px;
}

.pagerbar {
    background-color: #f7f7f7;
    border-top: 1px solid #d2d2d2;
    padding: 3px 8px;
    spacing: 8px;
}

.iconbutton {
    background-color: transparent;
    border: 1px solid transparent;
    border-radius: 2px;
    padding: 3px;
    width: 26px;
    height: 26px;
}

.iconbutton:hover {
    background-color: #e3e9f0;
    border-color: #c5cfda;
}

.iconbutton:down, .iconbutton:active {
    background-color: #d6e0ea;
}

.iconbutton:disabled {
    background-color: transparent;
    border-color: transparent;
    opacity: 0.45;
}

.smallbutton {
    background-color: #f7f7f7;
    border: 1px solid #c3c3c3;
    border-radius: 2px;
    padding: 3px 9px;
    height: 26px;
    font-size: 12px;
    color: #333333;
}

.smallbutton:hover {
    background-color: #e8eef5;
    border-color: #b4c1ce;
}

.smallbutton:down, .smallbutton:active {
    background-color: #d9e3ed;
}

.smallbutton:disabled {
    background-color: #f7f7f7;
    border-color: #dddddd;
    color: #aaaaaa;
}

.structure-grid, .browse-grid, .sql-grid {
    background-color: #ffffff;
    border: none;
}

.structure-grid .header, .browse-grid .header, .sql-grid .header {
    background-color: #f0f0f0;
    border-bottom: 1px solid #c9c9c9;
}

.structure-grid .header .column, .browse-grid .header .column, .sql-grid .header .column {
    background-color: #f0f0f0;
    border: none;
    border-right: 1px solid #d6d6d6;
    border-radius: 0px;
    padding: 4px 6px;
    font-size: 12px;
    font-weight: bold;
    color: #333333;
    text-align: left;
}

.structure-grid .compounditemrenderer,
.browse-grid .compounditemrenderer,
.sql-grid .compounditemrenderer {
    height: 24px;
}

.structure-grid .compounditemrenderer > .itemrenderer,
.browse-grid .compounditemrenderer > .itemrenderer,
.sql-grid .compounditemrenderer > .itemrenderer {
    height: 100%;
    padding: 2px 6px;
    border-right: 1px solid #eeeeee;
}

.structure-grid .compounditemrenderer .label,
.browse-grid .compounditemrenderer .label,
.sql-grid .compounditemrenderer .label {
    font-size: 12px;
    color: #2e2e2e;
}

.structure-grid .even, .browse-grid .even, .sql-grid .even {
    background-color: #ffffff;
}

.structure-grid .odd, .browse-grid .odd, .sql-grid .odd {
    background-color: #fafafa;
}

.structure-grid .compounditemrenderer:selected,
.browse-grid .compounditemrenderer:selected,
.sql-grid .compounditemrenderer:selected {
    background-color: #c8d9ea;
}

.structure-grid .compounditemrenderer:selected .label,
.browse-grid .compounditemrenderer:selected .label,
.sql-grid .compounditemrenderer:selected .label {
    color: #1d2b3a;
}

.small-label {
    font-size: 12px;
    color: #555555;
}

.dim-label {
    font-size: 12px;
    color: #888888;
}

.statusbar {
    background-color: #f3f3f3;
    border-top: 1px solid #c6c6c6;
    padding: 2px 8px;
    spacing: 8px;
    height: 24px;
}

.status-label {
    font-size: 12px;
    color: #3f3f3f;
}

.status-strong {
    font-size: 12px;
    color: #1f2d3d;
}

.status-separator {
    background-color: #cccccc;
    width: 1px;
    height: 14px;
    margin: 2px 2px;
}

.panel-empty {
    background-color: #ffffff;
    padding: 24px;
}

.empty-title {
    font-size: 14px;
    color: #444444;
}

.empty-body {
    font-size: 12px;
    color: #777777;
}

.sql-editor {
    background-color: #ffffff;
    border: none;
    padding: 8px;
    font-name: monospace;
    font-size: 13px;
}

.sql-gutter {
    background-color: #f5f5f5;
    border-right: 1px solid #d6d6d6;
    padding: 8px 6px 0px 0px;
    font-name: monospace;
    font-size: 13px;
    color: #8a8a8a;
    text-align: right;
}

.app-popup-menu {
    background-color: #ffffff;
    border: 1px solid #a9a9a9;
    padding: 3px;
    spacing: 0px;
}

.app-popup-menu .menuitem {
    background-color: #ffffff;
    border: none;
    border-radius: 0px;
    padding: 4px 8px;
    min-width: 180px;
}

.app-popup-menu .menuitem:hover, .app-popup-menu .menuitem:selected {
    background-color: #dbe6f2;
}

.textfield, .dropdown {
    background-color: #ffffff;
    border: 1px solid #b9b9b9;
    border-radius: 2px;
    padding: 3px 6px;
    height: 24px;
    font-size: 12px;
}

.textfield {
    padding-top: 5px;
    padding-bottom: 1px;
}

.textfield:active, .dropdown:active {
    border-color: #6f95bb;
}

.dialog {
    background-color: #ffffff;
    border: 1px solid #a9a9a9;
}

.dialog .dialog-title {
    background-color: #f2f2f2;
    border-bottom: 1px solid #c9c9c9;
}

.dialog .dialog-footer-container {
    padding: 0px;
    background-color: none;
    border: none;
}

.browse-grid .compounditemrenderer > .itemrenderer.cell-selected,
.browse-grid .compounditemrenderer > .item-renderer.cell-selected {
    background-color: #b0c8e0;
}

.browse-grid .compounditemrenderer > .itemrenderer.cell-selected .label,
.browse-grid .compounditemrenderer > .item-renderer.cell-selected .label {
    color: #1d2b3a;
}

.form-label {
    font-size: 12px;
    color: #444444;
}

.form-hint {
    font-size: 11px;
    color: #777777;
}

.error-text {
    color: #a11b1b;
    font-size: 12px;
}

.success-text {
    color: #216c3f;
    font-size: 12px;
}

/* Logical icon sizes: NimUI scales CSS px and selects name@2x.png artwork on
   HiDPI displays while keeping desktop point sizes. */
.menuitem-icon {
    width: 16px;
    height: 16px;
}

.db-tree .basic-renderer-icon {
    width: 16px;
    height: 16px;
}

.toolbar .toolbutton .button-icon {
    width: 22px;
    height: 22px;
}

.iconbutton .button-icon, .smallbutton .button-icon {
    width: 16px;
    height: 16px;
}

.tabbar-button .button-icon {
    width: 16px;
    height: 16px;
}

.dropdown .button-icon {
    width: 7px;
    height: 9px;
}

.messagebox-icon {
    width: 32px;
    height: 32px;
}

"""

proc applyTaboraTheme*() =
  ## Call once after the toolkit is ready and before building components.
  loadBuiltinThemes()
  let tm = theme_manager.instance()
  tm.setThemeVar("default", "normal-background-color-start", "#f5f5f5")
  tm.setThemeVar("default", "normal-background-color-end", "#f5f5f5")
  tm.setThemeVar("default", "normal-border-color", "#c9c9c9")
  tm.setThemeVar("default", "normal-text-color", "#3c3c3c")
  tm.setThemeVar("default", "hover-background-color-start", "#eef2f6")
  tm.setThemeVar("default", "hover-background-color-end", "#eef2f6")
  tm.setThemeVar("default", "hover-text-color", "#26384a")
  tm.setThemeVar("default", "hover-border-color", "#b9c6d2")
  tm.setThemeVar("default", "down-background-color-start", "#dfe7ef")
  tm.setThemeVar("default", "down-background-color-end", "#dfe7ef")
  tm.setThemeVar("default", "disabled-text-color", "#a8a8a8")
  tm.setThemeVar("default", "disabled-border-color", "#dedede")
  tm.setThemeVar("default", "selection-background-color", "#c8d9ea")
  tm.setThemeVar("default", "selection-text-color", "#1d2b3a")
  tm.setThemeVar("default", "selection-background-color-hover", "#dde8f3")
  tm.setThemeVar("default", "accent-color", "#6f95bb")
  tm.setThemeVar("default", "accent-color-darker", "#3f6b96")
  tm.setThemeVar("default", "accent-color-lighter", "#eef3f8")
  tm.setThemeVar("default", "tertiary-background-color", "#ffffff")
  tm.setThemeVar("default", "solid-background-color", "#f2f2f2")
  tm.setThemeVar("default", "solid-background-color-alt", "#fafafa")
  tm.setThemeVar("default", "solid-background-color-down", "#e9e9e9")
  tm.setThemeVar("default", "scrollbar-background-color", "#f2f2f2")
  tm.setThemeVar("default", "scrollbar-button-color", "#cfcfcf")
  tm.setThemeVar("default", "tooltip-background-color", "#ffffe8")
  applyCurrentTheme()
  toolkit.styleSheet().clear("tabora")
  toolkit.styleSheet().parse(TaboraCss, "tabora")
