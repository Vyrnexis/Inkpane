import std/[tempfiles, math, os, parseopt, posix, strutils, tables]

import sdl3

import inkpane/[capture, config, tour]
import inkpane/desktop/[dbus, glib, portal, tray]
import inkpane/draw/[render, scene, text, toolbar]
import inkpane/wayland/[overlay, layershell]
import inkpane/version

# Inkpane: draw on the screen through a transparent Wayland overlay.
#
# Runs in the background with a tray icon. Meta+Z (GlobalShortcuts portal), a tray
# click, or `inkpane --toggle` opens the overlay on every monitor; toggling again or Esc
# closes it and clears the drawing (Ctrl+Z in the next session brings it back). 1 / V switches to click-through: the drawing stays
# while apps get the mouse and keyboard, until the toolbar or the toggle brings it back.
# Ctrl+S saves a screenshot with the drawing on it. AI clients draw and take screenshots
# through the D-Bus methods below, by way of the inkpane-mcp server.

include inkpane/app

include inkpane/presentation

proc pressure(app: App): float32 =
  if app.penDrag and app.settings.pressure: clamp(app.penPressure, 0.1'f32, 1'f32) else: 1

proc follow(app: var App, overlay: Overlay, point: FPoint) =
  ## Moves the drag in progress to `point`; Shift and Ctrl shape rectangles, lines etc.
  let mods = getModState()
  if overlay.scene.moving:
    overlay.scene.moveItem(point)
  elif app.dragTool == Eraser:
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
    discard overlay.scene.moveTo(point, (mods and KMOD_SHIFT) != 0, (mods and KMOD_CTRL) != 0, app.pressure)
  overlay.dirty = true

proc thaw(app: var App) =
  app.magnify = false
  for overlay in app.overlays:
    if overlay.frozen != nil:
      destroyTexture(overlay.frozen)
      overlay.frozen = nil
      overlay.dirty = true

proc setPassthrough(app: var App, on: bool) =
  if app.passthrough != on: app.modeUntil = getTicks() + 900
  if on:
    app.thaw()
    app.board = Transparent
    app.boardHint = false
    app.boardTookInput = false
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

include inkpane/screenshots

include inkpane/input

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
  # Ctrl+Z on a fresh session undoes the close, as long as the monitors are the same.
  if app.closed.len == app.overlays.len:
    for i, overlay in app.overlays:
      if app.closed[i].displayId == overlay.displayId and app.closed[i].width == overlay.width and app.closed[i].height == overlay.height:
        overlay.scene = move(app.closed[i].scene)
  app.closed.setLen(0)
  for overlay in app.overlays:
    app.updateToolbar(overlay)
  setTrayDrawing(true)

