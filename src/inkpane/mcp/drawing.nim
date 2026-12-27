## Translate a tool call into a single drawing operation.
import std/[json, math, sequtils, strutils, unicode]
import ../desktop/glib
import client

const
  # Defaults in screenshot pixels, so marks keep the proportions the model sees whatever
  # the monitor's size: 16 px text is 24 px on screen at 1080p, 35 px on a 3440 px screen.
  DefaultFont = 16.0
  DefaultRadius = 11.0   # step markers
  DefaultWidth = 3.0
  CharWidth = 0.52      # average character width in em, to estimate how wide text is
  LineSpacing = 1.4     # line height in em
  Accent = "#2563eb"    # callouts
  Colors = {
    "red": "#ed3333", "orange": "#fa8c21", "yellow": "#fad926", "green": "#33c759",
    "blue": "#3385fa", "purple": "#9e59e6", "white": "#ffffff", "black": "#0d0d0d",
  }

proc color(args: JsonNode, key = "color"): string =
  ## "" lets Inkpane pick its default (red).
  let value = text(args, key).toLowerAscii
  if value.len == 0:
    return ""
  for (name, hex) in Colors:
    if value == name:
      return hex
  if value.len == 7 and value[0] == '#' and value[1 .. ^1].allCharsInSet(HexDigits):
    return value
  raise newException(ToolError, "unknown color '" & value &
    "'; use red, orange, yellow, green, blue, purple, white, black or #rrggbb")

type Point = (float, float)   # screenshot px

proc points(args: JsonNode, minCount, maxCount: int): seq[Point] =
  ## The `points` argument, checked: [[x, y], ...].
  let list = if args.hasKey("points"): args["points"] else: newJNull()
  if list.kind != JArray or list.len < minCount or list.len > maxCount:
    raise newException(ToolError, "points must be an array of " &
      (if minCount == maxCount: $minCount else: "at least " & $minCount) & " [x, y] pairs")
  for p in list:
    if p.kind != JArray or p.len != 2 or p[0].kind notin {JInt, JFloat} or
        p[1].kind notin {JInt, JFloat}:
      raise newException(ToolError, "each point must be [x, y] with numbers")
    result.add((p[0].getFloat, p[1].getFloat))

proc wrapText(s: string, size, maxWidth: float): seq[string] =
  ## Lines no wider than maxWidth, by the estimated character width.
  let columns = max(int(maxWidth / (size * CharWidth)), 8)
  for paragraph in s.split('\n'):
    var line = ""
    for word in strutils.splitWhitespace(paragraph):
      if line.len > 0 and line.runeLen + 1 + word.runeLen > columns:
        result.add(line)
        line = word
      else:
        line = if line.len == 0: word else: line & " " & word
    result.add(line)

type Shape = object   # one item for Inkpane's Draw, in the monitor's logical px
  monitor: int
  kind, color, text: string
  points: seq[Point]
  width: float
  filled: bool

var pending: seq[Shape]   # what the tool call being run has drawn, sent by flush

proc dropPending*() =
  ## Forget all unsent marks when validation fails.
  pending.setLen(0)

proc draw(monitor: int, m: Monitor, kind: string, pts: openArray[Point], color: string,
    size: float, filled = false, label = "") =
  ## Queues a shape for Inkpane's Draw; `size` (line width, font size or marker radius) in
  ## screenshot px. A tool call's shapes go in one DrawMany at its end (flush): one D-Bus
  ## round trip, and one undo_last step.
  pending.add Shape(monitor: monitor, kind: kind, color: color, text: plain(label),
    points: pts.mapIt((it[0] / m.scale, it[1] / m.scale)), width: size / m.scale,
    filled: filled)

proc encode(s: Shape): GVariant =
  ## Draw's arguments, (isa(dd)sdbs).
  let pts = newBuilder("a(dd)")
  for (x, y) in s.points:
    g_variant_builder_add(pts, "(dd)", cdouble(x), cdouble(y))
  g_variant_new("(is@a(dd)sdbs)", cint(s.monitor), s.kind.cstring, pts.finish,
    s.color.cstring, cdouble(s.width), cint(s.filled), s.text.cstring)

proc flush*(scope = "", board = "") =
  ## Sends the queued shapes. Inkpane checks them all before drawing any, so a refused
  ## list leaves nothing half drawn.
  if pending.len == 0:
    return
  let shapes = move(pending)
  pending = @[]
  let list = newBuilder("a(isa(dd)sdbs)")
  for s in shapes:
    g_variant_builder_add(list, "@(isa(dd)sdbs)", encode(s))
  if scope.len > 0 or board.len > 0:
    g_variant_unref(call("ApplyBatch", g_variant_new("(@a(isa(dd)sdbs)ss)", list.finish,
      scope.cstring, board.cstring)))
  else:
    g_variant_unref(call("DrawMany", g_variant_new("(@a(isa(dd)sdbs))", list.finish)))

