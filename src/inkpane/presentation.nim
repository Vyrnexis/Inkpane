# Included by inkpane.nim to keep application state private.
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
    overlay.mesh.pixelSize, app.toolbarState(overlay), app.settings.palette, app.settings.presets, app.settings.toolbarLayout, app.settings.shortcuts)

proc toolbarInTheWay(app: App, overlay: Overlay): bool =
  ## While dragging under or near the toolbar it steps aside, so it never covers a stroke.
  let b = overlay.toolbar.bounds
  let around = FRect(x: b.x - ToolbarClearance, y: b.y - ToolbarClearance,
    w: b.w + 2 * ToolbarClearance, h: b.h + 2 * ToolbarClearance)
  app.drawingOn == overlay and overlay.pointer in around

proc drawTexts(overlay: Overlay, background: FColor) =
  ## Text items and marker numbers: textures on top of the mesh.
  let renderer = overlay.renderer
  renderer.drawScene(overlay.mesh, overlay.scene, proc(index: int) =
    template item: untyped = overlay.scene.items[index]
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
  )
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

proc drawHelp(overlay: Overlay, shortcuts: array[Tool, char]) =
  var keys, actions: seq[string]
  for (key, action) in HelpKeys:
    case key
    of "Tools":
      var labels = "2–0 or"
      for binding in ToolOrder:
        if binding.digit >= 0: labels.add(" " & $binding.boundKey(shortcuts).letter)
      keys.add(labels)
    of "Marker", "Laser":
      for binding in ToolOrder:
        if $binding.tool == key: keys.add($binding.boundKey(shortcuts).letter)
    else: keys.add(key)
    actions.add(action)
  let keyText = keys.join("\n")
  let actionText = actions.join("\n")
  let size = min(HelpSize, min(overlay.width / 55, overlay.height / 32))
  let keySize = measureText(keyText, size)
  let actionSize = measureText(actionText, size)
  let gap = 28'f32
  let w = keySize.x + gap + actionSize.x + 56
  let h = max(keySize.y, actionSize.y) + 48
  let left = round((overlay.width - w) / 2)
  let top = round((overlay.height - h) / 2)
  overlay.renderer.drawBackdrop(FRect(x: left, y: top, w: w, h: h), overlay.mesh.pixelSize)
  discard overlay.renderer.drawText(overlay.texts, keyText, FPoint(x: left + 28, y: top + 24),
    size, FColor(r: 0.72, g: 0.75, b: 1, a: 1), false, overlay.scale)
  discard overlay.renderer.drawText(overlay.texts, actionText,
    FPoint(x: left + 28 + keySize.x + gap, y: top + 24), size, TextColor, false, overlay.scale)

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
  ## Ephemeral glowing trail that tapers and fades over app.settings.laserFadeMs.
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
      let life = clamp(1'f32 - age / float32(app.settings.laserFadeMs), 0'f32, 1'f32)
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
  var cardY = clamp(round(rawY), 12'f32, max(overlay.height - cardH - 12'f32, 12'f32))
  let target = app.guide.target
  if target.w > 0 and target.h > 0 and cardY < target.y + target.h and cardY + cardH > target.y:
    if target.y + target.h + cardH + 24 <= overlay.height:
      cardY = target.y + target.h + 12
    elif target.y >= cardH + 24:
      cardY = target.y - cardH - 12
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
  if app.freezing: return
  if overlay.frozen != nil:
    discard renderer.renderTexture(overlay.frozen, nil, nil)
    if app.magnify and overlay.pointerInside:
      var w, h: cfloat
      if overlay.frozen.getTextureSize(w, h):
        let size = min(240'f32, min(overlay.width, overlay.height))
        let x = clamp(overlay.pointer.x - size/2, 0, overlay.width - size)
        let y = clamp(overlay.pointer.y - size/2, 0, overlay.height - size)
        var dst = FRect(x: x, y: y, w: size, h: size)
        let sx = w / overlay.width
        let sy = h / overlay.height
        var src = FRect(x: clamp(overlay.pointer.x - size/4, 0, overlay.width - size/2)*sx,
          y: clamp(overlay.pointer.y - size/4, 0, overlay.height - size/2)*sy,
          w: size/2*sx, h: size/2*sy)
        discard renderer.renderTexture(overlay.frozen, addr src, addr dst)
  if not app.hidden:
    overlay.mesh.setBackground(background)
    overlay.mesh.update(overlay.scene)
    overlay.drawTexts(background)
    if not app.capturing and overlay.laserTrail.len > 0:
      app.drawLaser(overlay, background)
  if not app.capturing and app.clickOn == overlay and getTicks() < app.clickUntil:
    renderer.drawRing(app.clickAt, 22, 3, FColor(r: 1, g: 0.7, b: 0.1, a: 1))
  if not app.capturing and not app.tour.active and not app.boardHint and textAvailable():
    if overlay.frozen != nil:
      overlay.drawBottomChip("Frozen    F2  live desktop    F3  magnifier", 28)
    elif app.hidden:
      overlay.drawBottomChip("Marks hidden    F4  restore", 28)
    elif getTicks() < app.modeUntil:
      overlay.drawBottomChip((if app.passthrough: "Click-through" elif app.selecting: "Screenshot selection" else: "Drawing"), 28)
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
                else: toolColor(app.tool, app.color, app.settings.highlighterOpacity).onBackground(background)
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
    overlay.drawHelp(app.settings.shortcuts)
  overlay.texts.endFrame()

proc redraw(app: var App, overlay: Overlay) =
  app.render(overlay)
  discard overlay.renderer.renderPresent()
  overlay.dirty = false
