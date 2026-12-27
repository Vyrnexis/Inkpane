# Included by inkpane.nim to keep application state private.
proc verifyDisplays(app: App) =
  if not app.drawing: return
  let displays = monitors()
  if displays.len == app.overlays.len:
    for i, display in displays:
      if display.displayId != app.overlays[i].displayId:
        raise newException(ActionError, "Display order changed. Reopen Inkpane.")
    return
  raise newException(ActionError, "Missing overlay. Reopen Inkpane.")

proc openForAi(app: var App) =
  ## The AI draws without taking the mouse and keyboard: a closed overlay opens in
  ## click-through. One the user is drawing on stays as it is.
  app.verifyDisplays()
  if app.hidden: raise newException(ActionError, "Marks are hidden. Press F4 to show them.")
  if app.drawing:
    return
  app.showOverlays()
  if not app.drawing:
    raise newException(ActionError, "Could not open the overlay.")
  app.setPassthrough(true)
  app.verifyDisplays()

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

proc aiDraw(app: var App, shapes: seq[AiShape], owner: string) =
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
        s.number, owner = owner)
    of Text:
      let fontSize = if s.size > 0: s.size else: 24
      var at = s.path[0]
      if s.path.len == 2:   # centred in the box of the two points
        let extent = measureText(s.text, fontSize)
        at = FPoint(x: (s.path[0].x + s.path[1].x - extent.x) / 2,
          y: (s.path[0].y + s.path[1].y - extent.y) / 2)
      overlay.scene.addItem(aiItem(Text, @[at], s.ink, fontSize, group, text = s.text, owner = owner))
    else:
      overlay.scene.addItem(aiItem(s.tool, s.path, s.ink, (if s.size > 0: s.size else: 4),
        group, s.filled, owner = owner, opacity = app.settings.highlighterOpacity))
    overlay.dirty = true

proc aiUndo(app: var App, owner: string): bool =
  ## Removes what is left of the AI's newest call (one Draw or DrawMany) on every monitor;
  ## items the user already erased or undid by hand don't make it reach further back.
  var group = 0
  for overlay in app.overlays:
    group = max(group, overlay.scene.newestAiGroup(owner))
  for overlay in app.overlays:
    if group > 0 and overlay.scene.clearAi(group, owner):
      overlay.dirty = true
      result = true

proc startGuideStep(app: var App, parameters: GVariant, invocation: pointer, targeted: bool) =
  ## Shows the interactive walkthrough card and defers the D-Bus reply until a button is
  ## clicked, the overlay closes, a newer GuideStep replaces it, or the timeout expires.
  var monitor, step, total: int32
  var rawText: cstring
  var x, y, w, h: int32
  if targeted:
    g_variant_get(parameters, "(i&siiiiii)", addr monitor, addr rawText, addr step, addr total,
      addr x, addr y, addr w, addr h)
  else:
    g_variant_get(parameters, "(i&sii)", addr monitor, addr rawText, addr step, addr total)
  let owner = $g_dbus_method_invocation_get_sender(invocation)
  if app.guide.active and app.guide.owner != owner:
    raise newException(ActionError, "Another walkthrough is active.")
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
    owner: owner, target: FRect(x: float32(x), y: float32(y), w: float32(w), h: float32(h)),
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

proc clearDrawing(app: var App, aiOnly: bool, owner: string) =
  if not aiOnly:
    app.stopTyping(keep = false)
    app.drawingOn = nil
  for overlay in app.overlays:
    if aiOnly: discard overlay.scene.clearAi(owner = owner)
    else:
      overlay.scene.clear()
      overlay.laserTrail.setLen(0)
    overlay.dirty = true

proc parseBoard(name: string): Board =
  result = case name
    of "none": Transparent
    of "whiteboard": Whiteboard
    of "blackboard": Blackboard
    else: raise newException(ValueError, "Board must be none, whiteboard or blackboard.")

proc setBoard(app: var App, board: Board) =
  app.openForAi()
  app.thaw()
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

