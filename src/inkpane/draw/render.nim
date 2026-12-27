import std/math

import sdl3

import scene

# Thick, round-jointed lines built from triangles. SDL's renderer only draws 1px lines,
# so every item becomes a mesh: a quad per segment, a disc at each end, and a disc at
# every bend sharp enough to leave a visible gap between its two quads (which also
# rounds the corners of shapes; along a smooth pen line most points need none). Filled shapes add a triangle fan; the highlighter is a
# single flat-ended quad, so its translucent colour never overlaps itself.
#
# Items are only appended while drawing, so the mesh is kept between frames and extended;
# it is rebuilt only when undo, redo, the eraser or clear change the scene's revision.
# A shape being dragged changes on every move, so it is drawn separately until finished.
#
# SDL draws triangles without anti-aliasing, so every edge gets a fringe one screen pixel
# wide that fades to transparent. That smooths edges at the cost of a few vertices, where
# multisampling would need a framebuffer several times the size of the screen.

type
  Mesh* = object
    vertices: seq[Vertex]
    indices: seq[cint]
    labels: seq[tuple[index, stop: int]]  # insert each text texture after these indices
    revision: int   # scene revision the mesh was built from
    item: int       # item being extended (the last one tessellated)
    point: int      # points of that pen item already tessellated
    pixel: float32  # one screen pixel in logical units: the width of the edge fringe
    capVertex: int  # where the growing pen line's end cap starts, to replace it
    capIndex: int
    background: FColor   # opaque on a whiteboard/blackboard, else transparent

proc clear*(mesh: var Mesh) =
  mesh.vertices.setLen(0)
  mesh.indices.setLen(0)
  mesh.labels.setLen(0)

proc onBackground*(color, background: FColor): FColor =
  ## Auto-contrast: a colour that would vanish on a board (white on white, black on
  ## black) is shown in the opposite one. Only the display changes, not the item.
  result = color
  if background.a < 1:
    return
  let difference = abs(color.r - background.r) + abs(color.g - background.g) + abs(color.b - background.b)
  if difference < 0.45:
    let light = background.r + background.g + background.b > 1.5
    let value = if light: 0.05'f32 else: 1'f32
    result = FColor(r: value, g: value, b: value, a: color.a)

proc shown*(item: Item, background: FColor): FColor =
  ## The colour an item is drawn in. An AI picks its colours for the board on purpose
  ## (light tints on a whiteboard), so only hand-drawn items get auto-contrast.
  if item.aiGroup > 0: item.color else: item.color.onBackground(background)

proc setBackground*(mesh: var Mesh, background: FColor) =
  ## Called when the board changes; the next update rebuilds the mesh in its colours.
  if background != mesh.background:
    mesh.background = background
    mesh.revision = -1

proc setPixelSize*(mesh: var Mesh, size: float32) =
  ## Called when the monitor's scale changes; the next update rebuilds the mesh.
  if size != mesh.pixel:
    mesh.pixel = size
    mesh.revision = -1

proc pixelSize*(mesh: Mesh): float32 =
  mesh.pixel

proc transparent(color: FColor): FColor =
  FColor(r: color.r, g: color.g, b: color.b, a: 0)

proc fringe(mesh: Mesh): float32 =
  if mesh.pixel > 0: mesh.pixel else: 1

proc circleSegments(radius: float32): int =
  # Enough segments that the edge looks round at this size, without wasting vertices.
  clamp(int(radius * 1.6), 8, 48)

proc addDisc*(mesh: var Mesh, center: FPoint, radius: float32, color: FColor) =
  ## Solid up to half a pixel inside `radius`, fading out to half a pixel outside.
  let segments = circleSegments(radius)
  let half = mesh.fringe / 2
  let inner = max(radius - half, 0)
  let outer = radius + half
  let edge = transparent(color)
  let base = cint(mesh.vertices.len)
  mesh.vertices.add(Vertex(position: center, color: color))
  for i in 0 ..< segments:
    let angle = float32(i) / float32(segments) * 2 * PI
    let (dx, dy) = (cos(angle), sin(angle))
    mesh.vertices.add(Vertex(position: FPoint(x: center.x + dx * inner, y: center.y + dy * inner), color: color))
    mesh.vertices.add(Vertex(position: FPoint(x: center.x + dx * outer, y: center.y + dy * outer), color: edge))
  for i in 0 ..< segments:
    let a = base + 1 + cint(i * 2)
    let b = base + 1 + cint(((i + 1) mod segments) * 2)
    mesh.indices.add([base, a, b, a, a + 1, b, a + 1, b + 1, b])

