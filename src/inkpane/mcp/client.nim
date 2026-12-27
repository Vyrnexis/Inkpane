## D-Bus client and common tool argument parsing.
import std/[base64, json, math, os, sequtils, strutils]
import ../desktop/[dbus, glib]
import ../spawn

const
  Service* = "org.vyrnexis.Inkpane"
  ObjectPath* = "/org/vyrnexis/Inkpane"
  MaxSide = 1568.0          # images beyond these limits get resized by the API, which
  MaxPixels = 1_150_000.0   # would break the coordinates we hand to the model
  CaptureTimeoutMs = 130_000   # Inkpane waits up to 120 s for the permission dialog

type
  ToolError* = object of CatchableError

  Monitor* = object
    name*: string
    x*, y*, w*, h*: int   # logical px, in desktop coordinates
    scale*: float   # model px per logical px

############################
# Inkpane Connection
############################

proc call*(methodName: string, parameters: GVariant = nil, timeoutMs = 30_000): GVariant =
  ## Call the application service. The caller owns the returned variant.
  dbus.call(Service, ObjectPath, Service, methodName, parameters, timeoutMs)

proc running(): bool =
  try:
    let reply = dbus.call("org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "NameHasOwner", g_variant_new("(s)", Service.cstring))
    var owned: cint
    g_variant_get(reply, "(b)", addr owned)
    g_variant_unref(reply)
    owned != 0
  except CatchableError:
    false

proc ensureRunning*() =
  ## Start `inkpane` (next to us first, then on PATH) when it is not on the bus yet.
  if running():
    return
  var exe = getAppDir() / "inkpane"
  if not fileExists(exe):
    exe = findExe("inkpane")
  if exe.len > 0:
    if not detach([exe]):
      stderr.writeLine("inkpane-mcp: could not start " & exe)
    for _ in 1 .. 50:
      sleep(100)
      if running():
        return
  raise newException(ToolError,
    "Inkpane is not running and could not be started; install it and run `inkpane &`")

############################
# Monitors and Model Space
############################

var monitorCache*: seq[Monitor]   # for the tool call being run; emptied after it

proc monitors*(): seq[Monitor] =
  ## Queried once per tool call that needs it (monitors come and go), not once per mark.
  if monitorCache.len > 0:
    return monitorCache
  let reply = call("Monitors")
  let list = g_variant_get_child_value(reply, 0)   # reply is (a(siiii))
  for i in 0 ..< int(g_variant_n_children(list)):
    let item = g_variant_get_child_value(list, csize_t(i))
    var name: cstring
    var x, y, w, h: int32
    g_variant_get(item, "(&siiii)", addr name, addr x, addr y, addr w, addr h)
    var m = Monitor(name: $name, x: int(x), y: int(y), w: int(w), h: int(h))
    g_variant_unref(item)
    m.scale = min(1.0, min(MaxSide / float(max(m.w, m.h)),
      sqrt(MaxPixels / float(m.w * m.h))))
    result.add m
  g_variant_unref(list)
  g_variant_unref(reply)
  monitorCache = result

proc modelSize*(m: Monitor): (int, int) =
  ## Dimensions returned to the model after downscaling.
  (int(round(float(m.w) * m.scale)), int(round(float(m.h) * m.scale)))

proc pick*(args: JsonNode): (int, Monitor) =
  ## Resolve the requested monitor, defaulting to the first.
  let all = monitors()
  if all.len == 0:
    raise newException(ToolError, "Inkpane reports no monitors")
  let index = if args.hasKey("monitor"): args["monitor"] else: %0
  if index.kind != JInt or index.getInt notin 0 ..< all.len:
    raise newException(ToolError, "monitor must be an integer from 0 to " & $(all.len - 1))
  (index.getInt, all[index.getInt])

############################
# Argument Parsing
############################

proc number*(args: JsonNode, key: string, default: float): float =
  ## Read a numeric argument or its default.
  if not args.hasKey(key) or args[key].kind == JNull:
    return default
  if args[key].kind notin {JInt, JFloat}:
    raise newException(ToolError, key & " must be a number")
  result = args[key].getFloat
  if classify(result) in {fcNan, fcInf, fcNegInf}:
    raise newException(ToolError, key & " must be finite")

proc text*(args: JsonNode, key: string, default = ""): string =
  ## Read a string argument or its default.
  if not args.hasKey(key) or args[key].kind == JNull:
    return default
  if args[key].kind != JString:
    raise newException(ToolError, key & " must be a string")
  args[key].getStr

proc flag*(args: JsonNode, key: string): bool =
  ## Read an optional boolean, defaulting to false.
  if not args.hasKey(key) or args[key].kind == JNull:
    return false
  if args[key].kind != JBool:
    raise newException(ToolError, key & " must be true or false")
  args[key].getBool

proc box*(args: JsonNode, key: string): (float, float, float, float) =
  ## [left, top, right, bottom], in either order.
  let b = if args.hasKey(key): args[key] else: newJNull()
  if b.kind != JArray or b.len != 4 or b.anyIt(it.kind notin {JInt, JFloat}):
    raise newException(ToolError, key & " must be [left, top, right, bottom]")
  (min(b[0].getFloat, b[2].getFloat), min(b[1].getFloat, b[3].getFloat),
   max(b[0].getFloat, b[2].getFloat), max(b[1].getFloat, b[3].getFloat))

proc plain*(s: string): string =
  ## Inkpane draws text in one font, and common ones (Noto Sans) have no arrows or ticks.
  ## Markdown emphasis means nothing on screen either.
  s.multiReplace(("→", "->"), ("⇒", "=>"), ("←", "<-"), ("⇐", "<="), ("↔", "<->"),
    ("✓", "OK"), ("✔", "OK"), ("✗", "X"), ("✘", "X"), ("**", ""), ("`", ""))

proc discardCapture(path: string) =
  # Only consume files from the temporary capture namespace, never a saved image.
  let dir = getEnv("XDG_RUNTIME_DIR", getTempDir()) / "inkpane"
  if path.parentDir == dir and path.extractFilename.startsWith("capture-") and path.endsWith(".png"):
    try: removeFile(path)
    except OSError: stderr.writeLine("inkpane-mcp: failed to remove capture ", path)

proc capture(monitor: int, area: (int, int, int, int), width, height: int): string =
  ## Inkpane's Capture: the PNG it wrote. area in logical px (zero size: the whole monitor),
  ## width × height the image size (zero: real pixels).
  let captured = call("Capture", g_variant_new("(iiiiiii)", cint(monitor), cint(area[0]),
    cint(area[1]), cint(area[2]), cint(area[3]), cint(width), cint(height)), CaptureTimeoutMs)
  var path: cstring
  g_variant_get(captured, "(&s)", addr path)
  result = $path
  g_variant_unref(captured)

############################
# Tools
############################

proc reply*(text: string): JsonNode =
  ## Wrap a text result for the MCP client.
  %*{"content": [{"type": "text", "text": text}]}

proc screenInfo*(args: JsonNode): JsonNode =
  ## Report the screenshot coordinate system of every monitor.
  var lines: seq[string]
  for i, m in monitors():
    let (w, h) = m.modelSize
    lines.add "Monitor " & $i & " (" & m.name & "): " & $w & "x" & $h & " px"
  if lines.len == 0:
    raise newException(ToolError, "Inkpane reports no monitors")
  lines.add "Coordinates are pixels of that monitor's screenshot, origin at the top-left, x to the right, y down."
  reply(lines.join("\n"))

proc screenshot*(args: JsonNode): JsonNode =
  ## Return the monitor image in model coordinates.
  let (index, m) = pick(args)
  let (w, h) = m.modelSize
  let file = capture(index, (0, 0, 0, 0), w, h)
  defer: discardCapture(file)
  var png: string
  try:
    png = readFile(file)
  except IOError:
    raise newException(ToolError, "could not read the screenshot " & file)
  %*{"content": [
    {"type": "image", "data": encode(png), "mimeType": "image/png"},
    {"type": "text", "text": "Monitor " & $index & " (" & m.name & "), " & $w & "x" & $h &
      " px. Draw with these coordinates. Your own marks are visible in it; Inkpane's toolbar is hidden."}]}

proc saveScreenshot*(args: JsonNode): JsonNode =
  ## A tutorial image: the area at the screen's real resolution, with the marks on it.
  let file = text(args, "file")
  if file.len == 0 or not file.toLowerAscii.endsWith(".png"):
    raise newException(ToolError, "file must be a path ending in .png")
  let (index, m) = pick(args)
  var area = (0, 0, 0, 0)
  if args.hasKey("region"):
    let (l, t, r, b) = box(args, "region")
    let x = clamp(l / m.scale, 0.0, float(m.w))
    let y = clamp(t / m.scale, 0.0, float(m.h))
    let right = clamp(r / m.scale, 0.0, float(m.w))
    let bottom = clamp(b / m.scale, 0.0, float(m.h))
    area = (int(x), int(y), int(right - x), int(bottom - y))
    if area[2] < 8 or area[3] < 8:
      raise newException(ToolError, "region is too small")
  let source = capture(index, area, 0, 0)
  defer: discardCapture(source)
  let target = absolutePath(file.expandTilde)
  try:
    createDir(target.parentDir)
    copyFile(source, target)
  except OSError, IOError:
    raise newException(ToolError, "could not save " & target & ": " & getCurrentExceptionMsg())
  reply("Saved " & target & ".")