proc hideOverlays(app: var App) =
  # Closing takes the drawing off screen, but keeps it for one Ctrl+Z in the next session.
  if not app.drawing:
    return
  app.thaw()
  app.hidden = false
  app.clickOn = nil
  app.settings.saveSelection(app.tool, app.color)
  app.tour.active = false
  app.closed.setLen(0)
  for overlay in app.overlays:
    overlay.scene.cancelMove()
    overlay.scene.endErase()
    overlay.laserTrail.setLen(0)
    app.closed.add(ClosedDrawing(displayId: overlay.displayId, width: overlay.width, height: overlay.height,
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
  app.thaw()
  app.startSelecting(false)
  app.hidden = false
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

include inkpane/service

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
      if now >= entry.at and now - entry.at >= app.settings.laserFadeMs:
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

proc onOwnerChanged(conn: GDBusConnection, sender, path, iface, signal: cstring,
    parameters: GVariant, data: pointer) {.cdecl.} =
  var name, previous, current: cstring
  g_variant_get(parameters, "(&s&s&s)", addr name, addr previous, addr current)
  if name[0] == ':' and current[0] == '\0': lostOwners.add($name)

proc collectCommands(app: var App) =
  dbus.pump()
  for action in takeTrayActions():
    if action == TrayStopInput:
      emitSignal(ServicePath, ServiceInterface, "InputStopped")
      app.finishGuide("stop")
      continue
    pendingCommands.add(case action
      of TrayStopInput: CmdNone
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
      if call.command in {CmdGuideStep, CmdGuideAt}:
        app.startGuideStep(call.parameters, call.invocation, call.command == CmdGuideAt)
      else:
        reply(call.invocation, app.answer(call.command, call.parameters, $g_dbus_method_invocation_get_sender(call.invocation)))
    except CatchableError:
      g_dbus_method_invocation_return_dbus_error(call.invocation,
        "org.vyrnexis.Inkpane.Error.Failed", getCurrentExceptionMsg().cstring)
    g_variant_unref(call.parameters)
  if app.guide.active and app.guide.owner in lostOwners: app.finishGuide("stop")
  lostOwners.setLen(0)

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

proc doctor(): int =
  let v = getVersion()
  echo "Inkpane ", AppVersion, "   SDL ", v div 1_000_000, ".", v div 1_000 mod 1000, ".", v mod 1000
  echo "PNG support: ", pngAvailable()
  echo "wl-copy: ", findExe("wl-copy").len > 0, "   wl-paste: ", findExe("wl-paste").len > 0
  let config = loadSettings()
  setFontLookup(proc (): string = config.findFont())
  echo "Text and font: ", textAvailable()
  try:
    echo "Shortcut portal: ", globalShortcutsAvailable()
    echo "Screenshot portal: ", screenshotAvailable()
  except DBusError:
    echo "Session bus unavailable"
  discard setHintWithPriority(HINT_VIDEO_DRIVER, "wayland", HINT_OVERRIDE)
  if not init(INIT_VIDEO):
    echo "Wayland unavailable: ", getError()
    return 1
  defer: sdl3.quit()
  let display = getGlobalProperties().getPointerProperty(PROP_GLOBAL_VIDEO_WAYLAND_WL_DISPLAY_POINTER, nil)
  let supported = display != nil and initLayerShell(display)
  echo "Wayland layer-shell: ", supported
  for monitor in monitors():
    echo monitor.name, " ", monitor.bounds.w, "x", monitor.bounds.h, " scale ", monitor.scale
  if not supported: return 1

proc usage() =
  echo """Usage: inkpane [--toggle | --on | --off | --tour | --quit | --doctor]

Starts Inkpane in the background (tray icon). With an instance already running,
the options control it; plain `inkpane` then toggles drawing.

  --toggle   start or stop drawing
  --on       start drawing
  --off      stop drawing and clear
  --tour     learn the keys: a short guided tour on the whiteboard
  --doctor   report desktop and optional feature availability
  --quit     quit the running instance"""

proc run(): int =
  var command = CmdNone
  for kind, key, value in getopt():
    if kind in {cmdLongOption, cmdShortOption}:
      case key
      of "doctor": return doctor()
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
  subscribe("org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
    "/org/freedesktop/DBus", "", onOwnerChanged)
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
    elif pendingCommands.len == 0 and pendingCalls.len == 0:
      dbus.wait()
    while pollEvent(event):
      app.handleEvent(event)
    app.collectCommands()
    app.updateLasers()
    if app.clickUntil != 0 and getTicks() >= app.clickUntil:
      app.clickUntil = 0
      app.clickOn = nil
      app.markAllDirty()
    if app.modeUntil != 0 and getTicks() >= app.modeUntil:
      app.modeUntil = 0
      app.markAllDirty()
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
      else:
        if overlay.refreshSize():
          app.thaw()
          app.updateToolbar(overlay)
          if app.passthrough: app.setPassthrough(true)
        if overlay.dirty: app.redraw(overlay)
  0

when isMainModule and not declared(inkpaneUnitTest):
  quit(run())