proc segment(mesh: var Mesh, a, b: FPoint, radius, endRadius: float32, color: FColor) =
  let dx = b.x - a.x
  let dy = b.y - a.y
  let span = length(dx, dy)
  if span < 0.001:
    return
  # Unit perpendicular; the quad is solid to half a pixel inside each side and fades out
  # to half a pixel outside. The ends are left hard: paths cover them with discs.
  let nx = -dy / span
  let ny = dx / span
  let half = mesh.fringe / 2
  let edge = transparent(color)
  let base = cint(mesh.vertices.len)
  for (sign, outside) in [(1'f32, true), (1'f32, false), (-1'f32, false), (-1'f32, true)]:
    for (p, r) in [(a, radius), (b, endRadius)]:
      let offset = sign * (if outside: r + half else: max(r - half, 0))
      mesh.vertices.add(Vertex(position: FPoint(x: p.x + nx * offset, y: p.y + ny * offset),
        color: (if outside: edge else: color)))
  for strip in 0 .. 2:
    let s = base + cint(strip * 2)
    mesh.indices.add([s, s + 1, s + 2, s + 1, s + 3, s + 2])

proc addSegment*(mesh: var Mesh, a, b: FPoint, radius: float32, color: FColor) =
  ## Append a straight, constant-width stroke without end caps.
  mesh.segment(a, b, radius, radius, color)

proc needsJoint(mesh: Mesh, a, b, c: FPoint, radius: float32): bool =
  ## Whether the bend at `b` opens a gap of half a pixel or more on its outer side.
  var turn = abs(angle(c.y - b.y, c.x - b.x) - angle(b.y - a.y, b.x - a.x))
  if turn > PI:
    turn = 2 * PI - turn
  radius * turn > mesh.fringe / 2

