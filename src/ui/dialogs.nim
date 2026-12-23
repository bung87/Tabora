## Reusable desktop dialogs built with NimUI components. No database types
## and no SQL live here; callbacks receive plain strings.

import std/[options, wordwrap]
import nimui/core/component
import nimui/containers/vbox
import nimui/containers/hbox
import nimui/containers/scroll_view
import nimui/components/[button, label, image, text_field, text_area,
                     horizontal_progress]
import nimui/containers/dialogs/dialog
import nimui/containers/dialogs/dialog_button
import nimui/events/mouse_event
import nimui/styles/composite_style_sheet
import nimui/util/variant

type
  ProgressDialog* = ref object
    dialog*: Dialog
    statusLabel*: Label
    progress*: HorizontalProgress
    cancelButton*: Button

type
  FormField* = object
    label*: string
    value*: string
    placeholder*: string
    hint*: string
    multiline*: bool
    password*: bool

proc showFormDialog*(title, description: string, fields: seq[FormField],
                     onOk: proc(values: seq[string])): Dialog =
  result = newDialog()
  result.title = title
  result.buttons = DialogButtonOk | DialogButtonCancel
  result.defaultButton = string(DialogButtonOk)

  let content = newVBox()
  content.customStyle.verticalSpacing = some(6.0)
  content.width = px(460.0)

  let desc = newLabel(wrapWords(description, 62))
  desc.addClass("form-hint")
  desc.width = px(460.0)
  discard content.addComponent(desc)

  let form = newVBox()
  form.customStyle.verticalSpacing = some(8.0)
  var inputs: seq[Component]

  for i, field in fields:
    let row = newVBox()
    row.customStyle.verticalSpacing = some(2.0)
    let lbl = newLabel(field.label)
    lbl.addClass("form-label")
    discard row.addComponent(lbl)

    if field.multiline:
      let area = newTextArea(field.value)
      area.id = "formField" & $i
      area.width = px(450.0)
      area.height = px(160.0)
      area.customStyle.minHeight = some(px(160.0))
      area.wrap = true
      if field.placeholder.len > 0: area.placeholder = field.placeholder
      discard row.addComponent(area)
      inputs.add area
    else:
      let tf = newTextField(field.value)
      tf.id = "formField" & $i
      tf.width = px(450.0)
      if field.placeholder.len > 0: tf.placeholder = field.placeholder
      if field.password: tf.behaviours.set("password", toVariant(true))
      discard row.addComponent(tf)
      inputs.add tf

    if field.hint.len > 0:
      let hint = newLabel(wrapWords(field.hint, 62))
      hint.addClass("form-hint")
      hint.width = px(450.0)
      discard row.addComponent(hint)

    discard form.addComponent(row)

  let scroll = newScrollView()
  scroll.width = px(460.0)
  var desiredFormHeight = fields.len * 58
  for field in fields:
    if field.multiline: desiredFormHeight += 172
  scroll.height = px(float(min(360, max(90, desiredFormHeight))))
  scroll.addClass("form-scroll")
  discard scroll.addComponent(form)
  discard content.addComponent(scroll)

  discard result.addComponent(content)
  result.onDialogClosed(proc(btn: DialogButton) =
    if btn != DialogButtonOk: return
    var values: seq[string]
    for input in inputs:
      if input of TextArea: values.add TextArea(input).text
      else: values.add TextField(input).text
    if not onOk.isNil: onOk(values))
  result.showDialog(true)
  if inputs.len == 1 and inputs[0] of TextArea:
    TextArea(inputs[0]).focus = true