proc answer(app: var App, command: Command, parameters: GVariant, owner: string): GVariant =
  ## Runs a call to our D-Bus service; the result is its reply.
  if command in {CmdDraw, CmdDrawMany, CmdApplyBatch, CmdClear, CmdUndoAi}:
    for overlay in app.overlays:
      if overlay.scene.moving or overlay.scene.revising or overlay.scene.erasing:
        raise newException(ActionError, "Finish editing the annotation first.")
  case command
  of CmdNone, CmdToggle .. CmdTour:
    app.runCommand(command)
  of CmdStatus, CmdStatus2:
    # For inkpane-mcp before it clicks for the AI: a click must reach the app below,
    # not draw (drawing mode) or press Inkpane's toolbar (x, y, w, h per monitor).
    app.verifyDisplays()
    let bars = newBuilder("a(iiii)")
    for overlay in app.overlays:
      let b = if app.hideToolbar: FRect() else: overlay.toolbar.bounds
      g_variant_builder_add(bars, "(iiii)", cint(b.x), cint(b.y), cint(ceil(b.w)), cint(ceil(b.h)))
    if command == CmdStatus2:
      let guides = newBuilder("a(iiii)")
      for overlay in app.overlays:
        let b = if app.guide.overlay == overlay: app.guide.bounds else: FRect()
        g_variant_builder_add(guides, "(iiii)", cint(b.x), cint(b.y), cint(ceil(b.w)), cint(ceil(b.h)))
      result = g_variant_new("(bb@a(iiii)@a(iiii))", cint(app.drawing), cint(app.passthrough),
        bars.finish(), guides.finish())
    else:
      result = g_variant_new("(bb@a(iiii))", cint(app.drawing), cint(app.passthrough), bars.finish())
  of CmdMonitors:
    let list = newBuilder("a(siiii)")
    for m in monitors():
      g_variant_builder_add(list, "(siiii)", m.name.cstring, m.bounds.x, m.bounds.y,
        m.bounds.w, m.bounds.h)
    result = g_variant_new("(@a(siiii))", list.finish())
  of CmdDraw:
    app.aiDraw(@[app.aiShape(parameters, monitors().len)], owner)
  of CmdDrawMany, CmdApplyBatch:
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
    if command == CmdApplyBatch:
      let clearValue = g_variant_get_child_value(parameters, 1)
      let boardValue = g_variant_get_child_value(parameters, 2)
      let scope = $g_variant_get_string(clearValue, nil)
      let name = $g_variant_get_string(boardValue, nil)
      g_variant_unref(clearValue)
      g_variant_unref(boardValue)
      let board = if name.len > 0: parseBoard(name) else: Transparent
      if scope notin ["", "ai", "all"] or shapes.len == 0:
        raise newException(ValueError, "Invalid batch scope or empty list.")
      # All fallible validation precedes changes to the user's scene.
      app.openForAi()
      for shape in shapes:
        if shape.monitor >= app.overlays.len: raise newException(ActionError, "Monitor unavailable.")
      if scope.len > 0: app.clearDrawing(scope == "ai", owner)
      if name.len > 0: app.setBoard(board)
    app.aiDraw(shapes, owner)
  of CmdClear:
    var aiOnly: cint
    g_variant_get(parameters, "(b)", addr aiOnly)
    app.clearDrawing(aiOnly != 0, owner)
  of CmdUndoAi:
    result = g_variant_new("(b)", cint(app.aiUndo(owner)))
  of CmdSetBoard:
    var name: cstring
    g_variant_get(parameters, "(&s)", addr name)
    app.setBoard(parseBoard($name))
  of CmdCancelGuide:
    if app.guide.owner == owner: app.finishGuide("stop")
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
    let (file, path) = createTempFile("capture-", ".png", runtimeDir())
    file.close()
    try:
      app.saveCapture(monitor, Rect(x: x, y: y, w: w, h: h), width, height, path)
    except CatchableError:
      discard tryRemoveFile(path)
      raise
    if app.drawing and textAvailable():
      app.aiShotNoticeUntil = getTicks() + AiShotNoticeMs
      app.markAllDirty()
    else: notify(AiShotNotice)
    result = g_variant_new("(s)", path.cstring)
  of CmdGuideStep, CmdGuideAt:
    discard   # deferred reply: handled by startGuideStep() in collectCommands()

proc serviceMethod(methodName: string, parameters: GVariant, invocation: pointer) =
  # Queued and answered from the main loop (collectCommands), which for Capture can take
  # a while.
  for command in CmdToggle .. CmdGuideStep:
    if methodName == $command:
      pendingCalls.add(Call(command: command, parameters: g_variant_ref(parameters),
        invocation: invocation))
      return
  reply(invocation)