proc addPath*(mesh: var Mesh, path: openArray[FPoint], width: float32, color: FColor,
    first = 0, pressure: openArray[float32] = []) =
  ## Tessellates path[first ..]. Continuing a path (first > 0) must follow the call that
  ## added its earlier points: the end cap left then is replaced, since that end is now
  ## a bend.
  template radius(i: int): float32 =
    width / 2 * (if pressure.len == 0: 1'f32 else: pressure[i])
  if first > 0:
    mesh.vertices.setLen(mesh.capVertex)
    mesh.indices.setLen(mesh.capIndex)
  elif path.len > 0:
    mesh.addDisc(path[0], radius(0), color)   # start cap
  for i in max(first, 1) .. path.high:
    if i >= 2 and mesh.needsJoint(path[i - 2], path[i - 1], path[i], radius(i - 1)):
      mesh.addDisc(path[i - 1], radius(i - 1), color)
    mesh.segment(path[i - 1], path[i], radius(i - 1), radius(i), color)
  mesh.capVertex = mesh.vertices.len
  mesh.capIndex = mesh.indices.len
  if path.len > 1:
    mesh.addDisc(path[^1], radius(path.high), color)  # end cap

proc addTaperedPath*(mesh: var Mesh, points: openArray[FPoint], radii: openArray[float32],
    colors: openArray[FColor]) =
  ## Continuous ribbon with per-point radius and colour/alpha (used by the laser trail),
  ## so translucent points fade smoothly without overlapping at joints.
  if points.len == 0:
    return
  if points.len == 1:
    mesh.addDisc(points[0], radii[0], colors[0])
    return
  let half = mesh.fringe / 2
  let base = cint(mesh.vertices.len)
  var lastDir = FPoint(x: 1, y: 0)
  for i in 0 .. points.high:
    var dx, dy: float32
    if i == 0:
      dx = points[1].x - points[0].x
      dy = points[1].y - points[0].y
    elif i == points.high:
      dx = points[i].x - points[i - 1].x
      dy = points[i].y - points[i - 1].y
    else:
      let ax = points[i].x - points[i - 1].x
      let ay = points[i].y - points[i - 1].y
      let al = length(ax, ay)
      let bx = points[i + 1].x - points[i].x
      let by = points[i + 1].y - points[i].y
      let bl = length(bx, by)
      if al > 0.001 and bl > 0.001:
        dx = ax / al + bx / bl
        dy = ay / al + by / bl
        if length(dx, dy) < 0.001:   # sharp reversal: follow outgoing segment
          dx = bx
          dy = by
      elif bl > 0.001:
        dx = bx
        dy = by
      else:
        dx = ax
        dy = ay
    let span = length(dx, dy)
    if span > 0.001:
      lastDir = FPoint(x: dx / span, y: dy / span)
    let nx = -lastDir.y
    let ny = lastDir.x
    let r = radii[i]
    let c = colors[i]
    let edge = transparent(c)
    let p = points[i]
    for (offset, col) in [(r + half, edge), (max(r - half, 0'f32), c),
                          (-max(r - half, 0'f32), c), (-r - half, edge)]:
      mesh.vertices.add(Vertex(position: FPoint(x: p.x + nx * offset, y: p.y + ny * offset),
        color: col))
  for i in 0 ..< points.high:
    for strip in 0 .. 2:
      let a = base + cint(i * 4 + strip)
      let b = base + cint((i + 1) * 4 + strip)
      mesh.indices.add([a, b, a + 1, b, b + 1, a + 1])

proc addSpotlight*(mesh: var Mesh, width, height: float32, center: FPoint,
    radius, feather: float32, color: FColor, cutout: bool) =
  ## Dims the monitor with `color`, leaving a soft-edged circular cutout around `center`
  ## when `cutout` is true. Built as two concentric rings (feather + outer cover) so no
  ## translucent triangles overlap.
  if not cutout:
    let base = cint(mesh.vertices.len)
    mesh.vertices.add([
      Vertex(position: FPoint(x: 0, y: 0), color: color),
      Vertex(position: FPoint(x: width, y: 0), color: color),
      Vertex(position: FPoint(x: width, y: height), color: color),
      Vertex(position: FPoint(x: 0, y: height), color: color)
    ])
    mesh.indices.add([base, base + 1, base + 2, base, base + 2, base + 3])
    return
  let segments = clamp(int(radius * 0.5), 48, 96)
  let soft = min(feather, radius)
  let inner = max(radius - soft / 2, 0'f32)
  let outer = radius + soft / 2
  let maxCorner = max(
    max(length(center.x, center.y), length(width - center.x, center.y)),
    max(length(center.x, height - center.y), length(width - center.x, height - center.y)))
  let far = max(maxCorner * 1.1'f32, outer + 16'f32)
  let clear = transparent(color)
  let base = cint(mesh.vertices.len)
  for i in 0 ..< segments:
    let theta = float32(i) / float32(segments) * 2 * PI
    let (dx, dy) = (cos(theta), sin(theta))
    mesh.vertices.add(Vertex(position: FPoint(x: center.x + dx * inner, y: center.y + dy * inner), color: clear))
    mesh.vertices.add(Vertex(position: FPoint(x: center.x + dx * outer, y: center.y + dy * outer), color: color))
    mesh.vertices.add(Vertex(position: FPoint(x: center.x + dx * far, y: center.y + dy * far), color: color))
  for i in 0 ..< segments:
    let a = base + cint(i * 3)
    let b = base + cint(((i + 1) mod segments) * 3)
    mesh.indices.add([
      a, a + 1, b, a + 1, b + 1, b,
      a + 1, a + 2, b + 1, a + 2, b + 2, b + 1
    ])

proc addFill*(mesh: var Mesh, path: openArray[FPoint], color: FColor) =
  ## Fan from the centre: every fillable shape is convex. The outline is closed, so the
  ## last point repeats the first and closes the fan.
  var center: FPoint
  for p in path:
    center.x += p.x / float32(path.len)
    center.y += p.y / float32(path.len)
  let base = cint(mesh.vertices.len)
  let edge = transparent(color)
  mesh.vertices.add(Vertex(position: center, color: color))
  for p in path:
    # Each point pushed one pixel away from the centre gives the fading edge.
    let dx = p.x - center.x
    let dy = p.y - center.y
    let reach = max(length(dx, dy), 0.001)
    let push = mesh.fringe / reach
    mesh.vertices.add(Vertex(position: p, color: color))
    mesh.vertices.add(Vertex(position: FPoint(x: p.x + dx * push, y: p.y + dy * push), color: edge))
  for i in 0 ..< path.high:
    let a = base + 1 + cint(i * 2)
    let b = a + 2
    mesh.indices.add([base, a, b, a, a + 1, b, a + 1, b + 1, b])

proc addShape(mesh: var Mesh, item: Item) =
  let color = item.shown(mesh.background)
  case item.kind
  of Text:
    return   # textures, drawn by the caller
  of Marker:   # the disc; its number is text
    let a = item.points[0]
    let b = item.points[1]
    mesh.addDisc(FPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), (b.x - a.x) / 2, color)
    return
  else:
    discard
  if item.kind == Highlighter:
    mesh.addSegment(item.points[0], item.points[1], item.width / 2, color)
    return
  for path in item.outline():
    if item.filled:
      mesh.addFill(path, color)
    mesh.addPath(path, item.width, color)

proc activeShape(scene: Scene): bool =
  scene.drawing and scene.items[^1].kind != Pen

proc update*(mesh: var Mesh, scene: Scene) =
  ## Brings the mesh up to date with the scene, tessellating only what it has not seen.
  if mesh.revision != scene.revision:
    mesh.clear()
    mesh.revision = scene.revision
    mesh.item = 0
    mesh.point = 0
  let count = scene.items.len - ord(scene.activeShape)
  while mesh.item < count:
    template item: untyped = scene.items[mesh.item]
    if item.kind == Pen:
      mesh.addPath(item.points, item.width, item.shown(mesh.background), mesh.point, item.pressure)
      mesh.point = item.points.len
      if scene.drawing and mesh.item == scene.items.high:
        break   # this pen stroke is still growing
    else:
      mesh.addShape(item)
      if item.kind in Placed:
        mesh.labels.add((mesh.item, mesh.indices.len))
    inc mesh.item
    mesh.point = 0

proc draw*(renderer: Renderer, mesh: Mesh) =
  ## Overlapping triangles of a translucent colour would double up, so only the highlighter
  ## (one quad per item) is translucent.
  if mesh.indices.len > 0:
    discard renderer.renderGeometry(nil, mesh.vertices, mesh.indices)

proc drawActiveShape*(renderer: Renderer, cached: Mesh, scene: Scene) =
  ## The shape being dragged, which the cached mesh leaves out until it is finished.
  if scene.activeShape:
    var mesh = Mesh(pixel: cached.pixel, background: cached.background)
    mesh.addShape(scene.items[^1])
    renderer.draw(mesh)

proc drawScene*(renderer: Renderer, mesh: Mesh, scene: Scene, drawLabel: proc(index: int)) =
  ## Preserve item order by splitting geometry only at text and marker textures.
  var first = 0
  template drawUntil(stop: int) =
    if stop > first:
      discard renderer.renderGeometry(nil, mesh.vertices, mesh.indices.toOpenArray(first, stop - 1))
      first = stop
  for label in mesh.labels:
    drawUntil(label.stop)
    drawLabel(label.index)
  drawUntil(mesh.indices.len)
  renderer.drawActiveShape(mesh, scene)
  if scene.editingText: drawLabel(scene.items.high)

proc drawRing*(renderer: Renderer, center: FPoint, radius: float32, thickness: float32, color: FColor) =
  ## Hollow circle used for the cursor preview.
  var vertices: seq[Vertex]
  var indices: seq[cint]
  let segments = circleSegments(radius + thickness)
  let inner = max(0'f32, radius - thickness / 2)
  let outer = radius + thickness / 2
  for i in 0 ..< segments:
    let angle = float32(i) / float32(segments) * 2 * PI
    vertices.add(Vertex(position: FPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner), color: color))
    vertices.add(Vertex(position: FPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer), color: color))
  for i in 0 ..< segments:
    let a = cint(i * 2)
    let b = cint(((i + 1) mod segments) * 2)
    indices.add([a, a + 1, b, a + 1, b + 1, b])
  discard renderer.renderGeometry(nil, vertices, indices)