proc showProgressDialog*(title, description: string,
                         onCancel: proc(),
                         closeOnCancel = true): ProgressDialog =
  result = ProgressDialog()
  let dlg = newDialog()
  result.dialog = dlg
  dlg.id = "progressDialog"
  dlg.title = title
  dlg.buttons = if closeOnCancel: DialogButtonCancel else: DialogButtonNone
  dlg.closable = false

  let content = newVBox()
  content.customStyle.verticalSpacing = some(8.0)
  content.width = px(420.0)
  let desc = newLabel(wrapWords(description, 58))
  desc.addClass("form-label")
  desc.width = px(400.0)
  discard content.addComponent(desc)

  let status = newLabel("Starting...")
  status.id = "progressStatus"
  status.addClass("form-hint")
  status.width = px(400.0)
  result.statusLabel = status
  discard content.addComponent(status)

  let progress = newHorizontalProgress()
  progress.id = "progressBar"
  progress.width = px(400.0)
  progress.height = px(12.0)
  progress.pos = 0.0
  result.progress = progress
  discard content.addComponent(progress)

  discard dlg.addComponent(content)
  if closeOnCancel:
    dlg.onDialogClosed(proc(btn: DialogButton) =
      if btn == DialogButtonCancel and not onCancel.isNil: onCancel())
  else:
    let cancelBtn = newButton("Cancel")
    cancelBtn.id = "progressCancel"
    cancelBtn.width = px(86.0)
    cancelBtn.registerEvent(EventClick, proc(e: MouseEvent) =
      if not onCancel.isNil: onCancel())
    result.cancelButton = cancelBtn
    dlg.addFooterComponent(cancelBtn)
  dlg.showDialog(true)

proc updateProgress*(pd: ProgressDialog, percent: float, status: string) =
  if pd.isNil: return
  if not pd.progress.isNil:
    pd.progress.pos = clamp(percent, 0.0, 100.0)
  if not pd.statusLabel.isNil:
    pd.statusLabel.text = status

proc setProgressIndeterminate*(pd: ProgressDialog, value: bool) =
  if not pd.isNil and not pd.progress.isNil:
    Progress(pd.progress).indeterminate = value

proc setProgressCancelEnabled*(pd: ProgressDialog, enabled: bool) =
  if not pd.isNil and not pd.cancelButton.isNil:
    pd.cancelButton.disabled = not enabled

proc closeProgressDialog*(pd: ProgressDialog) =
  if pd.isNil or pd.dialog.isNil: return
  if not pd.dialog.isDisposed and not pd.dialog.hidden:
    pd.dialog.hideDialog(DialogButtonOk)

proc showTextDialog*(title, description, value: string,
                     onOk: proc(text: string)): Dialog =
  showFormDialog(title, description, @[FormField(label: "Value", value: value)],
                 proc(values: seq[string]) =
                   if values.len > 0 and not onOk.isNil: onOk(values[0]))

proc showAboutDialog*(version, detail: string) =
  let dlg = newDialog()
  dlg.title = "About Tabora"
  dlg.buttons = DialogButtonClose
  let row = newHBox()
  row.customStyle.horizontalSpacing = some(14.0)
  row.width = px(470.0)

  let icon = newImage()
  icon.resource = "icons/48/sqlite.png"
  icon.width = px(48.0)
  icon.height = px(48.0)
  icon.verticalAlign = "top"
  discard row.addComponent(icon)

  let textCol = newVBox()
  textCol.customStyle.verticalSpacing = some(5.0)
  let name = newLabel("Tabora " & version)
  name.addClass("empty-title")
  let what = newLabel("Database Browser & Editor for SQLite, libSQL and DuckDB")
  what.addClass("form-label")
  let body = newLabel(wrapWords(detail, 56))
  body.addClass("form-hint")
  body.width = px(400.0)
  let licenses = newLabel("NimUI (MIT) · SQLite (public domain) · libsql-nim (MIT) · duckdb-nim (MIT) · Oxygen Icons (LGPL-3.0+)")
  licenses.addClass("form-hint")
  licenses.width = px(400.0)
  discard textCol.addComponent(name)
  discard textCol.addComponent(what)
  discard textCol.addComponent(body)
  discard textCol.addComponent(licenses)
  discard row.addComponent(textCol)

  discard dlg.addComponent(row)
  dlg.showDialog(true)

proc showHelpDialog*(title: string, sections: seq[(string, string)]) =
  let dlg = newDialog()
  dlg.title = title
  dlg.buttons = DialogButtonClose

  let content = newVBox()
  content.width = px(520.0)
  content.customStyle.verticalSpacing = some(8.0)
  for (heading, body) in sections:
    let head = newLabel(heading)
    head.addClass("empty-title")
    let text = newLabel(wrapWords(body, 72))
    text.addClass("form-hint")
    text.width = px(500.0)
    discard content.addComponent(head)
    discard content.addComponent(text)
  discard dlg.addComponent(content)
  dlg.showDialog(true)