proc callout*(args: JsonNode): JsonNode =
  ## Place a labelled arrow beside the target control.
  ## A step's card: a short paragraph on a white card beside the target, with an arrow
  ## from the card to it and the step number on the card's corner.
  let body = text(args, "text")
  if body.len == 0:
    raise newException(ToolError, "text must not be empty")
  let (index, m) = pick(args)
  let (l, t, r, b) = box(args, "target")
  let size = number(args, "size", DefaultFont)
  let accent = if color(args).len > 0: color(args) else: Accent
  let step = int(number(args, "step", 0))
  let lines = wrapText(plain(body), size, number(args, "max_width", 320))
  let pad = 14.0
  let w = float(lines.mapIt(it.runeLen).max) * size * CharWidth + 2 * pad
  let h = float(lines.len) * size * LineSpacing + 2 * pad
  let gap = 48.0
  let (mw, mh) = m.modelSize
  let (cx, cy) = ((l + r) / 2, (t + b) / 2)
  var (x, y) = case text(args, "side", "right")
    of "right": (r + gap, cy - h / 2)
    of "left": (l - gap - w, cy - h / 2)
    of "above": (cx - w / 2, t - gap - h)
    of "below": (cx - w / 2, b + gap)
    else: raise newException(ToolError, "side must be right, left, above or below")
  x = clamp(x, 8, max(float(mw) - w - 8, 8))
  y = clamp(y, 8, max(float(mh) - h - 8, 8))
  # The arrow runs from the card's edge nearest the target to just short of the target.
  let tail = (clamp(cx, x, x + w), clamp(cy, y, y + h))
  let head = (clamp(tail[0], l - 6, r + 6), clamp(tail[1], t - 6, b + 6))
  let card = [(x, y), (x + w, y + h)]
  draw(index, m, "rectangle", card, "#ffffff", 1, filled = true)
  draw(index, m, "rectangle", card, accent, 2)
  draw(index, m, "text", [(x + pad, y + pad)], "#1e293b", size, label = lines.join("\n"))
  if (head[0] - tail[0]) ^ 2 + (head[1] - tail[1]) ^ 2 > 12 * 12:
    draw(index, m, "arrow", [tail, head], accent, DefaultWidth)
  if step > 0:
    draw(index, m, "marker", [(x, y)], accent, 13, label = $step)
  reply("Callout drawn: card [" & $int(x) & ", " & $int(y) & ", " & $int(x + w) & ", " &
    $int(y + h) & "].")

proc drawTool*(args: JsonNode): JsonNode =
  ## Queue a shape with its optional fill and label.
  let kind = text(args, "kind")
  if kind notin ["rectangle", "ellipse", "diamond", "arrow", "line", "highlighter", "pen"]:
    raise newException(ToolError, "kind must be rectangle, ellipse, diamond, arrow, line, highlighter or pen")
  let (index, m) = pick(args)
  let closed = kind in ["rectangle", "ellipse", "diamond"]
  var pts: seq[Point]
  if args.hasKey("center") and args["center"].kind != JNull:
    # A shape by its centre and radius ([rx, ry] for an oval): no corners to work out.
    let c = args["center"]
    if not closed:
      raise newException(ToolError, "center is for rectangle, ellipse and diamond")
    if c.kind != JArray or c.len != 2 or c.anyIt(it.kind notin {JInt, JFloat}):
      raise newException(ToolError, "center must be [x, y]")
    let r = if args.hasKey("radius"): args["radius"] else: newJNull()
    let (rx, ry) =
      if r.kind in {JInt, JFloat}: (r.getFloat, r.getFloat)
      elif r.kind == JArray and r.len == 2 and r.allIt(it.kind in {JInt, JFloat}):
        (r[0].getFloat, r[1].getFloat)
      else: raise newException(ToolError, "radius must be a number or [rx, ry]")
    let (x, y) = (c[0].getFloat, c[1].getFloat)
    pts = @[(x - rx, y - ry), (x + rx, y + ry)]
  else:
    pts = points(args, 2, (if kind == "pen": 10_000 else: 2))
  let label = text(args, "label")
  if label.len > 0 and kind notin ["rectangle", "ellipse", "diamond", "arrow", "line"]:
    raise newException(ToolError, "label is for shapes, arrows and lines; use add_text")
  # Everything is checked before anything is drawn, so an error never leaves half a mark.
  let (labelColor, labelSize) = (color(args, "label_color"), number(args, "size", DefaultFont))
  let fill = color(args, "fill_color")
  if fill.len > 0 and not closed:
    raise newException(ToolError, "fill_color is for rectangle, ellipse and diamond")
  if fill.len > 0:   # a card: the tinted inside first, the outline over its edge
    draw(index, m, kind, pts, fill, 1, filled = true)
  draw(index, m, kind, pts, color(args), number(args, "width", DefaultWidth), flag(args, "filled"))
  if label.len > 0 and closed:   # Inkpane centres it in the shape's box
    draw(index, m, "text", pts, labelColor, labelSize, label = label)
  elif label.len > 0:
    # Beside the middle of the arrow, clear of the line: above a level one (centred by
    # Inkpane, which knows the text's width), to the right of a steep one.
    let ((ax, ay), (bx, by)) = (pts[0], pts[1])
    let (mx, my) = ((ax + bx) / 2, (ay + by) / 2)
    let length = max(sqrt((bx - ax) ^ 2 + (by - ay) ^ 2), 1)   # hypot needs glibc 2.35
    let (dx, dy) = ((bx - ax) / length, (by - ay) / length)
    let at =
      if abs(dx) >= 0.5:
        var (nx, ny) = (dy, -dx)   # the normal pointing up the screen
        if ny > 0: (nx, ny) = (-nx, -ny)
        let reach = labelSize * 0.75 + 6
        let c = (mx + nx * reach, my + ny * reach)
        @[c, c]
      else:
        @[(mx + 10, my - labelSize * 0.7)]
    draw(index, m, "text", at, labelColor, labelSize, label = label)
  reply("Drew " & kind & (if label.len > 0: " with its label" else: "") & " on monitor " &
    $index & ".")

