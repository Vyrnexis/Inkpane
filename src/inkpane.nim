import std/[math, os, parseopt, posix, strutils, tables]

import sdl3

import inkpane/[capture, config, tour]
import inkpane/desktop/[dbus, glib, portal, tray]
import inkpane/draw/[render, scene, text, toolbar]
import inkpane/wayland/overlay

# Inkpane: draw on the screen through a transparent Wayland overlay.
#
# Runs in the background with a tray icon. Meta+Z (GlobalShortcuts portal), a tray
# click, or `inkpane --toggle` opens the overlay on every monitor; toggling again or Esc
# closes it and clears the drawing (Ctrl+Z in the next session brings it back). 1 / V switches to click-through: the drawing stays
# while apps get the mouse and keyboard, until the toolbar or the toggle brings it back.
# Ctrl+S saves a screenshot with the drawing on it. AI clients draw and take screenshots
# through the D-Bus methods below, by way of the inkpane-mcp server.

const
  MinWidth = 1'f32
  MaxWidth = 64'f32
  MaxAiWidth = 500'f32
  WidthStep = 2'f32
  DefaultSpotlightRadius = 140'f32
  MinSpotlightRadius = 40'f32
  MaxSpotlightRadius = 600'f32
  SpotlightStep = 20'f32
  SpotlightFeather = 28'f32
  SpotlightDim = FColor(r: 0, g: 0, b: 0, a: 0.65)
  ToolbarClearance = 24'f32   # a drag this close to the toolbar hides it
  TooltipDelayMs = 600'u64
  TooltipSize = 14'f32
  TourSize = 22'f32       # the tour's step, read from a distance while drawing
  HelpSize = 16'f32
  TextColor = FColor(r: 0.93, g: 0.93, b: 0.95, a: 1)
  HelpKeys = [
    ("2–0 or R D O A L P T H E", "Tools, as in the toolbar"),
    ("N", "Step marker: numbered circle"),
    ("K", "Laser pointer (fades out)"),
    ("S", "Spotlight (wheel or - + resizes)"),
    ("1 / V", "Click-through: apps get mouse and keys"),
    ("Meta+Z", "Back to drawing, or close"),
    ("Shift+1–8", "Colour"),
    ("- +  [ ]  or wheel", "Thinner / thicker"),
    ("F", "Fill rectangles, diamonds, ellipses"),
    ("Shift / Ctrl while dragging", "Square, snap 15° / from the centre"),
    ("Right drag", "Erase"),
    ("Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y", "Undo, redo"),
    ("C / Delete", "Clear (Ctrl+Z undoes it)"),
    ("Ctrl+W / Ctrl+B", "Whiteboard / blackboard"),
    ("Ctrl+S / Ctrl+Shift+S", "Screenshot: area or whole monitor"),
    ("Tab", "Hide the toolbar"),
    ("F1", "This help"),
    ("Esc", "Cancel a drag, else close")]
  Boards = [   # background of each board; Transparent shows the desktop
    FColor(r: 0, g: 0, b: 0, a: 0),
    FColor(r: 0.98, g: 0.98, b: 0.97, a: 1),
    FColor(r: 0.13, g: 0.14, b: 0.15, a: 1)
  ]

  ServiceName = "org.vyrnexis.Inkpane"
  ServicePath = "/org/vyrnexis/Inkpane"
  ServiceInterface = "org.vyrnexis.Inkpane"
  ServiceXml = """
<node>
  <interface name="org.vyrnexis.Inkpane">
    <method name="Toggle"/>
    <method name="Show"/>
    <method name="Hide"/>
    <method name="Quit"/>
    <method name="Tour"/>
    <method name="Status">
      <arg name="open" type="b" direction="out"/>
      <arg name="clickThrough" type="b" direction="out"/>
      <arg name="toolbars" type="a(iiii)" direction="out"/>
    </method>
    <method name="Monitors">
      <arg name="monitors" type="a(siiii)" direction="out"/>
    </method>
    <method name="Draw">
      <arg name="monitor" type="i" direction="in"/>
      <arg name="kind" type="s" direction="in"/>
      <arg name="points" type="a(dd)" direction="in"/>
      <arg name="color" type="s" direction="in"/>
      <arg name="width" type="d" direction="in"/>
      <arg name="filled" type="b" direction="in"/>
      <arg name="text" type="s" direction="in"/>
    </method>
    <method name="DrawMany">
      <arg name="shapes" type="a(isa(dd)sdbs)" direction="in"/>
    </method>
    <method name="Clear">
      <arg name="aiOnly" type="b" direction="in"/>
    </method>
    <method name="UndoAi">
      <arg name="removed" type="b" direction="out"/>
    </method>
    <method name="SetBoard">
      <arg name="board" type="s" direction="in"/>
    </method>
    <method name="Capture">
      <arg name="monitor" type="i" direction="in"/>
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
      <arg name="areaWidth" type="i" direction="in"/>
      <arg name="areaHeight" type="i" direction="in"/>
      <arg name="width" type="i" direction="in"/>
      <arg name="height" type="i" direction="in"/>
      <arg name="path" type="s" direction="out"/>
    </method>
    <method name="GuideStep">
      <arg name="monitor" type="i" direction="in"/>
      <arg name="text" type="s" direction="in"/>
      <arg name="step" type="i" direction="in"/>
      <arg name="total" type="i" direction="in"/>
      <arg name="action" type="s" direction="out"/>
    </method>
  </interface>
</node>"""

  ToggleShortcutId = "toggle-drawing"
  DefaultShortcutHint = "Meta+Z"
  DrawingWaitMs = 50'i32   # while drawing, how often D-Bus (tray, shortcut) is serviced
  LaserWaitMs = 16'i32     # ~60 fps while a laser trail is fading out
  LaserFadeMs = 900'u64
  AiShotNoticeMs = 2000'u64
  AiShotNotice = "AI took a screenshot"
  GuideTimeoutMs = 600_000'u64   # 10 minutes
  GuideTextSize = 15'f32
  GuideButtonSize = 14'f32
  GuidePadX = 18'f32
  GuidePadY = 14'f32
  GuideGap = 12'f32
  GuideButtonPadX = 14'f32
  GuideButtonPadY = 6'f32
  GuideButtonGap = 10'f32
  GuideButtonRadius = 6'f32
  GuideMaxTextWidth = 520'f32
  GuideTopMargin = 56'f32

type
  Command = enum            # values are the D-Bus method names of our service
    CmdNone = ""
    CmdToggle = "Toggle"
    CmdShow = "Show"
    CmdHide = "Hide"
    CmdQuit = "Quit"
    CmdTour = "Tour"
    CmdStatus = "Status"
    CmdMonitors = "Monitors"
    CmdDraw = "Draw"
    CmdDrawMany = "DrawMany"
    CmdClear = "Clear"
    CmdUndoAi = "UndoAi"
    CmdSetBoard = "SetBoard"
    CmdCapture = "Capture"
    CmdGuideStep = "GuideStep"

  Call = object   # a D-Bus method call, answered once the main loop has run it
    command: Command
    parameters: GVariant
    invocation: pointer

  Board = enum
    Transparent, Whiteboard, Blackboard

  GuideAction = enum
    GuideNext, GuideStuck, GuideStop

  GuideCard = object
    active: bool
    invocation: pointer
    overlay: Overlay
    text: string
    step, total: int
    deadline: uint64
    wrapped: string
    wrappedForWidth: float32
    textX: float32
    bounds: FRect
    buttons: array[GuideAction, FRect]

  App = object
    settings: Settings
    overlays: seq[Overlay]
    tool: Tool
    color: FColor
    width: float32
    fill: bool           # new rectangles, diamonds and ellipses are filled
    hideToolbar: bool
    toolbarPlace: FPoint     # offset from the toolbar's default spot, shared by all monitors
    movingToolbar: Overlay   # overlay whose toolbar is being dragged
    grab: FPoint             # pointer minus toolbarPlace when that drag started
    passthrough: bool    # click-through: only the toolbar still takes the pointer
    board: Board
    closed: seq[ClosedDrawing]   # each monitor's last drawing, until the next session
    boardHint: bool      # the AI put the board up: say how to get back to the desktop
    boardTookInput: bool # SetBoard left click-through for the board; restore it on "none"
    drawingOn: Overlay   # overlay that owns the drag in progress (drawing or erasing)
    dragTool: Tool       # tool of that drag: the eraser for a right drag
    dragButton: uint8
    erasedTo: FPoint     # where the eraser drag was last, to sweep from there
    typingOn: Overlay    # overlay with text being typed
    help: bool           # F1 cheat sheet shown
    hoverOn: Overlay     # toolbar button under the pointer, for its tooltip
    hoverButton: int
    hoverSince: uint64
    tooltip: bool        # hovered long enough: show it
    moveCursorShown: bool   # over the toolbar's grip, or dragging the toolbar
    selecting: bool      # Ctrl+S: the next drag or click picks what to capture
    selectOn: Overlay    # overlay of that drag
    selectFrom, selectTo: FPoint
    spotlight: bool      # S: dim everything except a circular cutout around the pointer
    spotlightRadius: float32
    capturing: bool      # a clean frame for a screenshot: none of Inkpane's own UI
    aiShotNoticeUntil: uint64   # show a brief top-right chip after an AI screenshot
    aiGroups: int        # Draw and DrawMany calls so far: each one's items share a group
    guide: GuideCard     # interactive AI walkthrough card waiting for a button click
    tour: Tour
    undos, screenshots, closes: int   # counted for the tour
    warnedNoText: bool
    running: bool
    shortcuts: ShortcutSession

  ClosedDrawing = object
    width, height: float32   # the monitor it was on
    scene: Scene             # empty; Ctrl+Z brings the drawing back

  ActionError = object of CatchableError

const
  GuideButtonLabels: array[GuideAction, string] = ["Next", "I'm stuck", "Stop"]
  GuideActionNames: array[GuideAction, string] = ["next", "stuck", "stop"]

