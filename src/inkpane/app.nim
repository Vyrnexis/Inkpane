# Included by inkpane.nim to keep application state private.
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
    ("Tools", "Tools, as in the toolbar"),
    ("Marker", "Step marker: numbered circle"),
    ("Laser", "Laser pointer (fades out)"),
    ("S", "Spotlight (wheel or - + resizes)"),
    ("1 / V", "Click-through: apps get mouse and keys"),
    ("Meta+Z", "Back to drawing, or close"),
    ("Shift+1–8", "Colour"),
    ("- +  [ ]  or wheel", "Thinner / thicker"),
    ("F", "Fill rectangles, diamonds, ellipses"),
    ("Shift / Ctrl while dragging", "Square, snap 15° / from the centre"),
    ("Right drag", "Erase"),
    ("Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y", "Undo, redo"),
    ("Ctrl+Shift+Delete", "Clear AI marks from every session"),
    ("C / Delete", "Clear (Ctrl+Z undoes it)"),
    ("Ctrl+W / Ctrl+B", "Whiteboard / blackboard"),
    ("Ctrl+S / Ctrl+Shift+S", "Screenshot: area or whole monitor"),
    ("Tab", "Hide the toolbar"),
    ("Alt+drag / Alt+Delete", "Move / delete under pointer. Double-click with Text to edit"),
    ("F2 / F3 / F4", "Freeze / magnify frozen desktop / hide marks"),
    ("F5 / Home / Shift+C", "Reload settings / reset toolbar / clear monitor"),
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
    <method name="ApplyBatch">
      <arg name="shapes" type="a(isa(dd)sdbs)" direction="in"/>
      <arg name="clear" type="s" direction="in"/>
      <arg name="board" type="s" direction="in"/>
    </method>
    <method name="Status2">
      <arg name="open" type="b" direction="out"/>
      <arg name="clickThrough" type="b" direction="out"/>
      <arg name="toolbars" type="a(iiii)" direction="out"/>
      <arg name="guides" type="a(iiii)" direction="out"/>
    </method>
    <method name="CancelGuide">
    </method>
    <method name="GuideAt">
      <arg name="monitor" type="i" direction="in"/>
      <arg name="text" type="s" direction="in"/>
      <arg name="step" type="i" direction="in"/>
      <arg name="total" type="i" direction="in"/>
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
      <arg name="w" type="i" direction="in"/>
      <arg name="h" type="i" direction="in"/>
      <arg name="action" type="s" direction="out"/>
    </method>
    <signal name="InputStopped"/>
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
    CmdStatus2 = "Status2"
    CmdApplyBatch = "ApplyBatch"
    CmdCancelGuide = "CancelGuide"
    CmdGuideAt = "GuideAt"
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
    owner: string
    target: FRect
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
    hidden, magnify, freezing: bool
    penDrag: bool
    penPressure: float32
    clickUntil, modeUntil: uint64
    clickOn: Overlay
    clickAt: FPoint
    capturing: bool      # a clean frame for a screenshot: none of Inkpane's own UI
    aiShotNoticeUntil: uint64   # show a brief top-right chip after an AI screenshot
    aiGroups: int        # Draw and DrawMany calls so far: each one's items share a group
    guide: GuideCard     # interactive AI walkthrough card waiting for a button click
    tour: Tour
    undos, screenshots: int   # counted for the tour
    warnedNoText: bool
    running: bool
    shortcuts: ShortcutSession

  ClosedDrawing = object
    displayId: DisplayID
    width, height: float32   # the monitor it was on
    scene: Scene             # empty; Ctrl+Z brings the drawing back

  ActionError = object of CatchableError

const
  GuideButtonLabels: array[GuideAction, string] = ["Next", "I'm stuck", "Stop"]
  GuideActionNames: array[GuideAction, string] = ["next", "stuck", "stop"]

var
  lostOwners: seq[string]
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
