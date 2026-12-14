## UI scale helpers for high-DPI backends.
##
## NimUI's SDL backend is now told to use the real backing-store pixel size
## (see the local patch in .deps/nimui). Layout and CSS therefore need to be
## scaled by the display's pixel density so the UI keeps its desktop point
## size while being rasterised at native resolution.

import std/[strutils]

var uiScale* = 1.0

proc setUiScale*(scale: float) =
  if scale > 0: uiScale = scale

proc px*(value: float): float = value * uiScale

proc formatted(value: float): string =
  let rounded = float(int(value + 0.5))
  if abs(value - rounded) < 0.001: $int(rounded) else: $value

proc scaleNumericAttribute(xml: string, attr: string): string =
  ## Scale width="220" / height="40"; leave percentages untouched.
  let marker = attr & "=\""
  var i = 0
  while true:
    let found = xml.find(marker, i)
    if found < 0: break
    let valueStart = found + marker.len
    let valueEnd = xml.find('"', valueStart)
    if valueEnd < 0: break
    let raw = xml[valueStart ..< valueEnd]
    var numeric = true
    for ch in raw:
      if ch notin {'0'..'9', '.'}: numeric = false
    if numeric and raw.len > 0:
      try:
        let value = parseFloat(raw)
        result.add xml[i ..< valueStart]
        result.add formatted(value * uiScale)
        i = valueEnd
      except ValueError:
        result.add xml[i ..< valueEnd]
        i = valueEnd
    else:
      result.add xml[i ..< valueEnd]
      i = valueEnd
  result.add xml[i .. ^1]

proc iconSetDir*(logicalSize: int): string =
  if uiScale >= 1.5:
    case logicalSize
    of 16: "icons/32"
    of 22: "icons/48"
    of 48: "icons/128"
    else: "icons/" & $logicalSize
  else:
    "icons/" & $logicalSize

proc scaledIcon*(path: string): string =
  ## Map icons/16/... to the 2x asset directory when needed.
  if uiScale < 1.5: return path
  for size in [48, 22, 16]:
    let prefix = "icons/" & $size & "/"
    if path.startsWith(prefix):
      return iconSetDir(size) & "/" & path[prefix.len .. ^1]
  path

proc scaleUiXml*(xml: string): string =
  ## Scale fixed dimensions and choose a matching icon size for the current
  ## UI scale. Percent sizes and CSS units are handled elsewhere.
  result = xml
  if uiScale != 1.0:
    result = scaleNumericAttribute(result, "width")
    result = scaleNumericAttribute(result, "height")
  if uiScale >= 1.5:
    result = result.replace("icons/48/", "icons/128/")
    result = result.replace("icons/22/", "icons/48/")
    result = result.replace("icons/16/", "icons/32/")
  when defined(macosx):
    result = result.replace("Ctrl+", "Cmd+")
