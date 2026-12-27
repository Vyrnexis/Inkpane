import std/[os, strutils]
import ../ini

type Permissions* = object
  ## Drawing and capture permissions are separate from desktop control.
  drawing*, screenshots*, saveScreenshots*, pointerInput*, keyboard*: bool

proc permissions*(file: Ini): Permissions =
  ## Ambiguous or invalid entries deny the corresponding operation.
  proc allowed(key: string, default: bool): bool =
    var found = false
    result = default
    for entry in file:
      if entry.section == "ai" and entry.key == key:
        if found: return false
        found = true
        result = entry.value.toLowerAscii in ["yes", "true", "on", "1"]
  let clicking = allowed("clicking", false)
  Permissions(drawing: allowed("drawing", true), screenshots: allowed("screenshots", true),
    saveScreenshots: allowed("save_screenshots", true),
    pointerInput: allowed("pointer", clicking), keyboard: allowed("keyboard", clicking))

proc permissions*(): Permissions =
  ## Re-read before use, including changes made during an input session.
  let path = configPath()
  if not fileExists(path): return permissions(Ini(@[]))
  try:
    result = permissions(parseIni(readFile(path)))
  except IOError, OSError:
    discard  # An unreadable configuration grants nothing.

proc allows*(p: Permissions, name: string): bool =
  ## Use the same policy for tool discovery and execution.
  case name
  of "click", "scroll": p.pointerInput
  of "type_text", "press_keys": p.keyboard
  of "screenshot": p.screenshots
  of "save_screenshot": p.screenshots and p.saveScreenshots
  of "screen_info": true
  else: p.drawing