var
  pendingCommands: seq[Command]   # from the tray, the shortcut, keys and signals
  pendingCalls: seq[Call]         # from our D-Bus service
  moveCursor: Cursor              # made the first time the pointer is on the grip

proc notify(message: string) =
  # Desktop notification: Inkpane has no window to say things in.
  try:
    g_variant_unref(call("org.freedesktop.Notifications", "/org/freedesktop/Notifications",
      "org.freedesktop.Notifications", "Notify",
      g_variant_new("(susssasa{sv}i)", "Inkpane".cstring, 0'u32, AppId.cstring,
        "Inkpane".cstring, message.cstring, pointer(nil), pointer(nil), -1'i32)))
  except DBusError:
    discard

proc notifyError(message: string) =
  stderr.writeLine("inkpane: " & message)
  notify(message)

proc textSize(width: float32): float32 =
  ## Text follows the width setting: 6 (the default) gives 27 px.
  12 + width * 2.5

proc markerRadius(width: float32): float32 =
  10 + width * 0.9

proc scale(overlay: Overlay): float32 =
  let pixel = overlay.mesh.pixelSize
  if pixel > 0: 1 / pixel else: 1

proc textMissing(app: var App): bool =
  ## True (and says so once) when SDL3_ttf or a font is missing.
  if textAvailable():
    return false
  if not app.warnedNoText:
    app.warnedNoText = true
    notifyError("Text, step markers and the help need SDL3_ttf: install sdl3_ttf " &
      "(Arch) or libsdl3-ttf (Debian, Ubuntu), then restart Inkpane.")
  true

proc drawing(app: App): bool =
  app.overlays.len > 0

proc overlayFor(app: App, windowId: WindowID): Overlay =
  for overlay in app.overlays:
    if overlay.windowId == windowId:
      return overlay

proc markAllDirty(app: var App) =
  for overlay in app.overlays:
    overlay.dirty = true

proc toolbarHit(app: App, overlay: Overlay): int =
  if app.hideToolbar or not overlay.pointerInside or app.drawingOn != nil or
      app.movingToolbar != nil:
    return -1
  overlay.toolbar.hit(overlay.pointer)

proc toolbarState(app: App, overlay: Overlay): ToolbarState =
  ToolbarState(tool: app.tool, color: app.settings.palette.find(app.color), width: app.width,
    fill: app.fill, passthrough: app.passthrough, selecting: app.selecting,
    hover: app.toolbarHit(overlay))

proc updateToolbar(app: App, overlay: Overlay) =
  overlay.toolbar.update(FPoint(x: overlay.width, y: overlay.height), app.toolbarPlace,
    overlay.mesh.pixelSize, app.toolbarState(overlay), app.settings.palette, app.settings.presets)

proc toolbarInTheWay(app: App, overlay: Overlay): bool =
  ## While dragging under or near the toolbar it steps aside, so it never covers a stroke.
  let b = overlay.toolbar.bounds
  let around = FRect(x: b.x - ToolbarClearance, y: b.y - ToolbarClearance,
    w: b.w + 2 * ToolbarClearance, h: b.h + 2 * ToolbarClearance)
  app.drawingOn == overlay and overlay.pointer in around

proc drawTexts(overlay: Overlay, background: FColor) =
  ## Text items and marker numbers: textures on top of the mesh.
  let renderer = overlay.renderer
  for item in overlay.scene.items.mitems:
    case item.kind
    of Text:
      # A halo keeps text readable over the desktop; a board needs none.
      let size = if item.text.len == 0: FPoint(x: 0, y: lineHeight(item.width))   # just typing
                 else: renderer.drawText(overlay.texts, item.text, item.points[0], item.width,
                   item.shown(background), background.a < 1, overlay.scale)
      item.setBox(size)   # for the eraser and the typing hint
    of Marker:
      let a = item.points[0]
      let b = item.points[1]
      let size = item.width * 0.6
      let extent = measureText(item.text, size)
      let disc = item.shown(background)
      let light = disc.r * 0.3 + disc.g * 0.59 + disc.b * 0.11 > 0.6
      let ink = if light: FColor(r: 0.05, g: 0.05, b: 0.05, a: 1) else: FColor(r: 1, g: 1, b: 1, a: 1)
      discard renderer.drawText(overlay.texts, item.text,
        FPoint(x: (a.x + b.x - extent.x) / 2, y: (a.y + b.y - extent.y) / 2), size, ink, false,
        overlay.scale)
    else:
      discard
  if overlay.scene.editingText:   # caret after the last character
    let item = overlay.scene.items[^1]
    let lines = item.text.split('\n')
    let height = lineHeight(item.width)
    let x = item.points[0].x + measureText(lines[^1], item.width).x + 1
    let y = item.points[0].y + float32(lines.high) * height
    var caret: Mesh
    caret.setPixelSize(overlay.mesh.pixelSize)
    caret.addPath([FPoint(x: x, y: y + 2), FPoint(x: x, y: y + height - 2)], 2,
      item.shown(background))
    renderer.draw(caret)

proc drawChip(overlay: Overlay, text: string, at: FPoint, textSize = TooltipSize) =
  ## A line of text on a dark panel (tooltips and hints); `at` is the text's top-left.
  let size = measureText(text, textSize)
  let pad = round(textSize * 0.57)   # 8 × 4 px around tooltip text
  overlay.renderer.drawBackdrop(FRect(x: at.x - pad, y: at.y - pad / 2, w: size.x + 2 * pad,
    h: size.y + pad), overlay.mesh.pixelSize)
  discard overlay.renderer.drawText(overlay.texts, text, at, textSize, TextColor, false,
    overlay.scale)

proc drawBottomChip(overlay: Overlay, text: string, margin: float32, textSize = TooltipSize) =
  ## A hint centred near the bottom of the screen.
  let size = measureText(text, textSize)
  overlay.drawChip(text, FPoint(x: round((overlay.width - size.x) / 2),
    y: overlay.height - size.y - margin), textSize)

proc drawTopRightChip(overlay: Overlay, text: string, margin = 20'f32, textSize = TooltipSize) =
  ## A subtle notice in the top-right corner.
  let size = measureText(text, textSize)
  let pad = round(textSize * 0.57)
  let x = max(round(overlay.width - size.x - pad - margin), pad + 12)
  let y = round(margin + pad / 2)
  overlay.drawChip(text, FPoint(x: x, y: y), textSize)

proc drawTooltip(app: App, overlay: Overlay) =
  let button = overlay.toolbar.buttons[app.hoverButton]
  let label = overlay.toolbar.label(button)
  let size = measureText(label, TooltipSize)
  let anchor = button.tooltipAnchor
  let x = clamp(anchor.x - size.x / 2, 12, max(overlay.width - size.x - 12, 12))
  var y = anchor.y + 12
  if y + size.y + 4 > overlay.height:   # toolbar dragged to the bottom: above it instead
    y = overlay.toolbar.bounds.y - size.y - 12
  overlay.drawChip(label, FPoint(x: x, y: y))

proc drawTypingHint(overlay: Overlay) =
  ## Under the text being typed: how to finish it.
  const Hint = "Enter  done     Shift+Enter  new line     Esc  cancel"
  let item = overlay.scene.items[^1]
  let size = measureText(Hint, TooltipSize)
  let x = clamp(item.points[0].x + 8, 12, max(overlay.width - size.x - 12, 12))
  var y = item.points[1].y + 12
  if y + size.y + 4 > overlay.height:   # no room below: above the text instead
    y = item.points[0].y - size.y - 12
  overlay.drawChip(Hint, FPoint(x: x, y: y))

proc drawHelp(overlay: Overlay) =
  var keys, actions: seq[string]
  for (key, action) in HelpKeys:
    keys.add(key)
    actions.add(action)
  let keyText = keys.join("\n")
  let actionText = actions.join("\n")
  let keySize = measureText(keyText, HelpSize)
  let actionSize = measureText(actionText, HelpSize)
  let gap = 28'f32
  let w = keySize.x + gap + actionSize.x + 56
  let h = max(keySize.y, actionSize.y) + 48
  let left = round((overlay.width - w) / 2)
  let top = round((overlay.height - h) / 2)
  overlay.renderer.drawBackdrop(FRect(x: left, y: top, w: w, h: h), overlay.mesh.pixelSize)
  discard overlay.renderer.drawText(overlay.texts, keyText, FPoint(x: left + 28, y: top + 24),
    HelpSize, FColor(r: 0.72, g: 0.75, b: 1, a: 1), false, overlay.scale)
  discard overlay.renderer.drawText(overlay.texts, actionText,
    FPoint(x: left + 28 + keySize.x + gap, y: top + 24), HelpSize, TextColor, false, overlay.scale)

proc rectPath(r: FRect): seq[FPoint] =
  @[FPoint(x: r.x, y: r.y), FPoint(x: r.x + r.w, y: r.y), FPoint(x: r.x + r.w, y: r.y + r.h),
    FPoint(x: r.x, y: r.y + r.h), FPoint(x: r.x, y: r.y)]

proc selection(app: App): FRect =
  let a = app.selectFrom
  let b = app.selectTo
  FRect(x: min(a.x, b.x), y: min(a.y, b.y), w: abs(b.x - a.x), h: abs(b.y - a.y))

proc drawSelection(app: App, overlay: Overlay) =
  ## Capture mode: the screen dimmed except the area being dragged, and how it works.
  const Dim = FColor(r: 0, g: 0, b: 0, a: 0.3)
  var mesh: Mesh
  mesh.setPixelSize(overlay.mesh.pixelSize)
  let w = overlay.width
  let h = overlay.height
  if app.selectOn == overlay:
    let r = app.selection
    for band in [FRect(w: w, h: r.y), FRect(y: r.y + r.h, w: w, h: h - r.y - r.h),
                 FRect(y: r.y, w: r.x, h: r.h), FRect(x: r.x + r.w, y: r.y, w: w - r.x - r.w, h: r.h)]:
      if band.w > 0 and band.h > 0:
        mesh.addFill(rectPath(band), Dim)
    mesh.addPath(rectPath(r), 3, FColor(r: 0, g: 0, b: 0, a: 0.45))
    mesh.addPath(rectPath(r), 1.5, FColor(r: 1, g: 1, b: 1, a: 1))
  else:
    mesh.addFill(rectPath(FRect(w: w, h: h)), Dim)
  overlay.renderer.draw(mesh)
  if textAvailable() and app.selectOn != overlay:
    overlay.drawBottomChip("Drag an area     Click / Enter  whole screen     Esc  cancel", 72)

proc drawLaser(app: App, overlay: Overlay, background: FColor) =
  ## Ephemeral glowing trail that tapers and fades over LaserFadeMs.
  if overlay.laserTrail.len == 0:
    return
  let now = getTicks()
  let baseColor = app.color.onBackground(background)
  let baseRadius = max(app.width * 0.65'f32, 3'f32)
  var mesh: Mesh
  mesh.setPixelSize(overlay.mesh.pixelSize)
  var i = 0
  while i < overlay.laserTrail.len:
    var j = i + 1
    while j < overlay.laserTrail.len and not overlay.laserTrail[j].start:
      inc j
    var pts: seq[FPoint]
    var glowRadii, coreRadii: seq[float32]
    var glowColors, coreColors: seq[FColor]
    for k in i ..< j:
      let entry = overlay.laserTrail[k]
      let age = if now > entry.at: float32(now - entry.at) else: 0'f32
      let life = clamp(1'f32 - age / float32(LaserFadeMs), 0'f32, 1'f32)
      if life <= 0'f32:
        continue
      let r = baseRadius * (0.35'f32 + 0.65'f32 * life)
      pts.add(entry.point)
      glowRadii.add(r * 2.2'f32)
      coreRadii.add(r)
      glowColors.add(FColor(r: baseColor.r, g: baseColor.g, b: baseColor.b, a: 0.28'f32 * life))
      coreColors.add(FColor(
        r: min(baseColor.r + 0.35'f32, 1'f32),
        g: min(baseColor.g + 0.35'f32, 1'f32),
        b: min(baseColor.b + 0.35'f32, 1'f32),
        a: 0.95'f32 * life))
    if pts.len > 0:
      mesh.addTaperedPath(pts, glowRadii, glowColors)
      mesh.addTaperedPath(pts, coreRadii, coreColors)
      if pts.len > 1:
        mesh.addDisc(pts[^1], coreRadii[^1] * 1.15'f32, coreColors[^1])
    i = j
  overlay.renderer.draw(mesh)

proc roundedRectPath(rect: FRect, radius: float32): seq[FPoint] =
  const CornerSegments = 5
  let r = min(radius, min(rect.w, rect.h) / 2)
  let corners = [
    (FPoint(x: rect.x + rect.w - r, y: rect.y + r), -PI / 2),
    (FPoint(x: rect.x + rect.w - r, y: rect.y + rect.h - r), 0.0),
    (FPoint(x: rect.x + r, y: rect.y + rect.h - r), PI / 2),
    (FPoint(x: rect.x + r, y: rect.y + r), PI)
  ]
  for (c, start) in corners:
    for i in 0 .. CornerSegments:
      let angle = float32(start + float(i) / CornerSegments * PI / 2)
      result.add(FPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r))
  result.add(result[0])

proc wrapGuideText(text: string, size, maxWidth: float32): string =
  var lines: seq[string]
  for paragraph in text.split('\n'):
    var line = ""
    for word in paragraph.splitWhitespace():
      let candidate = if line.len == 0: word else: line & " " & word
      if line.len > 0 and measureText(candidate, size).x > maxWidth:
        lines.add(line)
        line = word
      else:
        line = candidate
    lines.add(line)
  lines.join("\n")

proc guideDisplayText(guide: GuideCard): string =
  if guide.step > 0 and guide.total > 0:
    "Step " & $guide.step & " of " & $guide.total & " · " & guide.text
  elif guide.step > 0:
    "Step " & $guide.step & " · " & guide.text
  else:
    guide.text

proc guideHit(app: App, overlay: Overlay): int =
  if not app.guide.active or app.guide.overlay != overlay or not overlay.pointerInside or
      app.drawingOn != nil or app.movingToolbar != nil:
    return -1
  for a in GuideAction:
    if overlay.pointer in app.guide.buttons[a]:
      return ord(a)
  -1

proc layoutGuide(app: var App, overlay: Overlay) =
  if not app.guide.active or app.guide.overlay != overlay or not textAvailable():
    return
  let maxTextW = clamp(overlay.width - 2 * GuidePadX - 40'f32, 160'f32, GuideMaxTextWidth)
  if app.guide.wrapped.len == 0 or abs(app.guide.wrappedForWidth - maxTextW) > 0.5'f32:
    app.guide.wrapped = wrapGuideText(app.guide.guideDisplayText(), GuideTextSize, maxTextW)
    app.guide.wrappedForWidth = maxTextW
  let textExtent = measureText(app.guide.wrapped, GuideTextSize)
  var buttonWidths: array[GuideAction, float32]
  var buttonsW = 0'f32
  var buttonH = 0'f32
  for a in GuideAction:
    let sz = measureText(GuideButtonLabels[a], GuideButtonSize)
    buttonWidths[a] = ceil(sz.x + 2 * GuideButtonPadX)
    buttonsW += buttonWidths[a]
    buttonH = max(buttonH, ceil(sz.y + 2 * GuideButtonPadY))
  buttonsW += float32(ord(high(GuideAction))) * GuideButtonGap
  let cardW = ceil(max(textExtent.x, buttonsW) + 2 * GuidePadX)
  let cardH = ceil(GuidePadY + textExtent.y + GuideGap + buttonH + GuidePadY)
  let cardX = clamp(round((overlay.width - cardW) / 2), 12'f32, max(overlay.width - cardW - 12'f32, 12'f32))
  let bar = overlay.toolbar.bounds
  let barAtTopCentre = not app.hideToolbar and bar.w > 0 and bar.y < 140'f32 and
    bar.x < cardX + cardW and bar.x + bar.w > cardX
  let rawY = if barAtTopCentre: bar.y + bar.h + 12'f32 else: GuideTopMargin
  let cardY = clamp(round(rawY), 12'f32, max(overlay.height - cardH - 12'f32, 12'f32))
  app.guide.bounds = FRect(x: cardX, y: cardY, w: cardW, h: cardH)
  app.guide.textX = if '\n' in app.guide.wrapped: cardX + GuidePadX
                    else: round(cardX + (cardW - textExtent.x) / 2)
  var bx = round(cardX + (cardW - buttonsW) / 2)
  let by = round(cardY + GuidePadY + textExtent.y + GuideGap)
  for a in GuideAction:
    app.guide.buttons[a] = FRect(x: bx, y: by, w: buttonWidths[a], h: buttonH)
    bx += buttonWidths[a] + GuideButtonGap

proc drawGuideCard(app: App, overlay: Overlay) =
  overlay.renderer.drawBackdrop(app.guide.bounds, overlay.mesh.pixelSize)
  var mesh: Mesh
  mesh.setPixelSize(overlay.mesh.pixelSize)
  mesh.addPath(roundedRectPath(app.guide.bounds, min(7'f32, app.guide.bounds.h / 2)),
    1'f32, FColor(r: 1, g: 1, b: 1, a: 0.14))
  let hover = app.guideHit(overlay)
  for a in GuideAction:
    let r = app.guide.buttons[a]
    let hovered = hover == ord(a)
    let fill = case a
      of GuideNext:
        if hovered: FColor(r: 0.24, g: 0.74, b: 0.42, a: 0.98)
        else: FColor(r: 0.18, g: 0.62, b: 0.34, a: 0.92)
      of GuideStuck:
        if hovered: FColor(r: 0.36, g: 0.37, b: 0.45, a: 0.98)
        else: FColor(r: 0.25, g: 0.26, b: 0.32, a: 0.94)
      of GuideStop:
        if hovered: FColor(r: 0.76, g: 0.24, b: 0.26, a: 0.98)
        else: FColor(r: 0.32, g: 0.22, b: 0.24, a: 0.94)
    mesh.addFill(roundedRectPath(r, min(GuideButtonRadius, r.h / 2)), fill)
  overlay.renderer.draw(mesh)
  discard overlay.renderer.drawText(overlay.texts, app.guide.wrapped,
    FPoint(x: app.guide.textX, y: app.guide.bounds.y + GuidePadY),
    GuideTextSize, TextColor, false, overlay.scale)
  for a in GuideAction:
    let r = app.guide.buttons[a]
    let label = GuideButtonLabels[a]
    let sz = measureText(label, GuideButtonSize)
    let pos = FPoint(x: round(r.x + (r.w - sz.x) / 2), y: round(r.y + (r.h - sz.y) / 2))
    discard overlay.renderer.drawText(overlay.texts, label, pos, GuideButtonSize,
      FColor(r: 1, g: 1, b: 1, a: 1), false, overlay.scale)

proc clickableRects(app: App, overlay: Overlay): seq[FRect] =
  if not app.hideToolbar and overlay.toolbar.bounds.w > 0 and overlay.toolbar.bounds.h > 0:
    result.add(overlay.toolbar.bounds)
  if app.guide.active and app.guide.overlay == overlay and
      app.guide.bounds.w > 0 and app.guide.bounds.h > 0:
    result.add(app.guide.bounds)

proc render(app: var App, overlay: Overlay) =
  ## One frame, not yet presented.
  let renderer = overlay.renderer
  let background = Boards[ord(app.board)]
  discard renderer.setRenderDrawColorFloat(background.r, background.g, background.b, background.a)
  discard renderer.renderClear()
  overlay.mesh.setBackground(background)
  overlay.mesh.update(overlay.scene)
  renderer.draw(overlay.mesh)
  renderer.drawActiveShape(overlay.mesh, overlay.scene)
  overlay.drawTexts(background)
  if not app.capturing and overlay.laserTrail.len > 0:
    app.drawLaser(overlay, background)
  if app.spotlight and not app.capturing:
    var mask: Mesh
    mask.setPixelSize(overlay.mesh.pixelSize)
    mask.addSpotlight(overlay.width, overlay.height, overlay.pointer, app.spotlightRadius,
      SpotlightFeather, SpotlightDim, overlay.pointerInside)
    renderer.draw(mask)
  # While capturing, only the drawing: none of Inkpane's own UI ends up in the screenshot.
  let toolbarShown = not (app.hideToolbar or app.capturing) and not app.toolbarInTheWay(overlay)
  if toolbarShown:
    let prevBounds = overlay.toolbar.bounds
    app.updateToolbar(overlay)
    if app.passthrough and app.movingToolbar == nil and overlay.toolbar.bounds != prevBounds:
      overlay.setPassthrough(true, app.clickableRects(overlay))
    renderer.draw(overlay.toolbar)
  if app.guide.active and app.guide.overlay == overlay and not app.capturing and textAvailable():
    let prevGuide = app.guide.bounds
    app.layoutGuide(overlay)
    if app.passthrough and app.movingToolbar == nil and app.guide.bounds != prevGuide:
      overlay.setPassthrough(true, app.clickableRects(overlay))
    app.drawGuideCard(overlay)
  if app.selecting and not app.capturing:
    app.drawSelection(overlay)
  if app.tour.active and not app.capturing and textAvailable():
    overlay.drawBottomChip(app.tour.hint, 40, TourSize)
  elif app.boardHint and not app.capturing and textAvailable():
    let key = if app.board == Whiteboard: "Ctrl+W" else: "Ctrl+B"
    overlay.drawBottomChip(key & "  back to your desktop     Esc  close", 28)
  let overToolbar = toolbarShown and overlay.pointer in overlay.toolbar.bounds
  let overGuide = app.guide.active and app.guide.overlay == overlay and
    overlay.pointer in app.guide.bounds
  let laserDragging = app.drawingOn == overlay and app.dragTool == Laser
  if overlay.pointerInside and not overlay.scene.drawing and not laserDragging and
      not overToolbar and not overGuide and not (app.passthrough or app.capturing):
    # Preview of what a click or drag makes, at its real size, with a dark halo so it
    # shows on both light and dark content: the pen tip, the eraser, the marker, or a
    # text cursor as tall as a line of text.
    let p = overlay.pointer
    let color = if app.tool == Eraser: FColor(r: 1, g: 1, b: 1, a: 0.9)
                else: toolColor(app.tool, app.color).onBackground(background)
    if app.selecting:   # crosshair
      for (width, ink) in [(4'f32, FColor(r: 0, g: 0, b: 0, a: 0.45)),
                           (1.5'f32, FColor(r: 1, g: 1, b: 1, a: 1))]:
        var cross: Mesh
        cross.setPixelSize(overlay.mesh.pixelSize)
        cross.addPath([FPoint(x: p.x - 12, y: p.y), FPoint(x: p.x + 12, y: p.y)], width, ink)
        cross.addPath([FPoint(x: p.x, y: p.y - 12), FPoint(x: p.x, y: p.y + 12)], width, ink)
        renderer.draw(cross)
    elif app.tool == Text:
      let half = lineHeight(textSize(app.width)) / 2
      let serif = max(half / 4, 3)
      for (width, ink) in [(4'f32, FColor(r: 0, g: 0, b: 0, a: 0.45)), (1.5'f32, color)]:
        var beam: Mesh
        beam.setPixelSize(overlay.mesh.pixelSize)
        beam.addPath([FPoint(x: p.x, y: p.y - half), FPoint(x: p.x, y: p.y + half)], width, ink)
        for y in [p.y - half, p.y + half]:
          beam.addPath([FPoint(x: p.x - serif, y: y), FPoint(x: p.x + serif, y: y)], width, ink)
        renderer.draw(beam)
    else:
      let radius = case app.tool
        of Eraser: EraserRadius
        of Marker: markerRadius(app.width)
        else: max(toolWidth(app.tool, app.width) / 2, 2)
      renderer.drawRing(p, radius + 1, 3, FColor(r: 0, g: 0, b: 0, a: 0.45))
      renderer.drawRing(p, radius, 1.5, color)
  if overlay.scene.editingText and not app.capturing:
    overlay.drawTypingHint()
  if toolbarShown and app.tooltip and app.hoverOn == overlay:
    app.drawTooltip(overlay)
  if not app.capturing and textAvailable() and app.aiShotNoticeUntil > 0 and
      getTicks() < app.aiShotNoticeUntil:
    overlay.drawTopRightChip(AiShotNotice)
  if app.help and not app.capturing:
    overlay.drawHelp()
  overlay.texts.endFrame()

proc redraw(app: var App, overlay: Overlay) =
  app.render(overlay)
  discard overlay.renderer.renderPresent()
  overlay.dirty = false

proc follow(app: var App, overlay: Overlay, point: FPoint) =
  ## Moves the drag in progress to `point`; Shift and Ctrl shape rectangles, lines etc.
  let mods = getModState()
  if app.dragTool == Eraser:
    discard overlay.scene.eraseAlong(app.erasedTo, point)
    app.erasedTo = point
  elif app.dragTool == Laser:
    let now = getTicks()
    if overlay.laserTrail.len == 0:
      overlay.laserTrail.add(LaserPoint(point: point, at: now, start: true))
    else:
      let last = overlay.laserTrail[^1].point
      if length(point.x - last.x, point.y - last.y) >= 1.5'f32:
        overlay.laserTrail.add(LaserPoint(point: point, at: now, start: false))
  else:
    discard overlay.scene.moveTo(point, (mods and KMOD_SHIFT) != 0, (mods and KMOD_CTRL) != 0)
  overlay.dirty = true

proc setPassthrough(app: var App, on: bool) =
  app.passthrough = on
  for overlay in app.overlays:
    if on and not app.hideToolbar:
      app.updateToolbar(overlay)
    if on and app.guide.active and app.guide.overlay == overlay:
      app.layoutGuide(overlay)
    overlay.setPassthrough(on, app.clickableRects(overlay))
  app.markAllDirty()

proc finishGuide(app: var App, action: string) =
  ## Completes the active guide card's deferred D-Bus call and removes the card.
  if not app.guide.active:
    return
  let overlay = app.guide.overlay
  let inv = app.guide.invocation
  app.guide = GuideCard()
  if inv != nil:
    reply(inv, g_variant_new("(s)", action.cstring))
  if overlay != nil and overlay in app.overlays:
    if app.passthrough:
      overlay.setPassthrough(true, app.clickableRects(overlay))
    overlay.dirty = true

proc startTyping(app: var App, overlay: Overlay, at: FPoint) =
  ## Text starts where clicked, the first line centred on the pointer.
  let size = textSize(app.width)
  overlay.scene.begin(Text, FPoint(x: at.x, y: at.y - lineHeight(size) / 2), app.color, size)
  discard startTextInput(overlay.window)
  app.typingOn = overlay
  overlay.dirty = true

proc stopTyping(app: var App, keep: bool) =
  ## Commits the text (empty text is dropped) or, without `keep`, throws it away.
  let overlay = app.typingOn
  if overlay == nil:
    return
  if keep: overlay.scene.finish(FPoint()) else: overlay.scene.cancel()
  discard stopTextInput(overlay.window)
  app.typingOn = nil
  overlay.dirty = true

proc typingKey(app: var App, event: KeyboardEvent) =
  ## While typing, keys edit the text instead of running shortcuts.
  let scene = addr app.typingOn.scene
  let ctrl = (event.`mod` and KMOD_CTRL) != 0
  case event.key
  of SDLK_ESCAPE:
    app.stopTyping(keep = false)
    return
  of SDLK_RETURN, SDLK_KP_ENTER:
    if (event.`mod` and KMOD_SHIFT) != 0:
      scene[].typeText("\n")
    else:
      app.stopTyping(keep = true)
      return
  of SDLK_BACKSPACE:
    scene[].deleteLast()
  of SDLK_V:
    if ctrl:
      let clip = getClipboardText()
      if clip != nil:
        scene[].typeText(($clip).replace("\r", ""))
        sdlFree(clip)
  else:
    discard
  app.typingOn.dirty = true

############################
# Screenshots
############################

proc runtimeDir(): string =
  result = getEnv("XDG_RUNTIME_DIR", getTempDir()) / "inkpane"
  createDir(result)

proc grabDesktop(app: var App): string =
  ## A screenshot of the whole desktop, drawing included but none of Inkpane's own UI;
  ## returns the PNG's path. Input is released meanwhile, so a permission dialog from the
  ## desktop (the first time) is never covered by the overlay.
  if not pngAvailable():
    raise newException(ActionError, "Screenshots need SDL 3.4 or SDL3_image.")
  app.capturing = true
  for round in 1 .. 2:   # the second present waits until the first, clean one is shown
    for overlay in app.overlays:
      app.redraw(overlay)
  for overlay in app.overlays:
    overlay.setPassthrough(true, FRect())
  try:
    let fake = getEnv("INKPANE_TEST_SCREENSHOT")   # tests: this PNG instead of the portal,
    if fake.len > 0:                                # with the drawing laid over it
      result = runtimeDir() / "test-shot.png"
      var layers: seq[ptr Surface]
      for overlay in app.overlays:
        app.render(overlay)
        layers.add(overlay.renderer.renderReadPixels(nil))
        discard overlay.renderer.renderPresent()
      let ok = composite(fake, result, monitors(), layers)
      for layer in layers:
        if not layer.isNil: destroySurface(layer)
      if not ok:
        raise newException(ActionError, "Could not compose the test screenshot.")
    else:
      result = takeScreenshot()
  finally:
    app.capturing = false
    app.setPassthrough(app.passthrough)   # input back, and the UI redrawn

proc saveCapture(app: var App, monitor: int, area: Rect, width, height: int, path: string) =
  ## Saves `area` of `monitor` (zero size: all of it) to `path`, scaled to width × height.
  let shot = app.grabDesktop()
  let image = crop(shot, monitors(), monitor, area, width, height)
  try:
    removeFile(shot)   # the portal's copy: ours is saved below
  except OSError:
    discard
  if image.isNil:
    raise newException(ActionError, "Could not read the screenshot: " & $getError())
  defer: destroySurface(image)
  if not save(image, path):
    raise newException(ActionError, "Could not save " & path & ": " & $getError())

proc screenshot(app: var App, overlay: Overlay, area: Rect) =
  ## Ctrl+S: saves into the screenshot folder and puts it on the clipboard.
  let path = newScreenshotPath(screenshotFolder(app.settings.screenshotFolder))
  try:
    app.saveCapture(app.overlays.find(overlay), area, 0, 0, path)
  except CatchableError:
    notifyError("Screenshot failed: " & getCurrentExceptionMsg())
    return
  inc app.screenshots
  let shown = if path.startsWith(getHomeDir()): "~/" & path.relativePath(getHomeDir()) else: path
  notify("Screenshot saved to " & shown &
    (if copyToClipboard(path): " and copied to the clipboard." else: "."))

proc startSelecting(app: var App, on: bool) =
  if on and not pngAvailable():
    notifyError("Screenshots need SDL 3.4 (or SDL3_image): update SDL3 and restart Inkpane.")
    return
  if on:
    app.spotlight = false
  app.selecting = on
  app.selectOn = nil
  app.markAllDirty()

proc activeOverlay(app: App, fallback: Overlay): Overlay =
  ## The overlay under the pointer, falling back to `fallback` or the first overlay.
  for overlay in app.overlays:
    if overlay.pointerInside:
      return overlay
  if fallback != nil: fallback
  elif app.overlays.len > 0: app.overlays[0]
  else: nil

proc screenshotMonitor(app: var App, fallback: Overlay) =
  ## Whole-monitor screenshot of the overlay under the pointer (or fallback).
  let overlay = app.activeOverlay(fallback)
  if overlay == nil:
    return
  if not pngAvailable():
    notifyError("Screenshots need SDL 3.4 (or SDL3_image): update SDL3 and restart Inkpane.")
    return
  if app.selecting:
    app.startSelecting(false)
  app.screenshot(overlay, Rect())

proc finishSelecting(app: var App) =
  ## Mouse up in capture mode: a drag captures that area, a click the whole monitor.
  let overlay = app.selectOn
  let r = app.selection
  app.startSelecting(false)
  let area = if r.w >= 4 and r.h >= 4: Rect(x: cint(r.x), y: cint(r.y), w: cint(r.w), h: cint(r.h))
             else: Rect()
  app.screenshot(overlay, area)

proc press(app: var App, button: Button) =
  ## A toolbar button. Any but click-through itself goes back to drawing, as in Excalidraw.
  case button.kind
  of GripButton:
    return   # dragged, not pressed
  of PassButton:
    app.spotlight = false
    app.startSelecting(false)
    app.boardTookInput = false
    app.setPassthrough(not app.passthrough)
    return
  else:
    if app.passthrough:
      app.boardTookInput = false
      app.setPassthrough(false)
  case button.kind
  of GripButton, PassButton: discard
  of CaptureButton: app.startSelecting(not app.selecting)
  of ToolButton:
    app.tool = ToolOrder[button.index].tool
    app.spotlight = false
    app.startSelecting(false)
  of FillButton: app.fill = not app.fill
  of ColorButton: app.color = app.settings.palette[button.index]
  of WidthButton: app.width = app.settings.presets[button.index]
  app.markAllDirty()

proc keyFor(key: ToolKey, event: KeyboardEvent): bool =
  ## Number keys by position, so any keyboard layout works; letters by what they type.
  let digit = case key.digit
    of -1: -1
    of 0: ord(SCANCODE_0)
    else: ord(SCANCODE_1) + key.digit - 1
  ord(event.scancode) == digit or event.key == Keycode(ord(key.letter.toLowerAscii))

proc tourView(app: App): TourView =
  result = TourView(color: app.settings.palette.find(app.color), width: app.width,
    board: ord(app.board), undos: app.undos, screenshots: app.screenshots, closes: app.closes,
    open: app.overlays.len > 0, toolbar: not app.hideToolbar)
  for overlay in app.overlays:
    for i in 0 ..< overlay.scene.items.len - ord(overlay.scene.drawing):
      let item = overlay.scene.items[i].addr
      inc result.counts[item.kind]
      inc result.items
      if item.filled: inc result.filled

proc changeWidth(app: var App, step: float32) =
  app.width = clamp(app.width + step, MinWidth, MaxWidth)
  app.markAllDirty()

proc changeSize(app: var App, direction: int) =
  let sign = float32(direction)
  if app.spotlight:
    app.spotlightRadius = clamp(app.spotlightRadius + sign * SpotlightStep,
      MinSpotlightRadius, MaxSpotlightRadius)
    app.markAllDirty()
  else:
    app.changeWidth(sign * WidthStep)

proc handleKey(app: var App, event: KeyboardEvent) =
  if app.typingOn != nil:
    app.typingKey(event)
    return
  let ctrl = (event.`mod` and KMOD_CTRL) != 0
  let shift = (event.`mod` and KMOD_SHIFT) != 0
  let target = if app.drawingOn != nil: app.drawingOn else: app.overlayFor(event.windowID)
  if shift and event.scancode in SCANCODE_1 .. SCANCODE_8:
    let index = ord(event.scancode) - ord(SCANCODE_1)
    if index < app.settings.palette.len:
      app.color = app.settings.palette[index]
      app.markAllDirty()
    return
  if not (ctrl or shift) and app.drawingOn == nil:
    if event.scancode == SCANCODE_1 or event.key == SDLK_V:
      app.spotlight = false
      app.startSelecting(false)
      app.boardTookInput = false
      app.setPassthrough(true)
      return
    for key in ToolOrder:
      if key.keyFor(event):
        app.tool = key.tool
        app.spotlight = false
        app.startSelecting(false)
        return
  case event.key
  of SDLK_ESCAPE:
    if app.drawingOn != nil:   # drop the shape being dragged, keep drawing
      if app.dragTool == Laser:
        app.drawingOn.laserTrail.setLen(0)
      else:
        app.drawingOn.scene.cancel()
      app.drawingOn.dirty = true
      app.drawingOn = nil
    elif app.selecting:
      app.startSelecting(false)
    elif app.spotlight:
      app.spotlight = false
      app.markAllDirty()
    elif app.help:
      app.help = false
      app.markAllDirty()
    else:
      pendingCommands.add(CmdHide)
  of SDLK_RIGHT, SDLK_LEFT:
    if app.tour.active:
      app.tour.skip((if event.key == SDLK_RIGHT: 1 else: -1), app.tourView)
      app.markAllDirty()
  of SDLK_F1:
    if not app.textMissing:
      app.help = not app.help
      app.markAllDirty()
  of SDLK_F:
    app.fill = not app.fill
    app.markAllDirty()
  of SDLK_TAB:
    app.hideToolbar = not app.hideToolbar
    app.markAllDirty()
  of SDLK_DELETE, SDLK_C:
    if not ctrl:   # Ctrl+C is copy by habit, never a clear
      for overlay in app.overlays:
        overlay.scene.clear()
        overlay.laserTrail.setLen(0)
      app.drawingOn = nil
      app.markAllDirty()
  of SDLK_Z:
    if ctrl and target != nil:
      let changed = if shift: target.scene.redo() else: target.scene.undo()
      target.dirty = target.dirty or changed
      if changed and not shift: inc app.undos
  of SDLK_RETURN, SDLK_KP_ENTER:
    if app.selecting:
      app.screenshotMonitor(target)
  of SDLK_S:
    if ctrl and app.drawingOn == nil:
      if shift:
        app.screenshotMonitor(target)
      else:
        app.startSelecting(not app.selecting)
    elif not (ctrl or shift) and app.drawingOn == nil:
      app.spotlight = not app.spotlight
      if app.spotlight:
        app.startSelecting(false)
      app.markAllDirty()
  of SDLK_W, SDLK_B:
    if ctrl:   # Ctrl+W whiteboard, Ctrl+B blackboard; the same key again goes back
      let board = if event.key == SDLK_W: Whiteboard else: Blackboard
      app.board = if app.board == board: Transparent else: board
      app.boardHint = false
      app.boardTookInput = false
      app.markAllDirty()
  of SDLK_Y:
    if ctrl and target != nil:
      target.dirty = target.scene.redo() or target.dirty
  of SDLK_MINUS, SDLK_KP_MINUS:
    app.changeSize(-1)
  of SDLK_PLUS, SDLK_EQUALS, SDLK_KP_PLUS:
    app.changeSize(1)
  else:
    # [ and ] by position, as on a US keyboard: elsewhere they need AltGr or are missing.
    if event.scancode == SCANCODE_LEFTBRACKET: app.changeSize(-1)
    elif event.scancode == SCANCODE_RIGHTBRACKET: app.changeSize(1)

proc syncDisplays(app: var App) =
  ## Keeps overlays in step when monitors are plugged in or unplugged while drawing.
  syncOverlays(app.overlays)
  if app.drawingOn != nil and app.drawingOn notin app.overlays:
    app.drawingOn = nil
  if app.typingOn != nil and app.typingOn notin app.overlays:
    app.typingOn = nil
  if app.movingToolbar != nil and app.movingToolbar notin app.overlays:
    app.movingToolbar = nil
  if app.hoverOn != nil and app.hoverOn notin app.overlays:
    app.hoverOn = nil
    app.hoverButton = -1
    app.tooltip = false
  if app.selectOn != nil and app.selectOn notin app.overlays:
    app.selectOn = nil
  if app.guide.active and app.guide.overlay notin app.overlays:
    app.finishGuide("stop")
  if app.overlays.len == 0:
    app.passthrough = false
    app.selecting = false
    app.spotlight = false
    app.help = false
    app.board = Transparent
    app.boardHint = false
    app.boardTookInput = false
    app.aiShotNoticeUntil = 0
    setTrayDrawing(false)
    return
  for overlay in app.overlays:
    app.updateToolbar(overlay)
  if app.passthrough:
    app.setPassthrough(true)
  else:
    app.markAllDirty()

proc handleEvent(app: var App, event: Event) =
  case event.`type`
  of EVENT_QUIT:
    app.finishGuide("stop")
    app.running = false
  of EVENT_KEY_DOWN, EVENT_KEY_UP:
    if event.key.key in [SDLK_LSHIFT, SDLK_RSHIFT, SDLK_LCTRL, SDLK_RCTRL]:
      if app.drawingOn != nil:   # pressing or releasing a modifier reshapes the drag
        app.follow(app.drawingOn, app.drawingOn.pointer)
    elif event.`type` == EVENT_KEY_DOWN:
      app.handleKey(event.key)
  of EVENT_TEXT_INPUT:
    if app.typingOn != nil:
      app.typingOn.scene.typeText($event.text.text)
      app.typingOn.dirty = true
  of EVENT_MOUSE_MOTION:
    let overlay = app.overlayFor(event.motion.windowID)
    if overlay == nil:
      return
    let point = FPoint(x: event.motion.x, y: event.motion.y)
    overlay.pointer = point
    overlay.pointerInside = true
    if app.drawingOn == overlay:
      app.follow(overlay, point)
    elif app.selectOn == overlay:
      app.selectTo = point
    elif app.movingToolbar == overlay:
      app.toolbarPlace = FPoint(x: point.x - app.grab.x, y: point.y - app.grab.y)
      app.markAllDirty()
    overlay.dirty = true
  of EVENT_MOUSE_BUTTON_DOWN:
    let overlay = app.overlayFor(event.button.windowID)
    let button = event.button.button
    if overlay != nil and app.drawingOn == nil and int(button) in [BUTTON_LEFT, BUTTON_RIGHT]:
      let point = FPoint(x: event.button.x, y: event.button.y)
      overlay.pointer = point
      overlay.pointerInside = true
      app.stopTyping(keep = true)   # a click anywhere finishes the text being typed
      if app.guide.active and app.guide.overlay == overlay and point in app.guide.bounds:
        if int(button) == BUTTON_LEFT:
          let hit = app.guideHit(overlay)
          if hit >= 0:
            app.finishGuide(GuideActionNames[GuideAction(hit)])
        return
      let pressed = app.toolbarHit(overlay)
      if pressed >= 0 and overlay.toolbar.buttons[pressed].kind != GripButton:
        if int(button) == BUTTON_LEFT:
          app.press(overlay.toolbar.buttons[pressed])
        return
      if not app.hideToolbar and point in overlay.toolbar.bounds:
        if int(button) == BUTTON_LEFT:   # the grip, or the background between buttons
          app.movingToolbar = overlay
          app.grab = FPoint(x: point.x - app.toolbarPlace.x, y: point.y - app.toolbarPlace.y)
        return
      if app.selecting:   # left drag picks the area, right click cancels
        if int(button) == BUTTON_LEFT:
          app.selectOn = overlay
          app.selectFrom = point
          app.selectTo = point
        else:
          app.startSelecting(false)
        return
      app.dragTool = if int(button) == BUTTON_RIGHT: Eraser else: app.tool
      if app.dragTool in Placed:
        if not app.textMissing:
          if app.dragTool == Text:
            app.startTyping(overlay, point)
          else:
            overlay.scene.addMarker(point, markerRadius(app.width), app.color)
            overlay.dirty = true
        return
      app.dragButton = button
      if app.dragTool == Eraser:
        discard overlay.scene.eraseAt(point)
        app.erasedTo = point
      elif app.dragTool == Laser:
        overlay.laserTrail.add(LaserPoint(point: point, at: getTicks(), start: true))
      else:
        overlay.scene.begin(app.tool, point, app.color, app.width, app.fill)
      app.drawingOn = overlay
      overlay.dirty = true
  of EVENT_MOUSE_BUTTON_UP:
    if app.movingToolbar != nil and int(event.button.button) == BUTTON_LEFT:
      app.toolbarPlace = app.movingToolbar.toolbar.offset   # as clamped to the screen
      app.movingToolbar = nil
      saveToolbarPlace(app.toolbarPlace)
      if app.passthrough:
        app.setPassthrough(true)   # the clickable area moved with the toolbar
      return
    if app.selectOn != nil and int(event.button.button) == BUTTON_LEFT:
      app.selectTo = FPoint(x: event.button.x, y: event.button.y)
      app.finishSelecting()
      return
    if app.drawingOn != nil and event.button.button == app.dragButton:
      if app.dragTool == Laser:
        let point = FPoint(x: event.button.x, y: event.button.y)
        if app.drawingOn.laserTrail.len > 0:
          let last = app.drawingOn.laserTrail[^1].point
          if length(point.x - last.x, point.y - last.y) >= 0.5'f32:
            app.drawingOn.laserTrail.add(LaserPoint(point: point, at: getTicks(), start: false))
      elif app.dragTool != Eraser:
        let mods = getModState()
        app.drawingOn.scene.finish(FPoint(x: event.button.x, y: event.button.y),
          (mods and KMOD_SHIFT) != 0, (mods and KMOD_CTRL) != 0)
      app.drawingOn.dirty = true
      app.drawingOn = nil
  of EVENT_MOUSE_WHEEL:
    if event.wheel.y == 0:
      return   # horizontal scroll
    app.changeSize(if event.wheel.y > 0: 1 else: -1)
  of EVENT_WINDOW_MOUSE_LEAVE:
    let overlay = app.overlayFor(event.window.windowID)
    if overlay != nil:
      overlay.pointerInside = false
      overlay.dirty = true
  of EVENT_WINDOW_PIXEL_SIZE_CHANGED, EVENT_WINDOW_DISPLAY_SCALE_CHANGED:
    let overlay = app.overlayFor(event.window.windowID)
    if overlay != nil:
      overlay.updateRenderScale()
      overlay.dirty = true
  of EVENT_DISPLAY_ADDED, EVENT_DISPLAY_REMOVED:
    if app.drawing:
      app.syncDisplays()
  else:
    discard

############################
# Draw Mode
############################

proc showOverlays(app: var App) =
  if app.drawing:
    return
  try:
    app.overlays = openOverlays()
  except OverlayError:
    notifyError(getCurrentExceptionMsg())
    return
  if app.tour.active:
    app.board = Whiteboard
  # Ctrl+Z on a fresh session undoes the close, as long as the monitors are the same.
  if app.closed.len == app.overlays.len:
    for i, overlay in app.overlays:
      if app.closed[i].width == overlay.width and app.closed[i].height == overlay.height:
        overlay.scene = move(app.closed[i].scene)
  app.closed.setLen(0)
  for overlay in app.overlays:
    app.updateToolbar(overlay)
  setTrayDrawing(true)

proc hideOverlays(app: var App) =
  # Closing takes the drawing off screen, but keeps it for one Ctrl+Z in the next session.
  if not app.drawing:
    return
  inc app.closes
  app.tour.active = app.tour.keepsOnClose
  app.closed.setLen(0)
  for overlay in app.overlays:
    overlay.laserTrail.setLen(0)
    app.closed.add(ClosedDrawing(width: overlay.width, height: overlay.height,
      scene: overlay.scene.stash()))
    overlay.close()
  app.overlays.setLen(0)
  app.finishGuide("stop")
  app.drawingOn = nil
  app.typingOn = nil
  app.movingToolbar = nil
  app.hoverOn = nil
  app.tooltip = false
  app.help = false
  app.passthrough = false
  app.board = Transparent   # the next session starts over the desktop again
  app.boardHint = false
  app.boardTookInput = false
  app.selecting = false
  app.selectOn = nil
  app.spotlight = false
  app.aiShotNoticeUntil = 0
  setTrayDrawing(false)

proc startTour(app: var App) =
  ## Opens on the whiteboard with the first step at the bottom.
  if app.textMissing:   # the steps are text
    return
  app.showOverlays()
  if not app.drawing:
    return
  if app.passthrough:
    app.setPassthrough(false)
  app.board = Whiteboard
  app.boardHint = false
  app.boardTookInput = false
  app.spotlight = false
  app.help = false
  app.tour.begin(app.tourView)
  app.markAllDirty()

proc runCommand(app: var App, command: Command) =
  case command
  of CmdToggle:
    if app.passthrough:
      app.boardTookInput = false
      app.setPassthrough(false)
    elif app.drawing: app.hideOverlays()
    else: app.showOverlays()
  of CmdShow:
    if app.passthrough:
      app.boardTookInput = false
      app.setPassthrough(false)
    else: app.showOverlays()
  of CmdHide: app.hideOverlays()
  of CmdQuit:
    app.finishGuide("stop")
    app.running = false
  of CmdTour: app.startTour()
  of CmdNone, CmdStatus .. CmdGuideStep: discard   # D-Bus calls with arguments: answer()

############################
# Drawn by an AI (inkpane-mcp)
############################

proc openForAi(app: var App) =
  ## The AI draws without taking the mouse and keyboard: a closed overlay opens in
  ## click-through. One the user is drawing on stays as it is.
  if app.drawing:
    return
  app.showOverlays()
  if not app.drawing:
    raise newException(ActionError, "Could not open the overlay.")
  app.setPassthrough(true)

type AiShape = object   # one shape from Draw or DrawMany, checked and ready to add
  monitor: int
  tool: Tool
  path: seq[FPoint]
  ink: FColor
  size: float32
  filled: bool
  text: string
  number: int   # step markers: 0 picks the next number

proc finite(value: SomeFloat): bool =
  classify(value) notin {fcNan, fcInf, fcNegInf}

proc aiShape(app: var App, shape: GVariant, monitorCount: int): AiShape =
  ## Reads and checks one (isa(dd)sdbs) without changing anything, so a list of shapes
  ## is refused as a whole before any of it is drawn.
  var monitor: int32
  var kind, color, text: cstring
  var points: GVariant
  var width: cdouble
  var filled: cint
  g_variant_get(shape, "(i&s@a(dd)&sdb&s)", addr monitor, addr kind, addr points,
    addr color, addr width, addr filled, addr text)
  defer: g_variant_unref(points)
  if not finite(width) or width < 0 or width > float64(MaxAiWidth):
    raise newException(ValueError, "Width must be between 0 and " & $int(MaxAiWidth) & ".")
  var path: seq[FPoint]
  for i in 0 ..< int(g_variant_n_children(points)):
    let point = g_variant_get_child_value(points, csize_t(i))
    var x, y: cdouble
    g_variant_get(point, "(dd)", addr x, addr y)
    g_variant_unref(point)
    let fx = float32(x)
    let fy = float32(y)
    if not finite(fx) or not finite(fy):
      raise newException(ValueError, "Point coordinates must be finite numbers.")
    path.add(FPoint(x: fx, y: fy))

  let tool = toolNamed($kind)
  if tool == Eraser:
    raise newException(ValueError, "The AI can't erase; use Clear or UndoAi.")
  if tool == Laser:
    raise newException(ValueError, "The AI can't use the laser pointer.")
  let (fits, needs) = case tool
    of Marker: (path.len == 1, "1 point")
    of Text: (path.len in 1 .. 2, "1 point (top-left), or 2 to centre it in their box")
    of Pen: (path.len >= 2, "2 or more points")
    else: (path.len == 2, "2 points")
  if not fits:
    raise newException(ValueError, $kind & " needs " & needs)
  if tool == Text and ($text).len == 0:
    raise newException(ValueError, "Text needs some text.")
  if tool in Placed and app.textMissing:
    raise newException(ValueError, "Text and step markers need SDL3_ttf, which is not installed.")
  if monitor notin 0'i32 ..< int32(monitorCount):
    raise newException(ValueError, "No monitor " & $monitor)
  result = AiShape(monitor: int(monitor), tool: tool, path: path,
    ink: (if ($color).len == 0: app.settings.palette[0] else: parseColor($color)),
    size: float32(width), filled: filled != 0, text: $text)
  if tool == Marker:
    result.number = if ($text).len == 0: 0 else: parseInt($text)   # ValueError: refused
    if result.number notin 0 .. 999:
      raise newException(ValueError, "A step number goes from 1 to 999.")

proc aiDraw(app: var App, shapes: seq[AiShape]) =
  ## Adds checked shapes; together they are one step for UndoAi.
  if shapes.len == 0:
    return
  app.openForAi()
  for s in shapes:
    if s.monitor >= app.overlays.len:
      raise newException(ValueError, "No overlay on monitor " & $s.monitor)
  inc app.aiGroups
  let group = app.aiGroups
  for s in shapes:
    let overlay = app.overlays[s.monitor]
    case s.tool
    of Marker:
      overlay.scene.addMarker(s.path[0], (if s.size > 0: s.size else: 15), s.ink, group,
        s.number)
    of Text:
      let fontSize = if s.size > 0: s.size else: 24
      var at = s.path[0]
      if s.path.len == 2:   # centred in the box of the two points
        let extent = measureText(s.text, fontSize)
        at = FPoint(x: (s.path[0].x + s.path[1].x - extent.x) / 2,
          y: (s.path[0].y + s.path[1].y - extent.y) / 2)
      overlay.scene.addItem(aiItem(Text, @[at], s.ink, fontSize, group, text = s.text))
    else:
      overlay.scene.addItem(aiItem(s.tool, s.path, s.ink, (if s.size > 0: s.size else: 4),
        group, s.filled))
    overlay.dirty = true

proc aiUndo(app: var App): bool =
  ## Removes what is left of the AI's newest call (one Draw or DrawMany) on every monitor;
  ## items the user already erased or undid by hand don't make it reach further back.
  var group = 0
  for overlay in app.overlays:
    group = max(group, overlay.scene.newestAiGroup)
  for overlay in app.overlays:
    if group > 0 and overlay.scene.clearAi(group):
      overlay.dirty = true
      result = true

proc startGuideStep(app: var App, parameters: GVariant, invocation: pointer) =
  ## Shows the interactive walkthrough card and defers the D-Bus reply until a button is
  ## clicked, the overlay closes, a newer GuideStep replaces it, or the timeout expires.
  var monitor, step, total: int32
  var rawText: cstring
  g_variant_get(parameters, "(i&sii)", addr monitor, addr rawText, addr step, addr total)
  let body = ($rawText).replace("\r", "").strip()
  if body.len == 0:
    raise newException(ValueError, "Guide step text must not be empty.")
  if app.textMissing:
    raise newException(ValueError, "Guide cards need SDL3_ttf, which is not installed.")
  if monitor notin 0'i32 ..< int32(monitors().len):
    raise newException(ValueError, "No monitor " & $monitor)
  app.openForAi()
  if int(monitor) >= app.overlays.len:
    raise newException(ValueError, "No overlay on monitor " & $monitor)
  if app.guide.active:
    app.finishGuide("replaced")
  let overlay = app.overlays[int(monitor)]
  app.guide = GuideCard(
    active: true,
    invocation: invocation,
    overlay: overlay,
    text: body,
    step: int(step),
    total: int(total),
    deadline: getTicks() + GuideTimeoutMs
  )
  app.layoutGuide(overlay)
  if app.passthrough:
    overlay.setPassthrough(true, app.clickableRects(overlay))
  overlay.dirty = true

proc answer(app: var App, command: Command, parameters: GVariant): GVariant =
  ## Runs a call to our D-Bus service; the result is its reply.
  case command
  of CmdNone, CmdToggle .. CmdTour:
    app.runCommand(command)
  of CmdStatus:
    # For inkpane-mcp before it clicks for the AI: a click must reach the app below,
    # not draw (drawing mode) or press Inkpane's toolbar (x, y, w, h per monitor).
    let bars = newBuilder("a(iiii)")
    for overlay in app.overlays:
      let b = if app.hideToolbar: FRect() else: overlay.toolbar.bounds
      g_variant_builder_add(bars, "(iiii)", cint(b.x), cint(b.y), cint(ceil(b.w)), cint(ceil(b.h)))
    result = g_variant_new("(bb@a(iiii))", cint(app.drawing), cint(app.passthrough), bars.finish())
  of CmdMonitors:
    let list = newBuilder("a(siiii)")
    for m in monitors():
      g_variant_builder_add(list, "(siiii)", m.name.cstring, m.bounds.x, m.bounds.y,
        m.bounds.w, m.bounds.h)
    result = g_variant_new("(@a(siiii))", list.finish())
  of CmdDraw:
    app.aiDraw(@[app.aiShape(parameters, monitors().len)])
  of CmdDrawMany:
    let list = g_variant_get_child_value(parameters, 0)   # parameters is (a(isa(dd)sdbs))
    defer: g_variant_unref(list)
    let monitorCount = monitors().len
    var shapes: seq[AiShape]
    for i in 0 ..< int(g_variant_n_children(list)):
      let shape = g_variant_get_child_value(list, csize_t(i))
      defer: g_variant_unref(shape)
      try:
        shapes.add(app.aiShape(shape, monitorCount))
      except ValueError as e:
        raise newException(ValueError, "Shape " & $i & ": " & e.msg)
    app.aiDraw(shapes)
  of CmdClear:
    var aiOnly: cint
    g_variant_get(parameters, "(b)", addr aiOnly)
    if aiOnly == 0:   # everything goes, including what the user is typing or dragging
      app.stopTyping(keep = false)
      app.drawingOn = nil
    for overlay in app.overlays:
      if aiOnly != 0: discard overlay.scene.clearAi() else: overlay.scene.clear()
      overlay.dirty = true
  of CmdUndoAi:
    result = g_variant_new("(b)", cint(app.aiUndo()))
  of CmdSetBoard:
    var name: cstring
    g_variant_get(parameters, "(&s)", addr name)
    let board = case $name
      of "none": Transparent
      of "whiteboard": Whiteboard
      of "blackboard": Blackboard
      else: raise newException(ValueError, "Board must be none, whiteboard or blackboard.")
    app.openForAi()
    app.board = board
    # A board hides the screen, so click-through has nothing to offer: the keyboard
    # comes to Inkpane, where Ctrl+W / Ctrl+B and Esc work, and a hint says so.
    app.boardHint = board != Transparent
    if app.boardHint:
      if app.passthrough:
        app.setPassthrough(false)
        app.boardTookInput = true
    elif app.boardTookInput:
      app.boardTookInput = false
      if not app.passthrough:
        app.setPassthrough(true)
    app.markAllDirty()
  of CmdCapture:
    var monitor, x, y, w, h, width, height: int32
    g_variant_get(parameters, "(iiiiiii)", addr monitor, addr x, addr y, addr w, addr h,
      addr width, addr height)
    if monitor notin 0'i32 ..< int32(monitors().len):
      raise newException(ValueError, "No monitor " & $monitor)
    if width < 0 or height < 0 or width > 16384 or height > 16384:
      raise newException(ValueError, "Bad size " & $width & " × " & $height)
    if w < 0 or h < 0:
      raise newException(ValueError, "Bad area " & $w & " × " & $h)
    let path = runtimeDir() / "capture.png"
    app.saveCapture(monitor, Rect(x: x, y: y, w: w, h: h), width, height, path)
    if app.drawing:
      app.aiShotNoticeUntil = getTicks() + AiShotNoticeMs
      app.markAllDirty()
    result = g_variant_new("(s)", path.cstring)
  of CmdGuideStep:
    discard   # deferred reply: handled by startGuideStep() in collectCommands()

############################
# Background Services
############################

proc serviceMethod(methodName: string, parameters: GVariant, invocation: pointer) =
  # Queued and answered from the main loop (collectCommands), which for Capture can take
  # a while.
  for command in CmdToggle .. CmdGuideStep:
    if methodName == $command:
      pendingCalls.add(Call(command: command, parameters: g_variant_ref(parameters),
        invocation: invocation))
      return
  reply(invocation)

proc bindToggleShortcut(app: var App) =
  # May show the desktop's shortcut confirmation dialog the first time.
  if not globalShortcutsAvailable():
    setTrayShortcutHint("")
    return
  try:
    app.shortcuts = bindShortcuts([ShortcutBinding(
      id: ToggleShortcutId, description: "Toggle drawing on screen", trigger: "LOGO+z")])
    # The desktop keeps any key the user already confirmed or chose; show that one.
    if app.shortcuts.triggers.hasKey(ToggleShortcutId):
      setTrayShortcutHint(app.shortcuts.triggers[ToggleShortcutId])
  except CatchableError:
    setTrayShortcutHint("")
    # Once only: on compositors like Niri it fails at every start, and the user binds
    # `inkpane --toggle` in the compositor instead.
    if not shortcutNoticeShown():
      markShortcutNoticeShown()
      notifyError("Global shortcut unavailable (" & getCurrentExceptionMsg() &
        "). Bind `inkpane --toggle` to a key in your compositor, or use the tray icon.")

proc hasActiveLaser(app: App): bool =
  for overlay in app.overlays:
    if overlay.laserTrail.len > 0:
      return true

proc updateLasers(app: var App) =
  ## Drops expired laser points and marks active trails dirty so the fade animates.
  let now = getTicks()
  for overlay in app.overlays:
    if app.drawingOn == overlay and app.dragTool == Laser:
      if overlay.laserTrail.len == 0:
        overlay.laserTrail.add(LaserPoint(point: overlay.pointer, at: now, start: true))
      elif overlay.laserTrail[^1].point == overlay.pointer:
        overlay.laserTrail[^1].at = now
    if overlay.laserTrail.len == 0:
      continue
    var first = 0
    while first < overlay.laserTrail.len:
      let entry = overlay.laserTrail[first]
      if now >= entry.at and now - entry.at >= LaserFadeMs:
        inc first
      else:
        break
    if first >= overlay.laserTrail.len:
      overlay.laserTrail.setLen(0)
    elif first > 0:
      overlay.laserTrail = overlay.laserTrail[first .. ^1]
      overlay.laserTrail[0].start = true
    overlay.dirty = true

proc updateCursor(app: var App) =
  ## A move cursor over the toolbar's grip and while the toolbar is dragged.
  let grip = app.movingToolbar != nil or (app.hoverOn != nil and app.hoverButton >= 0 and
    app.hoverOn.toolbar.buttons[app.hoverButton].kind == GripButton)
  if grip != app.moveCursorShown:
    app.moveCursorShown = grip
    if grip and moveCursor == nil:
      moveCursor = createSystemCursor(SYSTEM_CURSOR_MOVE)
    discard setCursor(if grip: moveCursor else: getDefaultCursor())

proc updateTooltip(app: var App) =
  ## A tooltip appears once the pointer rests on a toolbar button for a moment.
  var on: Overlay = nil
  var button = -1
  for overlay in app.overlays:
    let hit = app.toolbarHit(overlay)
    if hit >= 0:
      on = overlay
      button = hit
  if on != app.hoverOn or button != app.hoverButton:
    if app.tooltip and app.hoverOn != nil:
      app.hoverOn.dirty = true   # take the old tooltip away
    app.hoverOn = on
    app.hoverButton = button
    app.hoverSince = getTicks()
    app.tooltip = false
  elif on != nil and not app.tooltip and getTicks() - app.hoverSince >= TooltipDelayMs:
    app.tooltip = textAvailable()
    on.dirty = app.tooltip

proc collectCommands(app: var App) =
  dbus.pump()
  for action in takeTrayActions():
    pendingCommands.add(case action
      of TrayToggle: CmdToggle
      of TrayStartStop: (if app.drawing: CmdHide else: CmdShow)
      of TrayTour: CmdTour
      of TrayQuit: CmdQuit)
  for shortcutId in app.shortcuts.takeActivated():
    if shortcutId == ToggleShortcutId:
      pendingCommands.add(CmdToggle)
  let commands = pendingCommands
  pendingCommands.setLen(0)
  for command in commands:
    app.runCommand(command)
  let calls = pendingCalls
  pendingCalls.setLen(0)
  for call in calls:
    try:
      if call.command == CmdGuideStep:
        app.startGuideStep(call.parameters, call.invocation)
      else:
        reply(call.invocation, app.answer(call.command, call.parameters))
    except CatchableError:
      g_dbus_method_invocation_return_dbus_error(call.invocation,
        "org.vyrnexis.Inkpane.Error.Failed", getCurrentExceptionMsg().cstring)
    g_variant_unref(call.parameters)

proc onWaylandReadable(fd: cint, condition: cuint, data: pointer): cint {.cdecl.} =
  # Only wakes the idle loop; SDL reads the events. A hang-up means the compositor is gone.
  if (condition and (GIoErr or GIoHup)) != 0:
    pendingCommands.add(CmdQuit)
    return 0
  1

proc onQuitSignal(data: pointer): cint {.cdecl.} =
  pendingCommands.add(CmdQuit)
  1

proc forwardToRunningInstance(command: Command): int =
  # Another Inkpane owns the bus name: pass the request on (plain `inkpane` toggles).
  let methodName = $(if command == CmdNone: CmdToggle else: command)
  try:
    g_variant_unref(call(ServiceName, ServicePath, ServiceInterface, methodName))
    0
  except DBusError:
    stderr.writeLine("inkpane: could not reach the running instance: " & getCurrentExceptionMsg())
    1

proc usage() =
  echo """Usage: inkpane [--toggle | --on | --off | --tour | --quit]

Starts Inkpane in the background (tray icon). With an instance already running,
the options control it; plain `inkpane` then toggles drawing.

  --toggle   start or stop drawing
  --on       start drawing
  --off      stop drawing and clear
  --tour     learn the keys: a short guided tour on the whiteboard
  --quit     quit the running instance"""

proc run(): int =
  var command = CmdNone
  for kind, key, value in getopt():
    if kind in {cmdLongOption, cmdShortOption}:
      case key
      of "toggle": command = CmdToggle
      of "on": command = CmdShow
      of "off": command = CmdHide
      of "tour": command = CmdTour
      of "quit": command = CmdQuit
      of "h", "help":
        usage()
        return 0
      else:
        usage()
        return 2

  try:
    if not requestName(ServiceName):
      return forwardToRunningInstance(command)
  except DBusError:
    stderr.writeLine("inkpane: D-Bus unavailable: " & getCurrentExceptionMsg())
    return 1
  if command in {CmdQuit, CmdHide}:
    echo "inkpane: not running"
    return 0

  discard setHint(HINT_NO_SIGNAL_HANDLERS, "1")   # GLib handles SIGINT/SIGTERM below
  # Only Wayland works. Without this, SDL picks X11 on compositors lacking fifo-v1 (Niri).
  discard setHintWithPriority(HINT_VIDEO_DRIVER, "wayland", HINT_OVERRIDE)
  if not init(INIT_VIDEO):
    notifyError("Inkpane needs a Wayland session: " & $getError())
    return 1
  defer: sdl3.quit()

  let settings = loadSettings()
  setFontLookup(proc (): string = settings.findFont())
  var app = App(settings: settings, color: settings.palette[settings.color], width: settings.width,
    tool: settings.tool, fill: settings.fill, hideToolbar: not settings.toolbar,
    toolbarPlace: loadToolbarPlace(), spotlightRadius: DefaultSpotlightRadius, running: true)
  exportObject(ServicePath, ServiceXml, ServiceInterface, serviceMethod)
  startTray(ServiceName, DefaultShortcutHint)
  defer:
    app.finishGuide("stop")
    app.hideOverlays()

  # Before any overlay: the first time, the desktop asks the user to confirm the shortcut,
  # and a full-screen overlay would cover that dialog while this waits for the answer.
  app.bindToggleShortcut()
  if command in {CmdShow, CmdToggle}:
    app.showOverlays()
  elif command == CmdTour:
    app.startTour()

  # With no overlay there is no SDL window, and SDL can then only busy-poll for events.
  # So while idle, sleep in GLib instead: D-Bus, the Wayland socket and quit signals wake it.
  discard g_unix_fd_add(waylandFd(), GIoIn or GIoErr or GIoHup, onWaylandReadable, nil)
  for signal in [SIGINT, SIGTERM]:
    discard g_unix_signal_add(signal, onQuitSignal, nil)

  var event: Event
  while app.running:
    if app.drawing:
      let waitMs = if app.hasActiveLaser(): LaserWaitMs else: DrawingWaitMs
      if waitEventTimeout(event, waitMs):
        app.handleEvent(event)
    else:
      dbus.wait()
    while pollEvent(event):
      app.handleEvent(event)
    app.collectCommands()
    app.updateLasers()
    if app.aiShotNoticeUntil > 0 and getTicks() >= app.aiShotNoticeUntil:
      app.aiShotNoticeUntil = 0
      app.markAllDirty()
    if app.guide.active and getTicks() >= app.guide.deadline:
      app.finishGuide("timeout")
    if app.tour.active and app.tour.update(app.tourView):
      app.markAllDirty()
    app.updateTooltip()
    app.updateCursor()
    for overlay in app.overlays:
      if overlay.closedByCompositor():
        pendingCommands.add(CmdHide)
      elif overlay.dirty:
        app.redraw(overlay)
  0

when isMainModule:
  quit(run())
