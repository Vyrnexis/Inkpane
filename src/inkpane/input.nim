# Included by inkpane.nim to keep application state private.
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
  result = TourView(passthrough: app.passthrough, color: app.settings.palette.find(app.color),
    undos: app.undos, screenshots: app.screenshots)
  for overlay in app.overlays:
    for i in 0 ..< overlay.scene.items.len - ord(overlay.scene.drawing):
      let item = overlay.scene.items[i].addr
      inc result.counts[item.kind]
      inc result.items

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
  if event.repeat and event.key notin [SDLK_MINUS, SDLK_EQUALS, SDLK_PLUS, SDLK_Z, SDLK_Y]: return
  if app.movingToolbar != nil: return
  if app.drawingOn == nil and not app.selecting:
    case event.key
    of SDLK_F2: app.freeze()
    of SDLK_F3:
      if app.overlays.len > 0 and app.overlays[0].frozen == nil: app.freeze()
      if app.overlays.len > 0 and app.overlays[0].frozen != nil:
        app.magnify = not app.magnify
    of SDLK_F4: app.hidden = not app.hidden
    of SDLK_HOME:
      app.toolbarPlace = FPoint()
      saveToolbarPlace(app.toolbarPlace)
    of SDLK_F5:
      app.settings = loadSettings()
      app.tool = app.settings.tool
      app.color = app.settings.palette[app.settings.color]
      app.width = app.settings.width
      app.fill = app.settings.fill
      app.hideToolbar = not app.settings.toolbar
      for overlay in app.overlays:
        overlay.toolbar = Toolbar()
        app.updateToolbar(overlay)
      notify("Settings reloaded. Font changes take effect after restart.")
    else: discard
    if event.key in [SDLK_F2, SDLK_F3, SDLK_F4, SDLK_F5, SDLK_HOME]:
      app.markAllDirty()
      return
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
      if key.boundKey(app.settings.shortcuts).keyFor(event):
        app.tool = key.tool
        app.spotlight = false
        app.startSelecting(false)
        return
  case event.key
  of SDLK_ESCAPE:
    if app.drawingOn != nil:   # drop the shape being dragged, keep drawing
      if app.drawingOn.scene.moving:
        app.drawingOn.scene.cancelMove()
      elif app.dragTool == Eraser:
        app.drawingOn.scene.endErase()
      elif app.dragTool == Laser:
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
    elif app.overlays.len > 0 and app.overlays[0].frozen != nil:
      app.thaw()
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
    if app.drawingOn != nil: return
    let active = app.activeOverlay(target)
    if (event.`mod` and KMOD_ALT) != 0:
      if event.key == SDLK_DELETE and active != nil and active.pointerInside:
        active.scene.removeAt(active.scene.hitTest(active.pointer))
        active.dirty = true
      return
    if ctrl and shift and event.key == SDLK_DELETE:
      for overlay in app.overlays:
        overlay.scene.beginErase()
        for i in countdown(overlay.scene.items.high, 0):
          if overlay.scene.items[i].aiGroup > 0: overlay.scene.removeAt(i)
        overlay.scene.endErase()
        overlay.dirty = true
      return
    if not ctrl:   # Ctrl+C is copy by habit, never a clear
      for overlay in app.overlays:
        if shift and overlay != active: continue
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
      app.thaw()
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
  app.thaw()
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
  of EVENT_PEN_AXIS:
    if event.paxis.axis == PEN_AXIS_PRESSURE: app.penPressure = event.paxis.value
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
    if overlay != nil and app.drawingOn == nil and app.movingToolbar == nil and app.selectOn == nil and int(button) in [BUTTON_LEFT, BUTTON_RIGHT]:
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
      if app.hidden:
        app.hidden = false
        app.markAllDirty()
      if app.settings.clicks:
        app.clickUntil = getTicks() + 300
        app.clickOn = overlay
        app.clickAt = point
      app.penDrag = event.button.which == PEN_MOUSEID
      if int(button) == BUTTON_LEFT and ((getModState() and KMOD_ALT) != 0 or
          (event.button.clicks == 2 and app.tool == Text)):
        let index = overlay.scene.hitTest(point)
        if (getModState() and KMOD_ALT) != 0:
          if index >= 0:
            overlay.scene.beginMove(index, point)
            app.dragButton = button
            app.drawingOn = overlay
          return
        if index >= 0 and overlay.scene.items[index].kind == Text:
          overlay.scene.editText(index)
          discard startTextInput(overlay.window)
          app.typingOn = overlay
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
        overlay.scene.beginErase()
        discard overlay.scene.eraseAt(point)
        app.erasedTo = point
      elif app.dragTool == Laser:
        overlay.laserTrail.add(LaserPoint(point: point, at: getTicks(), start: true))
      else:
        overlay.scene.begin(app.tool, point, app.color, app.width, app.fill, app.settings.highlighterOpacity, app.pressure)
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
      if app.drawingOn.scene.moving:
        app.drawingOn.scene.moveItem(FPoint(x: event.button.x, y: event.button.y))
        app.drawingOn.scene.finishMove()
      elif app.dragTool == Eraser:
        app.drawingOn.scene.endErase()
      elif app.dragTool == Laser:
        let point = FPoint(x: event.button.x, y: event.button.y)
        if app.drawingOn.laserTrail.len > 0:
          let last = app.drawingOn.laserTrail[^1].point
          if length(point.x - last.x, point.y - last.y) >= 0.5'f32:
            app.drawingOn.laserTrail.add(LaserPoint(point: point, at: getTicks(), start: false))
      else:
        let mods = getModState()
        app.drawingOn.scene.finish(FPoint(x: event.button.x, y: event.button.y),
          (mods and KMOD_SHIFT) != 0, (mods and KMOD_CTRL) != 0, app.pressure)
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
