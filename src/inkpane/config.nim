import std/[os, strutils, math]

import sdl3

import draw/[scene, keys]
import spawn, ini
export ini.configPath

# Settings the user edits by hand, in ~/.config/inkpane/inkpane.conf, and what Inkpane
# remembers by itself (where the toolbar was dragged), in ~/.local/state/inkpane/state.
# They are kept apart so Inkpane never rewrites the user's file or its comments.
#
# The defaults are the commented file below: it is written out on first run and also
# parsed first, so a missing or partial file falls back to exactly what it documents.

const DefaultConfig = """
# Inkpane settings. Delete a line to get its default back.
# Press F5 in drawing mode to reload. Restart Inkpane after changing the font.

[colors]
# Up to 8 colours, picked with Shift+1 .. Shift+8 and shown in the toolbar.
palette = "#ed3333 #fa8c21 #fad926 #33c759 #3385fa #9e59e6 #ffffff #0d0d0d"
# Colour selected at start: 1 is the first in the palette.
start = 1
# Choose a palette defined below by uncommenting the next line.
# active = ocean

[palettes]
ocean = "#0077b6 #00b4d8 #90e0ef #03045e #ffbe0b #ffffff"

[pen]
# Width in logical pixels at start, and the toolbar's three width presets.
width = 6
presets = "2 6 14"
# Tool at start: pen, line, arrow, highlighter, rectangle, diamond, ellipse, text,
# marker, laser or eraser.
tool = pen
# Fill rectangles, diamonds and ellipses at start (F toggles it).
fill = no
# Restore the last tool and palette slot on startup.
remember = no
pressure = yes
highlighter_opacity = 0.35

[presentation]
laser_fade_ms = 900
clicks = no

[shortcuts]
# One letter per tool. Numbers stay unchanged.
# pen = J

[toolbar]
# Show the toolbar at start (Tab toggles it). Drag it by the dots at its left end.
visible = yes
# auto wraps on narrow screens. Alternatives are compact and vertical.
layout = auto

[text]
# Font file for text, step markers, tooltips and the F1 help. Empty: the desktop's
# default sans-serif font. Text needs SDL3_ttf (package sdl3_ttf or libsdl3-ttf).
font = ""

[screenshot]
# Folder for screenshots (Ctrl+S). Empty: Inkpane in your Pictures folder.
folder = ""
# both, clipboard or file
destination = both

[ai]
# Optional MCP permissions. Input also requires desktop approval.
# drawing = yes
# screenshots = yes
# save_screenshots = yes
# clicking = no
# pointer = no
# keyboard = no
"""

type
  Settings* = object
    palette*: seq[FColor]
    color*: int            # index into palette
    width*: float32
    presets*: array[3, float32]
    tool*: Tool
    fill*: bool
    remember*, pressure*, clicks*: bool
    highlighterOpacity*: float32
    laserFadeMs*: uint64
    shortcuts*: array[Tool, char]
    destination*, toolbarLayout*: string
    toolbar*: bool
    font*: string          # empty: ask fontconfig
    screenshotFolder*: string   # empty: Pictures/Inkpane

proc statePath(): string =
  getEnv("XDG_STATE_HOME", getHomeDir() / ".local" / "state") / "inkpane" / "state"

proc warn(message: string) =
  stderr.writeLine("inkpane: " & configPath() & ": " & message)

proc parseColor*(text: string): FColor =
  let hex = text.strip(chars = {'#', ' '})
  if hex.len != 6:
    raise newException(ValueError, "not a #rrggbb colour: " & text)
  let value = parseHexInt(hex)
  FColor(r: float32((value shr 16) and 255) / 255, g: float32((value shr 8) and 255) / 255,
         b: float32(value and 255) / 255, a: 1)

proc parseBool(text: string): bool =
  case text.toLowerAscii
  of "yes", "true", "on", "1": true
  of "no", "false", "off", "0": false
  else: raise newException(ValueError, "expected yes or no: " & text)

proc finiteNumber(raw: string): float =
  result = parseFloat(raw)
  if result.classify in {fcNan, fcInf, fcNegInf}:
    raise newException(ValueError, "expected a finite number")

proc parsePalette(raw: string): seq[FColor] =
  for word in raw.splitWhitespace:
    result.add(parseColor(word))
  if result.len notin 1 .. 8:
    raise newException(ValueError, "needs 1 to 8 colours")

