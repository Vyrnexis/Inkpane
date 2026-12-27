import std/[os, unittest]

import sdl3

import ../src/inkpane/config
import ../src/inkpane/draw/scene

# loadSettings reads and may write the user's config; point it at a temp dir instead.
let root = getTempDir() / "inkpane-test-config-" & $getCurrentProcessId()
putEnv("XDG_CONFIG_HOME", root / "config")
putEnv("XDG_STATE_HOME", root / "state")

proc writeConfig(text: string) =
  createDir(configPath().parentDir)
  writeFile(configPath(), text)

proc freshConfig() =
  removeDir(root)

suite "parseColor":
  test "valid":
    let c = parseColor("#ff8000")
    check c.r == 1.0'f32
    check abs(c.g - 128'f32 / 255) < 0.001
    check c.b == 0.0'f32
    check c.a == 1.0'f32
  test "without hash":
    check parseColor("0000ff").b == 1.0'f32
  test "bad length":
    expect ValueError: discard parseColor("#fff")
    expect ValueError: discard parseColor("#ff00001")
    expect ValueError: discard parseColor("")
  test "bad hex":
    expect ValueError: discard parseColor("#gg0000")

suite "loadSettings":
  setup:
    freshConfig()
  teardown:
    freshConfig()

  test "paths follow XDG_CONFIG_HOME":
    check configPath() == root / "config" / "inkpane" / "inkpane.conf"

  test "defaults, and the default file gets written":
    let s = loadSettings()
    check s.palette.len == 8
    check s.color == 0
    check s.width == 6'f32
    check s.presets == [2'f32, 6, 14]
    check s.tool == Pen
    check not s.fill
    check s.toolbar
    check s.font == ""
    check s.screenshotFolder == ""
    check fileExists(configPath())
    check loadSettings().palette.len == 8   # reading the written file gives the same

  test "user values override defaults":
    writeConfig("[pen]\nwidth = 10\ntool = arrow\nfill = yes\n[toolbar]\nvisible = no\n" &
      "[colors]\npalette = \"#ff0000 #00ff00\"\nstart = 2\n")
    let s = loadSettings()
    check s.width == 10'f32
    check s.tool == Arrow
    check s.fill
    check not s.toolbar
    check s.palette.len == 2
    check s.color == 1

  test "bad values keep the defaults":
    writeConfig("[pen]\nwidth = wide\ntool = brush\n[colors]\npalette = \"nope\"\n")
    let s = loadSettings()
    check s.width == 6'f32
    check s.tool == Pen
    check s.palette.len == 8

  test "width is clamped":
    writeConfig("[pen]\nwidth = 500\n")
    check loadSettings().width == 64'f32

  test "~ expands in the font path":
    let home = root / "home"
    createDir(home)
    writeFile(home / "my.ttf", "")
    let oldHome = getEnv("HOME")
    putEnv("HOME", home)
    defer: putEnv("HOME", oldHome)
    writeConfig("[text]\nfont = \"~/my.ttf\"\n")
    check loadSettings().font == home / "my.ttf"

  test "a missing font file is ignored":
    writeConfig("[text]\nfont = \"/nonexistent/font.ttf\"\n")
    check loadSettings().font == ""

  test "toolbar place round-trips through the state file":
    check loadToolbarPlace() == FPoint(x: 0, y: 0)
    saveToolbarPlace(FPoint(x: 12.5, y: -3))
    check loadToolbarPlace() == FPoint(x: 12.5, y: -3)
    check not shortcutNoticeShown()
    markShortcutNoticeShown()
    check shortcutNoticeShown()
    check loadToolbarPlace() == FPoint(x: 12.5, y: -3)

  test "presets and nonfinite widths are rejected as a whole":
    writeConfig("[pen]\nwidth = nan\npresets = 9 10 invalid\nhighlighter_opacity = inf")
    let s = loadSettings()
    check s.width == 6
    check s.presets == [2'f32, 6, 14]
    check s.highlighterOpacity == 0.35'f32

  test "named palettes, key swaps, presentation and output settings":
    writeConfig("""[colors]
active = ocean
[palettes]
ocean = "#ff0000 #0000ff"
[shortcuts]
pen = a
arrow = p
[presentation]
clicks = yes
laser_fade_ms = 1200
[toolbar]
layout = vertical
[screenshot]
destination = clipboard
[pen]
pressure = no
remember = yes
highlighter_opacity = 0.45""")
    let s = loadSettings()
    check s.palette == @[parseColor("#ff0000"), parseColor("#0000ff")]
    check s.shortcuts[Pen] == 'A'
    check s.shortcuts[Arrow] == 'P'
    check s.laserFadeMs == 1200 and s.clicks
    check s.toolbarLayout == "vertical"
    check s.destination == "clipboard"
    check not s.pressure
    check s.highlighterOpacity == 0.45'f32
    saveSelection(s, Text, s.palette[1])
    check loadSettings().tool == Text
    check loadSettings().color == 1
    writeConfig("[pen]\nremember = no")
    check loadSettings().tool == Pen
    check loadSettings().color == 0

  test "invalid shortcut mappings leave all defaults intact":
    for letter in ["a", "c", "xx"]:
      writeConfig("[shortcuts]\npen = " & letter)
      check loadSettings().shortcuts[Pen] == '\0'
