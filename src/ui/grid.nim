## Dense data-grid construction. This module knows only strings; database
## values are converted by the application layer before they reach the UI.
##
## TableView can loop during validation when its own width/height are
## percentages. Tabora therefore gives the table a fixed size and keeps it in
## sync with a percent-sized wrapper through EventResize.

import std/[options, unicode, strutils]
import nimui/core/component
import nimui/containers/table_view
import nimui/containers/header
import nimui/containers/box
import nimui/containers/vbox
import nimui/containers/scroll_view
import nimui/components/column
import nimui/data/data_source
import nimui/data/array_data_source
import nimui/util/variant
import nimui/events/ui_event
import nimui/styles/composite_style_sheet
import ./variant_helpers

type
  GridColumn* = object
    key*: string
    title*: string
    width*: float

  GridModel* = object
    columns*: seq[GridColumn]
    rows*: seq[seq[string]]

const
  MaxCellChars* = 160
  GridRowHeight = 24.0

proc compactCell*(value: string): string =
  ## Keep grid rows dense and predictable. The full value remains in the
  ## database and in the edit dialog; the grid is a preview, like DB Browser.
  var text = value
  text = text.replace("\r\n", " ").replace("\r", " ").replace("\n", " ").replace("\t", " ")
  if text.runeLen > MaxCellChars:
    result = text.runeSubStr(0, MaxCellChars) & "..."
  else:
    result = text

proc newDataGrid*(model: GridModel, id: string, className: string): TableView =
  result = newTableView()
  result.id = id
  if className.len > 0: result.addClass(className)
  result.percentWidth = none(float)
  result.percentHeight = none(float)
  result.width = px(200.0)
  result.height = px(120.0)
  result.emptyContentsText = "No rows"
  result.behaviours.set("itemHeight", v(px(GridRowHeight)))

  let header = newHeader()
  header.percentWidth = some(100.0)
  header.columnsResizable = true
  header.columnsReorderable = true
  discard result.addComponent(header)

  for spec in model.columns:
    let col = newColumn(spec.title)
    col.id = spec.key
    col.width = px(spec.width)
    discard header.addComponent(col)

  let ds = newArrayDataSource[Variant]()
  for row in model.rows:
    var pairs: seq[(string, Variant)]
    for i, spec in model.columns:
      let value = if i < row.len: row[i] else: ""
      let compacted = compactCell(value)
      if value.len > 0 and compacted != value:
        pairs.add((spec.key, obj({"text": v(compacted), "tooltip": v(value)})))
      else:
        pairs.add((spec.key, v(compacted)))
    discard ds.add(obj(pairs))
  result.dataSource = ds

proc appendGridRows*(tv: TableView, rows: seq[seq[string]]) =
  ## Append preview rows to an existing grid without rebuilding it or moving
  ## the viewport. Used by the hybrid browse mode (scroll near the end -> load
  ## the next page).
  if tv.isNil or rows.len == 0: return
  let ds = tv.dataSource
  if ds.isNil: return
  var keys: seq[string]
  if not tv.header.isNil:
    for child in tv.header.childComponents:
      if child of Column: keys.add Column(child).id
  if keys.len == 0: return
  ds.allowCallbacks = false
  for row in rows:
    var pairs: seq[(string, Variant)]
    for i, key in keys:
      let value = if i < row.len: row[i] else: ""
      pairs.add((key, v(compactCell(value))))
    discard ds.add(obj(pairs))
  ds.allowCallbacks = true
  ds.notifyChange()

proc replaceGrid*(host: Component, model: GridModel, id: string,
                  className: string): TableView =
  ## Replace the host's content with a size-synced grid wrapper.
  host.removeAllComponents()

  let wrapper = newVBox()
  wrapper.percentWidth = some(100.0)
  wrapper.percentHeight = some(100.0)
  wrapper.customStyle.horizontalSpacing = some(0.0)
  wrapper.customStyle.verticalSpacing = some(0.0)

  result = newDataGrid(model, id, className)
  let grid = result
  var lastColumn: Column = nil
  var baseTotal = 0.0
  var baseLast = 0.0
  if not grid.header.isNil:
    for child in grid.header.childComponents:
      if child of Column:
        let col = Column(child)
        baseTotal += col.width()
        lastColumn = col
    if not lastColumn.isNil: baseLast = lastColumn.width()

  proc fitColumns() =
    if grid.isDisposed or lastColumn.isNil: return
    let extra = grid.width() - baseTotal
    let desired = baseLast + max(0.0, extra)
    if abs(lastColumn.width() - desired) > 0.5:
      lastColumn.width = desired

  discard wrapper.addComponent(grid)
  wrapper.registerEvent(EventResize, proc(e: UIEvent) =
    if grid.isDisposed: return
    let w = wrapper.width()
    let h = wrapper.height()
    if w > 0 and abs(grid.width() - w) > 0.5: grid.width = w
    if h > 0 and abs(grid.height() - h) > 0.5: grid.height = h
    fitColumns())

  discard host.addComponent(wrapper)