proc apply(settings: var Settings, file: Ini) =
  ## Copies every valid value from `file`; a bad one is reported and the current value kept.
  template read(section, key: string, body: untyped) =
    block:
      let raw {.inject.} = file.get(section, key)
      if raw.len > 0:
        try:
          body
        except ValueError:
          warn("[" & section & "] " & key & ": " & getCurrentExceptionMsg())
  read("colors", "palette"):
    settings.palette = parsePalette(raw)
  read("colors", "active"):
    settings.palette = parsePalette(file.get("palettes", raw))
  read("colors", "start"):
    settings.color = clamp(parseInt(raw), 1, settings.palette.len) - 1
  read("pen", "width"):
    settings.width = clamp(finiteNumber(raw), 1, 64)
  read("pen", "presets"):
    let words = raw.splitWhitespace
    if words.len != 3:
      raise newException(ValueError, "needs 3 widths")
    var presets: array[3, float32]
    for i, word in words:
      presets[i] = clamp(finiteNumber(word), 1, 64)
    settings.presets = presets
  read("pen", "tool"):
    settings.tool = toolNamed(raw)
  read("pen", "fill"):
    settings.fill = parseBool(raw)
  read("pen", "remember"):
    settings.remember = parseBool(raw)
  read("pen", "pressure"):
    settings.pressure = parseBool(raw)
  read("pen", "highlighter_opacity"):
    settings.highlighterOpacity = clamp(finiteNumber(raw), 0.01, 1)
  read("presentation", "clicks"):
    settings.clicks = parseBool(raw)
  read("presentation", "laser_fade_ms"):
    settings.laserFadeMs = uint64(clamp(parseInt(raw), 100, 10000))
  read("toolbar", "layout"):
    if raw notin ["auto", "compact", "vertical"]:
      raise newException(ValueError, "expected auto, compact or vertical")
    settings.toolbarLayout = raw
  read("screenshot", "destination"):
    if raw notin ["file", "clipboard", "both"]:
      raise newException(ValueError, "expected file, clipboard or both")
    settings.destination = raw
  read("toolbar", "visible"):
    settings.toolbar = parseBool(raw)
  read("text", "font"):
    let path = raw.expandTilde
    if not fileExists(path):
      raise newException(ValueError, "no such file: " & raw)
    settings.font = path
  read("screenshot", "folder"):
    settings.screenshotFolder = raw

  # Check the whole mapping at once so swapping two tool keys works.
  var shortcuts = settings.shortcuts
  var used = {'C', 'F', 'S', 'V'}
  for key in ToolOrder:
    let name = ($key.tool).toLowerAscii
    let letter = file.get("shortcuts", name).toUpperAscii
    if letter.len > 0:
      if letter.len != 1 or letter[0] notin {'A' .. 'Z'}:
        warn("[shortcuts] " & name & " needs one letter")
        return
      shortcuts[key.tool] = letter[0]
    let binding = key.boundKey(shortcuts).letter
    if binding in used:
      warn("[shortcuts] duplicate or reserved letter " & $binding)
      return
    used.incl(binding)
  settings.shortcuts = shortcuts

proc readState(): Ini

proc loadSettings*(): Settings =
  ## Defaults, then the user's file; writes the documented defaults if there is none.
  result.apply(parseIni(DefaultConfig))
  let path = configPath()
  if not fileExists(path):
    try:
      createDir(path.parentDir)
      writeFile(path, DefaultConfig)
    except OSError, IOError:
      warn("could not write the default settings: " & getCurrentExceptionMsg())
    return
  try:
    result.apply(parseIni(readFile(path)))
  except IOError, OSError:
    warn(getCurrentExceptionMsg())

  if result.remember:
    let selection = readState().get("", "selection").splitWhitespace
    if selection.len == 2:
      try:
        let tool = toolNamed(selection[0])
        let slot = parseInt(selection[1])
        result.tool = tool
        if slot in 0 .. result.palette.high:
          result.color = slot
      except ValueError:
        discard

proc findFont*(settings: Settings): string =
  ## The configured font, or fontconfig's default sans-serif; empty when there is none.
  if settings.font.len > 0:
    return settings.font
  let (code, file) = run(["fc-match", "-f", "%{file}", "sans-serif"], output = true)
  result = file.strip
  if code != 0 or not fileExists(result):
    result = ""

############################
# State
############################

proc readState(): Ini =
  try:
    result = parseIni(readFile(statePath()))
  except IOError, OSError:
    discard   # no state yet, or unreadable: defaults

proc saveState(key, value: string) =
  ## Sets one value in the state file, keeping the others.
  var text = "# Written by Inkpane.\n"
  for entry in readState():
    if entry.key != key:
      text.add(entry.key & " = \"" & entry.value & "\"\n")
  text.add(key & " = \"" & value & "\"\n")
  let path = statePath()
  try:
    createDir(path.parentDir)
    writeFile(path, text)
  except OSError, IOError:
    stderr.writeLine("inkpane: could not save " & path & ": " & getCurrentExceptionMsg())

proc saveSelection*(settings: Settings, tool: Tool, color: FColor) =
  ## Keep the palette slot, so a changed palette takes effect on the next launch.
  if settings.remember:
    saveState("selection", $tool & " " & $settings.palette.find(color))

proc loadToolbarPlace*(): FPoint =
  ## How far the toolbar was dragged from its default spot (top centre); (0, 0) if never.
  try:
    let words = readState().get("", "toolbar").splitWhitespace
    if words.len == 2:
      result = FPoint(x: finiteNumber(words[0]), y: finiteNumber(words[1]))
  except ValueError:
    discard   # unreadable: the default spot

proc saveToolbarPlace*(place: FPoint) =
  saveState("toolbar", $place.x & " " & $place.y)

proc shortcutNoticeShown*(): bool =
  readState().get("", "shortcut_notice") == "shown"

proc markShortcutNoticeShown*() =
  saveState("shortcut_notice", "shown")