proc circle*(args: JsonNode): JsonNode =
  ## An ellipse inside a box only touches the box's sides, so one drawn on a control's
  ## own box cuts its corners: grow it by √2 (through the corners) plus a margin.
  let (left, top, right, bottom) = box(args, "box")
  let (cx, cy) = ((left + right) / 2, (top + bottom) / 2)
  let rx = (right - left) / 2 * sqrt(2.0) + 4
  let ry = (bottom - top) / 2 * sqrt(2.0) + 4
  let (index, m) = pick(args)
  draw(index, m, "ellipse", [(cx - rx, cy - ry), (cx + rx, cy + ry)], color(args),
    number(args, "width", DefaultWidth))
  result = reply("Circled [" & $int(left) & ", " & $int(top) & ", " & $int(right) & ", " &
    $int(bottom) & "] on monitor " & $index & "; the ellipse spans [" & $int(cx - rx) & ", " &
    $int(cy - ry) & ", " & $int(cx + rx) & ", " & $int(cy + ry) & "].")
  let label = text(args, "label")
  if label.len == 0:
    return
  # The label goes just outside the ellipse on the side asked for; its width is estimated.
  let font = number(args, "size", DefaultFont)
  let (w, h) = (float(label.runeLen) * font * CharWidth, font * LineSpacing)
  let gap = 8.0
  let (mw, mh) = m.modelSize
  let side = text(args, "label_side", "right")
  var (x, y) = case side
    of "right": (cx + rx + gap, cy - h / 2)
    of "left": (cx - rx - gap - w, cy - h / 2)
    of "above": (cx - w / 2, cy - ry - gap - h)
    of "below": (cx - w / 2, cy + ry + gap)
    else: raise newException(ToolError, "label_side must be right, left, above or below")
  x = clamp(x, 0, max(float(mw) - w, 0))
  y = clamp(y, 0, max(float(mh) - h, 0))
  # Above and below are centred by Inkpane, which knows the text's real width.
  let at = if side in ["above", "below"]: @[(cx, y), (cx, y + h)] else: @[(x, y)]
  draw(index, m, "text", at, color(args), font, label = label)
  result = reply(result["content"][0]["text"].getStr & " Label at about [" & $int(x) & ", " &
    $int(y) & ", " & $int(x + w) & ", " & $int(y + h) & "].")

proc addText*(args: JsonNode): JsonNode =
  ## Queue a label with optional wrapping and alignment.
  let label = text(args, "text")
  if label.len == 0:
    raise newException(ToolError, "text must not be empty")
  let (index, m) = pick(args)
  let (x, y) = (number(args, "x", 0), number(args, "y", 0))
  let size = number(args, "size", DefaultFont)
  let maxWidth = number(args, "max_width", 0)
  let shown = if maxWidth > 0: wrapText(label, size, maxWidth).join("\n") else: label
  # Two equal points: Inkpane centres the text on them.
  let at = if flag(args, "centered"): @[(x, y), (x, y)] else: @[(x, y)]
  draw(index, m, "text", at, color(args), size, label = shown)
  let lineCount = shown.count('\n') + 1
  reply("Added text on monitor " & $index & ": " & $lineCount &
    (if lineCount == 1: " line" else: " lines") & ", about " &
    $int(float(lineCount) * size * LineSpacing) & " px tall.")

