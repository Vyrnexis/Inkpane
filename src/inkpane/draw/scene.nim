import std/[math, sequtils, strutils, unicode]

import sdl3

# Drawn items for one monitor. Items are kept as data (not pixels) so undo, the eraser
# and every tool work on the same list. A pen item is its path; a shape is the two
# corners of the drag, and its outline is computed from them when drawn. Text and step
# markers are placed with a click; their points are the box they cover on screen.

const
  HistoryBudget = 32 * 1024 * 1024   # approximate bytes per monitor, including redo
  MinPointDistance = 1.5   # logical px; denser input only adds noise and vertices
  SmoothingFactor = 0.35   # 0 = raw input, closer to 1 = smoother but laggier lines
  SnapAngle = PI / 12      # Shift snaps lines and arrows to 15° steps
  EraserRadius* = 8'f32
  HighlighterAlpha = 0.35'f32
  HighlighterMinWidth = 16'f32

type
  Tool* = enum
    Pen, Line, Arrow, Highlighter, Rectangle, Diamond, Ellipse, Text, Marker, Laser, Eraser

  Item* = object
    kind*: Tool           # never Eraser or Laser
    color*: FColor
    width*: float32
    points*: seq[FPoint]  # pen: the path; shapes: [start, end] of the drag
    filled*: bool         # rectangle, diamond, ellipse: solid inside
    text*: string         # text: what was typed; marker: its number
    owner*: string        # unique D-Bus sender for AI marks
    pressure*: seq[float32]  # one per pen point, empty for constant-width strokes
    aiGroup*: int         # the AI's Draw or DrawMany call it came from (1, 2, …); 0 by hand

  Change = object
    ## One undo step: `count` items from `index` on (one drawn or erased item, or all of
    ## them for a clear). `present` says whether they are in the scene right now; undoing
    ## or redoing flips it, moving the items between the scene and the change.
    index: int
    count: int
    items: seq[Item]
    present: bool
    replacement: bool     # swap one item in place for a move or text correction
    group: int            # positive for AI batches, negative for eraser gestures
    bytes: int
    owner: string

  Scene* = object
    items*: seq[Item]
    drawing*: bool        # the last item is still being drawn
    revision*: int        # bumped when items are removed or restored, not when they grow
    undoStack: seq[Change]
    redoStack: seq[Change]
    historyBytes, eraserGroup: int
    erasing*: bool
    moving*, revising*: bool
    editIndex: int
    original: Item
    anchor: FPoint        # where the drag started
    smoothed: FPoint

const
  Straight* = {Line, Arrow, Highlighter}
  Fillable* = {Rectangle, Diamond, Ellipse}
  Placed* = {Text, Marker}   # put down with a click instead of dragged

proc toolNamed*(name: string): Tool =
  ## "rectangle", "Marker" …, any case; ValueError for anything else.
  for tool in Tool:
    if cmpIgnoreCase($tool, name) == 0:
      return tool
  raise newException(ValueError, "unknown tool: " & name)

# glibc gave hypot (2.35) and the float32 maths functions atan2f, hypotf and sqrtf (2.43)
# new versions, so a binary calling them won't start on older systems. sqrt and atan2 in
# float64 are as old as glibc; screen distances never need hypot's overflow care.
proc length*(dx, dy: float32): float32 =
  float32(sqrt(float(dx) * float(dx) + float(dy) * float(dy)))

proc angle*(dy, dx: float32): float32 =
  float32(arctan2(float(dy), float(dx)))

proc distance(a, b: FPoint): float32 =
  length(a.x - b.x, a.y - b.y)

proc toolWidth*(kind: Tool, width: float32): float32 =
  ## The highlighter is a wide marker; every other tool draws at the chosen width.
  if kind == Highlighter: max(width * 3, HighlighterMinWidth) else: width

proc toolColor*(kind: Tool, color: FColor, opacity = HighlighterAlpha): FColor =
  ## Apply the configured opacity only to highlighter strokes.
  result = color
  if kind == Highlighter:
    result.a = clamp(opacity, 0, 1)

############################
# Shapes
############################

