# Included by inkpane.nim to keep application state private.
proc runtimeDir(): string =
  result = getEnv("XDG_RUNTIME_DIR", getTempDir()) / "inkpane"
  createDir(result)

proc waitingForCapture(): bool =
  # Keep SDL draining Wayland during a portal dialog. Commands that change the
  # overlay cancel the capture first, so no nested call can destroy its renderer.
  pumpEvents()
  for action in takeTrayActions():
    case action
    of TrayStopInput: emitSignal(ServicePath, ServiceInterface, "InputStopped")
    of TrayQuit: pendingCommands.add(CmdQuit)
    of TrayTour: pendingCommands.add(CmdTour)
    else: pendingCommands.add(CmdToggle)
  pendingCommands.len == 0 and pendingCalls.len == 0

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
    let fake = when defined(inkpaneTest): getEnv("INKPANE_TEST_SCREENSHOT") else: ""   # tests: this PNG instead of the portal,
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
      result = takeScreenshot(waitingForCapture)
  finally:
    app.capturing = false
    app.setPassthrough(app.passthrough)   # input back, and the UI redrawn

proc freeze(app: var App) =
  if app.overlays.len == 0: return
  if app.overlays[0].frozen != nil:
    app.thaw()
    return
  if app.board != Transparent:
    notifyError("Return to the desktop before freezing.")
    return
  app.freezing = true
  let before = monitors()
  try:
    let shot = app.grabDesktop()
    defer: discard tryRemoveFile(shot)
    let displays = monitors()
    if before != displays: raise newException(ActionError, "Display layout changed.")
    for i, overlay in app.overlays:
      if i >= displays.len or displays[i].displayId != overlay.displayId:
        raise newException(ActionError, "Display layout changed.")
      let image = crop(shot, displays, i, Rect())
      if image == nil: raise newException(ActionError, "Cannot read frozen desktop.")
      overlay.frozen = overlay.renderer.createTextureFromSurface(image)
      destroySurface(image)
      if overlay.frozen == nil: raise newException(ActionError, $getError())
  except CatchableError:
    app.thaw()
    notifyError(getCurrentExceptionMsg())
  finally:
    app.freezing = false
    app.markAllDirty()

proc saveCapture(app: var App, monitor: int, area: Rect, width, height: int, path: string) =
  ## Saves `area` of `monitor` (zero size: all of it) to `path`, scaled to width × height.
  let before = monitors()
  let shot = app.grabDesktop()
  defer: discard tryRemoveFile(shot)
  if before != monitors(): raise newException(ActionError, "Display layout changed during capture.")
  let image = crop(shot, before, monitor, area, width, height)
  if image.isNil:
    raise newException(ActionError, "Could not read the screenshot: " & $getError())
  defer: destroySurface(image)
  if path.len == 0:
    if not copyToClipboard(image): raise newException(ActionError, "Clipboard unavailable.")
  elif not save(image, path):
    raise newException(ActionError, "Could not save " & path & ": " & $getError())

proc screenshot(app: var App, overlay: Overlay, area: Rect) =
  ## Ctrl+S: saves into the screenshot folder and puts it on the clipboard.
  let path = if app.settings.destination == "clipboard": "" else: newScreenshotPath(screenshotFolder(app.settings.screenshotFolder))
  try:
    var index = -1
    for i, monitor in monitors():
      if monitor.displayId == overlay.displayId: index = i
    if index < 0: raise newException(ActionError, "Monitor disconnected.")
    app.saveCapture(index, area, 0, 0, path)
  except CatchableError:
    notifyError("Screenshot failed: " & getCurrentExceptionMsg())
    return
  inc app.screenshots
  if path.len == 0:
    notify("Screenshot copied to the clipboard.")
    return
  let shown = if path.startsWith(getHomeDir()): "~/" & path.relativePath(getHomeDir()) else: path
  notify("Screenshot saved to " & shown &
    (if app.settings.destination == "both" and copyToClipboard(path): " and copied to the clipboard." else: "."))

proc startSelecting(app: var App, on: bool) =
  if on and not pngAvailable():
    notifyError("Screenshots need SDL 3.4 (or SDL3_image): update SDL3 and restart Inkpane.")
    return
  if on:
    app.spotlight = false
  if on: app.modeUntil = getTicks() + 900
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