proc addStepMarker*(args: JsonNode): JsonNode =
  ## Queue an automatic or manually numbered marker.
  let (index, m) = pick(args)
  let step = int(number(args, "number", 0))
  draw(index, m, "marker", [(number(args, "x", 0), number(args, "y", 0))], color(args),
    number(args, "size", DefaultRadius), label = (if step > 0: $step else: ""))
  reply("Added a numbered step marker on monitor " & $index & ".")

const BatchTools = ["draw", "circle", "callout", "add_text", "add_step_marker"]
const BatchLimit* = 500

proc batch*(args: JsonNode): JsonNode =
  ## Many marks in one call, sent to Inkpane together: one round trip, one undo_last.
  ## Every item is checked before anything is drawn.
  let items = if args.hasKey("items"): args["items"] else: newJNull()
  if items.kind != JArray or items.len == 0 or items.len > BatchLimit:
    raise newException(ToolError, "items must be an array of 1 to " & $BatchLimit & " marks")
  let defaults = if args.hasKey("defaults") and args["defaults"].kind != JNull:
    args["defaults"].copy else: newJObject()
  if defaults.kind != JObject:
    raise newException(ToolError, "defaults must be an object")
  if args.hasKey("monitor") and not defaults.hasKey("monitor"):
    defaults["monitor"] = args["monitor"]
  let board = text(args, "board")
  if board.len > 0 and board notin ["none", "whiteboard", "blackboard"]:
    raise newException(ToolError, "board must be none, whiteboard or blackboard")
  let scope = text(args, "clear")
  if scope.len > 0 and scope notin ["ai", "all"]:
    raise newException(ToolError, "clear must be ai or all")
  var notes: seq[string]
  for i, item in items.elems:
    if item.kind != JObject:
      raise newException(ToolError, "item " & $i & " must be an object")
    let merged = newJObject()
    for key, value in defaults:
      merged[key] = value
    for key, value in item:
      merged[key] = value
    let name = text(merged, "tool", "draw")
    if name notin BatchTools:
      raise newException(ToolError, "item " & $i & ": tool must be " & BatchTools.join(", "))
    # A default that does not fit this item (a fill for an arrow, a kind for text) is
    # ignored rather than refused; the item's own keys are still checked.
    let closed = text(merged, "kind") in ["rectangle", "ellipse", "diamond"]
    for key in ["fill_color", "filled", "center", "radius"]:
      if defaults.hasKey(key) and not item.hasKey(key) and not (name == "draw" and closed):
        merged.delete(key)
    if name != "draw" and defaults.hasKey("kind") and not item.hasKey("kind"):
      merged.delete("kind")
    let said = try:
        case name
        of "draw": drawTool(merged)
        of "circle": circle(merged)
        of "callout": callout(merged)
        of "add_text": addText(merged)
        else: addStepMarker(merged)
      except ToolError as e:
        raise newException(ToolError, "item " & $i & " (" & name & "): " & e.msg &
          ". Nothing was drawn.")
    if name in ["circle", "callout", "add_text"]:   # positions worth knowing
      notes.add($i & ": " & said["content"][0]["text"].getStr)
  # The service validates every shape before applying the clear or board change.
  flush(scope, board)
  reply("Drew " & $items.len & " items (undo_last removes the new marks only, without restoring a clear or board change)" &
    (if board in ["whiteboard", "blackboard"]: " on the " & board else: "") & "." &
    (if notes.len > 0: "\n" & notes.join("\n") else: ""))

proc undoLast*(args: JsonNode): JsonNode =
  ## Remove this session’s most recent group of marks.
  let r = call("UndoAi")
  var removed: cint
  g_variant_get(r, "(b)", addr removed)
  g_variant_unref(r)
  reply(if removed != 0: "Removed your most recent tool call's marks." else: "You have no marks to remove.")

proc clear*(args: JsonNode): JsonNode =
  ## Clear this session’s marks or explicitly clear the entire drawing.
  let scope = text(args, "scope", "ai")
  if scope notin ["ai", "all"]:
    raise newException(ToolError, "scope must be ai or all")
  g_variant_unref(call("Clear", g_variant_new("(b)", cint(scope == "ai"))))
  reply(if scope == "ai": "Cleared marks owned by this session." else: "Removed all drawing, including the user's.")

proc setBoard*(args: JsonNode): JsonNode =
  ## Select the desktop, whiteboard or blackboard.
  let board = text(args, "board")
  if board notin ["none", "whiteboard", "blackboard"]:
    raise newException(ToolError, "board must be none, whiteboard or blackboard")
  g_variant_unref(call("SetBoard", g_variant_new("(s)", board.cstring)))
  reply("Board: " & board & ".")

proc close*(args: JsonNode): JsonNode =
  ## Close the overlay for every participant.
  g_variant_unref(call("Hide"))
  reply("Closed Inkpane's overlay and cleared all drawing.")