proc dragCorners(kind: Tool, anchor, to: FPoint, shift, ctrl: bool): array[2, FPoint] =
  var dx = to.x - anchor.x
  var dy = to.y - anchor.y
  if kind in Straight:
    if shift:   # snap the angle, keep the length
      let snapped = round(angle(dy, dx) / SnapAngle) * SnapAngle
      let reach = length(dx, dy)
      dx = cos(snapped) * reach
      dy = sin(snapped) * reach
    return [anchor, FPoint(x: anchor.x + dx, y: anchor.y + dy)]
  if shift:     # square, circle, equal-sided diamond
    let side = max(abs(dx), abs(dy))
    dx = copySign(side, dx)
    dy = copySign(side, dy)
  let start = if ctrl: FPoint(x: anchor.x - dx, y: anchor.y - dy) else: anchor
  [start, FPoint(x: anchor.x + dx, y: anchor.y + dy)]

proc outline*(item: Item): seq[seq[FPoint]] =
  ## The polylines a shape is drawn with (pen items are their own path).
  let a = item.points[0]
  let b = item.points[^1]
  case item.kind
  of Pen, Eraser, Laser, Line, Highlighter:
    result = @[@[a, b]]
  of Text, Marker:   # the box, for the eraser
    result = @[@[a, FPoint(x: b.x, y: a.y), b, FPoint(x: a.x, y: b.y), a]]
  of Arrow:
    let length = distance(a, b)
    result = @[@[a, b]]
    if length > 0:
      let head = min(max(item.width * 3, 14), length / 2)
      let direction = angle(b.y - a.y, b.x - a.x)
      proc wing(side: float32): FPoint =
        FPoint(x: b.x - cos(direction + side) * head, y: b.y - sin(direction + side) * head)
      result.add(@[wing(PI / 7), b, wing(-PI / 7)])
  of Rectangle:
    result = @[@[a, FPoint(x: b.x, y: a.y), b, FPoint(x: a.x, y: b.y), a]]
  of Diamond:
    let center = FPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    let top = FPoint(x: center.x, y: a.y)
    result = @[@[top, FPoint(x: b.x, y: center.y), FPoint(x: center.x, y: b.y),
      FPoint(x: a.x, y: center.y), top]]
  of Ellipse:
    let center = FPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    let rx = abs(b.x - a.x) / 2
    let ry = abs(b.y - a.y) / 2
    let segments = clamp(int(length(rx, ry) * 0.6), 24, 160)
    var ring: seq[FPoint]
    for i in 0 .. segments:
      let angle = float32(i) / float32(segments) * 2 * PI
      ring.add(FPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry))
    result = @[ring]

############################
# Drawing
############################

proc cost(item: Item): int =
  sizeof(Item) + item.points.len * sizeof(FPoint) + item.pressure.len * sizeof(float32) +
    item.text.len + item.owner.len

proc together(a, b: Change): bool =
  a.group != 0 and a.group == b.group and a.owner == b.owner

proc record(scene: var Scene, change: sink Change) =
  # Charge the larger of undo and redo up front. Keep the most recent action intact,
  # even if a single clear exceeds the budget.
  for old in scene.redoStack:
    scene.historyBytes -= old.bytes
  scene.redoStack.setLen(0)
  var saved, visible = 0
  for item in change.items: saved += item.cost
  if change.present:
    for i in change.index ..< change.index + change.count:
      visible += scene.items[i].cost
  change.bytes = sizeof(Change) + change.owner.len + max(saved, visible)
  scene.historyBytes += change.bytes
  scene.undoStack.add(move(change))
  var first = 0
  while scene.historyBytes > HistoryBudget and first < scene.undoStack.high:
    var stop = first + 1
    while stop < scene.undoStack.len and together(scene.undoStack[first], scene.undoStack[stop]):
      inc stop
    if stop == scene.undoStack.len: break
    for i in first ..< stop: scene.historyBytes -= scene.undoStack[i].bytes
    first = stop
  if first > 0: scene.undoStack.delete(0 ..< first)

proc beginMove*(scene: var Scene, index: int, point: FPoint) =
  ## Keep an unmodified copy so Esc and undo restore the original coordinates exactly.
  if scene.drawing or scene.moving or index notin 0 .. scene.items.high: return
  scene.moving = true
  scene.anchor = point
  scene.editIndex = index
  scene.original = scene.items[index]

proc moveItem*(scene: var Scene, point: FPoint) =
  ## Translate the selected item from its initial position.
  if not scene.moving: return
  let dx = point.x - scene.anchor.x
  let dy = point.y - scene.anchor.y
  for i, p in scene.original.points:
    scene.items[scene.editIndex].points[i] = FPoint(x: p.x + dx, y: p.y + dy)
  inc scene.revision

proc finishMove*(scene: var Scene) =
  ## Commit one movement as a single undo step.
  if not scene.moving: return
  scene.moving = false
  if scene.items[scene.editIndex].points != scene.original.points:
    scene.record(Change(index: scene.editIndex, count: 1, present: true,
      replacement: true, items: @[move(scene.original)]))
  scene.original = Item()

proc cancelMove*(scene: var Scene) =
  ## Restore the item without changing either history stack.
  if not scene.moving: return
  scene.items[scene.editIndex] = move(scene.original)
  scene.moving = false
  inc scene.revision

proc editText*(scene: var Scene, index: int) =
  ## Temporarily put the label last to reuse the normal typing and caret path.
  if scene.drawing or scene.moving or index notin 0 .. scene.items.high or
      scene.items[index].kind != Text: return
  scene.revising = true
  scene.drawing = true
  scene.editIndex = index
  scene.original = scene.items[index]
  scene.items.delete(index)
  scene.items.add(scene.original)
  inc scene.revision

proc penPoint(item: var Item, point: FPoint, pressure: float32) =
  if pressure != 1 and item.pressure.len == 0:
    item.pressure = newSeqWith(item.points.len, 1'f32)
  if item.pressure.len > 0 or pressure != 1:
    item.pressure.add(clamp(pressure, 0.1'f32, 1'f32))
  item.points.add(point)

proc begin*(scene: var Scene, kind: Tool, at: FPoint, color: FColor, width: float32,
    filled = false, opacity = HighlighterAlpha, pressure = 1'f32) =
  ## Start a drag or label. Only pen strokes sample pressure.
  scene.items.add(Item(kind: kind, color: toolColor(kind, color, opacity), width: toolWidth(kind, width),
    points: @[at, at], filled: filled and kind in Fillable))
  if kind == Pen:
    scene.items[^1].points.setLen(0)
    scene.items[^1].penPoint(at, pressure)
  scene.anchor = at
  scene.smoothed = at
  scene.drawing = true

proc moveTo*(scene: var Scene, to: FPoint, shift = false, ctrl = false, pressure = 1'f32): bool =
  ## Follows the pointer; returns true when the item changed and needs a redraw.
  if not scene.drawing:
    return false
  template item: untyped = scene.items[^1]
  if item.kind in Placed:
    return false
  if item.kind != Pen:
    item.points = @(dragCorners(item.kind, scene.anchor, to, shift, ctrl))
    return true
  # Exponential smoothing hides mouse jitter without a visible lag at normal speeds.
  scene.smoothed = FPoint(
    x: scene.smoothed.x + (to.x - scene.smoothed.x) * (1 - SmoothingFactor),
    y: scene.smoothed.y + (to.y - scene.smoothed.y) * (1 - SmoothingFactor)
  )
  if distance(item.points[^1], scene.smoothed) < MinPointDistance:
    return false
  item.penPoint(scene.smoothed, pressure)
  true

proc finish*(scene: var Scene, at: FPoint, shift = false, ctrl = false, pressure = 1'f32) =
  ## Commit a stroke or text revision, dropping empty items.
  if not scene.drawing:
    return
  template item: untyped = scene.items[^1]
  if item.kind == Pen:
    # Finish exactly where the pointer was released, not at the smoothed position.
    if distance(item.points[^1], at) >= 0.5:
      item.penPoint(at, pressure)
  elif item.kind notin Placed:
    discard scene.moveTo(at, shift, ctrl)
  scene.drawing = false
  if scene.revising:
    scene.revising = false
    let revised = scene.items.pop()
    let keep = revised.text.len > 0
    if keep: scene.items.insert(revised, scene.editIndex)
    if revised.text != scene.original.text:
      scene.record(Change(index: scene.editIndex, count: 1, present: keep,
        replacement: keep, items: @[move(scene.original)]))
    scene.original = Item()
    inc scene.revision
    return
  let empty = if item.kind == Text: item.text.len == 0
              elif item.kind == Pen: false
              else: distance(item.points[0], item.points[1]) < 2   # a click, not a shape
  if empty:   # never in the mesh: it was still being drawn
    scene.items.setLen(scene.items.len - 1)
    return
  scene.record(Change(index: scene.items.high, count: 1, present: true))

proc cancel*(scene: var Scene) =
  ## Drops the item being drawn (Esc while typing or dragging).
  scene.cancelMove()
  scene.erasing = false
  if scene.drawing:
    scene.items.setLen(scene.items.len - 1)
    if scene.revising:
      scene.items.insert(move(scene.original), scene.editIndex)
      scene.revising = false
    scene.drawing = false
    inc scene.revision

############################
# Text and markers
############################

proc editingText*(scene: Scene): bool =
  scene.drawing and scene.items[^1].kind == Text

proc typeText*(scene: var Scene, text: string) =
  if scene.editingText:
    scene.items[^1].text.add(text)

proc deleteLast*(scene: var Scene) =
  ## Backspace: removes the last character, not just its last byte.
  if scene.editingText:
    template text: untyped = scene.items[^1].text
    if text.len > 0:
      text.setLen(text.len - text.lastRune(text.high)[1])

proc setBox*(item: var Item, size: FPoint) =
  ## Text knows its size only once rendered; the eraser needs it.
  item.points = @[item.points[0],
    FPoint(x: item.points[0].x + size.x, y: item.points[0].y + size.y)]

proc nextMarker(scene: Scene): int =
  ## One past the highest number on screen: undoing the last marker frees its number
  ## again, and erasing one in the middle never makes the next a duplicate.
  for item in scene.items:
    if item.kind == Marker:
      result = max(result, parseInt(item.text))
  inc result

proc addItem*(scene: var Scene, item: Item) =
  ## A finished item from outside (the MCP server). It goes in before an item the user
  ## is still drawing, so their drag carries on; that moves the user's item, so the mesh
  ## is rebuilt.
  let at = scene.items.len - ord(scene.drawing)
  scene.items.insert(item, at)
  if scene.drawing:
    inc scene.revision
  scene.record(Change(index: at, count: 1, present: true, group: item.aiGroup, owner: item.owner))

proc addMarker*(scene: var Scene, center: FPoint, radius: float32, color: FColor,
    aiGroup = 0, number = 0, owner = "") =
  ## Numbered from 1 on, or `number` when given (a tutorial's step 3 stays 3).
  let shown = if number > 0: number else: scene.nextMarker
  scene.addItem(Item(kind: Marker, color: color, width: radius * 2, text: $shown,
    points: @[FPoint(x: center.x - radius, y: center.y - radius),
              FPoint(x: center.x + radius, y: center.y + radius)], aiGroup: aiGroup, owner: owner))

############################
# Eraser
############################

proc segmentHit(p, a, b: FPoint, reachA, reachB: float32): bool =
  let dx = b.x - a.x
  let dy = b.y - a.y
  let lengthSquared = dx * dx + dy * dy
  let t = if lengthSquared == 0: 0'f32
          else: clamp(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0, 1)
  distance(p, FPoint(x: a.x + t * dx, y: a.y + t * dy)) <= reachA + t * (reachB - reachA)

proc touches(path: openArray[FPoint], p: FPoint, reach: float32): bool =
  if path.len == 1:
    return distance(p, path[0]) <= reach
  for i in 1 ..< path.len:
    if segmentHit(p, path[i - 1], path[i], reach, reach):
      return true

proc inside(path: openArray[FPoint], p: FPoint): bool =
  ## Even-odd test against a closed outline.
  var j = path.high
  for i in 0 .. path.high:
    let a = path[i]
    let b = path[j]
    if (a.y > p.y) != (b.y > p.y) and p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x:
      result = not result
    j = i

proc touches(item: Item, p: FPoint): bool =
  let reach = if item.kind in Placed: EraserRadius else: EraserRadius + item.width / 2
  if item.kind == Pen:
    if item.pressure.len == 0:
      return item.points.touches(p, reach)
    var reachA = EraserRadius + item.width * item.pressure[0] / 2
    for i, point in item.points:
      let reachB = EraserRadius + item.width * item.pressure[i] / 2
      if segmentHit(p, item.points[max(i - 1, 0)], point, reachA, reachB):
        return true
      reachA = reachB
    return false
  for path in item.outline():
    if path.touches(p, reach) or ((item.filled or item.kind in Placed) and path.inside(p)):
      return true

proc hitTest*(scene: Scene, point: FPoint, textOnly = false): int =
  ## Index of the topmost item within eraser reach, or -1 if none.
  for i in countdown(scene.items.high - ord(scene.drawing), 0):
    if textOnly and scene.items[i].kind != Text: continue
    if scene.items[i].touches(point): return i
  -1

proc beginErase*(scene: var Scene) =
  ## Give consecutive removals from one swipe the same undo group.
  dec scene.eraserGroup
  scene.erasing = true

proc endErase*(scene: var Scene) =
  ## Finish the current swipe.
  scene.erasing = false

proc flip(scene: var Scene, change: var Change) =
  ## Undoes `change` (or redoes it) and turns it into its own inverse.
  if change.replacement:
    swap(scene.items[change.index], change.items[0])
    inc scene.revision
    return
  if change.present:
    change.items = scene.items[change.index ..< change.index + change.count]
    scene.items.delete(change.index ..< change.index + change.count)
  else:
    scene.items.insert(move(change.items), change.index)
  change.present = not change.present
  inc scene.revision

proc removeAt*(scene: var Scene, index: int) =
  ## Removes one item as an undo step, like the eraser does.
  if index notin 0 .. scene.items.high - ord(scene.drawing) or scene.moving or scene.revising: return
  var change = Change(index: index, count: 1, present: true,
    group: (if scene.erasing: scene.eraserGroup else: 0))
  scene.flip(change)
  scene.record(move(change))

proc eraseAt*(scene: var Scene, p: FPoint): bool =
  ## Remove every item under the eraser.
  if scene.drawing or scene.moving: return false
  for i in countdown(scene.items.high, 0):
    if scene.items[i].touches(p):
      scene.removeAt(i)
      result = true

proc eraseAlong*(scene: var Scene, a, b: FPoint): bool =
  ## Erases from `a` to `b`, so a fast swipe catches thin lines between two mouse events.
  let steps = max(int(ceil(distance(a, b) / EraserRadius)), 1)
  for i in 1 .. steps:
    let t = float32(i) / float32(steps)
    if scene.eraseAt(FPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)):
      result = true

############################
# Drawn by the AI
############################

proc aiItem*(kind: Tool, points: seq[FPoint], color: FColor, width: float32, group: int,
    filled = false, text = "", owner = "", opacity = HighlighterAlpha): Item =
  ## An item as the MCP server describes it: shapes by two corners, arrows and lines by
  ## tail and head, the pen by its path, text by its top-left corner.
  Item(kind: kind, owner: owner, color: toolColor(kind, color, opacity),
    width: toolWidth(kind, width), aiGroup: group,
    points: (if kind == Text: @[points[0], points[0]] else: points),
    filled: filled and kind in Fillable, text: text)

proc newestAiGroup*(scene: Scene, owner = ""): int =
  ## The group of the AI's newest call still on screen; 0 when none is.
  for item in scene.items:
    if item.owner == owner: result = max(result, item.aiGroup)

proc clearAi*(scene: var Scene, group = 0, owner = ""): bool =
  ## Removes the AI's items of `group`, or all of them for 0; the user's drawing stays.
  if scene.revising or scene.moving or scene.erasing: return false
  scene.beginErase()
  defer: scene.endErase()
  for i in countdown(scene.items.high - ord(scene.drawing), 0):
    let item = scene.items[i].aiGroup
    if item > 0 and group in [0, item] and scene.items[i].owner == owner:
      scene.removeAt(i)
      result = true

############################
# History
############################

proc undo*(scene: var Scene): bool =
  ## Apply one user action, including all changes belonging to its group.
  if scene.drawing or scene.erasing or scene.moving or scene.undoStack.len == 0:
    return false
  while true:
    var change = scene.undoStack.pop()
    scene.flip(change)
    scene.redoStack.add(move(change))
    if scene.undoStack.len == 0 or not together(scene.undoStack[^1], scene.redoStack[^1]):
      break
  true

proc redo*(scene: var Scene): bool =
  ## Apply one user action, including all changes belonging to its group.
  if scene.drawing or scene.erasing or scene.moving or scene.redoStack.len == 0:
    return false
  while true:
    var change = scene.redoStack.pop()
    scene.flip(change)
    scene.undoStack.add(move(change))
    if scene.redoStack.len == 0 or not together(scene.redoStack[^1], scene.undoStack[^1]):
      break
  true

proc clear*(scene: var Scene) =
  ## Removes everything as one undo step, so a stray C or Delete costs nothing.
  scene.cancel()
  if scene.items.len == 0:
    return
  var change = Change(index: 0, count: scene.items.len, present: true)
  scene.flip(change)
  scene.record(move(change))

proc stash*(scene: var Scene): Scene =
  ## What closing keeps: an empty scene whose one undo step brings the drawing back, so
  ## Ctrl+Z after reopening undoes the close. With nothing on screen, what was removed
  ## last is kept instead (a clear just before closing). The rest of the history goes.
  scene.cancel()
  if scene.items.len > 0:
    result.record(Change(count: scene.items.len, items: move(scene.items)))
  elif scene.undoStack.len > 0 and not scene.undoStack[^1].present:
    discard scene.undo()
    result.record(Change(count: scene.items.len, items: move(scene.items)))
