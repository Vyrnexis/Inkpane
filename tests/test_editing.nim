import std/[assertions, random, strutils]
import sdl3
import ../src/inkpane/draw/[scene, render]

const ink = FColor(r: 1, a: 1)
proc p(x: int, y = 0): FPoint = FPoint(x: x.float32, y: y.float32)

block swipe:
  var s: Scene
  for x in [10, 40, 70, 100]:
    s.addMarker(p(x), 5, ink)
  let before = s.items
  s.beginErase()
  doAssert s.eraseAt(p(40))
  doAssert s.eraseAlong(p(40), p(100))
  doAssert not s.undo()
  s.endErase()
  doAssert s.items.len == 1
  doAssert s.undo() and s.items == before
  doAssert s.redo() and s.items.len == 1
  s.beginErase()
  doAssert s.eraseAt(p(10))
  s.endErase()
  doAssert s.undo() and s.items.len == 1

block clients:
  var s: Scene
  for owner in ["a", "b"]:
    s.addMarker(p(2), 3, ink, 1, owner = owner)
    s.addItem(aiItem(Line, @[p(0), p(1)], ink, 4, 1, owner = owner))
  doAssert s.undo() and s.items.len == 2
  doAssert s.newestAiGroup("b") == 0
  doAssert s.redo() and s.items.len == 4
  doAssert s.clearAi(owner = "a") and s.items.len == 2
  doAssert s.newestAiGroup("b") == 1 and s.newestAiGroup("a") == 0
  doAssert s.undo() and s.items.len == 4

block textEdit:
  var s: Scene
  s.begin(Text, p(0), ink, 12)
  s.typeText("aé")
  s.finish(p(0))
  s.addMarker(p(0), 5, ink)
  let before = s.items
  doAssert s.hitTest(p(0)) == 1 and s.hitTest(p(100)) == -1
  s.editText(0)
  s.deleteLast()
  s.typeText("b")
  s.finish(p(0))
  doAssert s.items[0].text == "ab" and s.items[1] == before[1]
  doAssert s.undo() and s.items == before
  s.editText(0)
  s.deleteLast()
  s.cancel()
  doAssert s.items == before and s.redo()
  s.editText(0)
  s.deleteLast()
  s.deleteLast()
  s.finish(p(0))
  doAssert s.items.len == 1 and s.undo() and s.items[0].text == "ab"

block moving:
  var s: Scene
  s.addMarker(p(10), 3, ink)
  let before = s.items
  s.beginMove(0, p(9))
  s.moveItem(p(19))
  s.moveItem(p(29))
  doAssert not s.undo()
  s.finishMove()
  doAssert s.items[0].points[0].x == 27
  doAssert s.undo() and s.items == before
  s.beginMove(0, p(0))
  s.moveItem(p(5))
  s.cancelMove()
  doAssert s.items == before and s.redo()

block pressureAndOpacity:
  var s: Scene
  s.begin(Highlighter, p(0), ink, 3, opacity = 0.7'f32)
  s.finish(p(50))
  doAssert s.items[0].color.a == 0.7'f32
  s.begin(Pen, p(0), ink, 5)
  var cached: Mesh
  var rng = initRand(1337)
  for i in 1 .. 100:
    discard s.moveTo(p(i * 5, rng.rand(12)), pressure = rng.rand(1.0).float32)
    cached.update(s)
    var rebuilt: Mesh
    rebuilt.update(s)
    doAssert cached == rebuilt
  s.finish(p(600))
  doAssert s.items[1].pressure.len == s.items[1].points.len
  doAssert s.items[1].pressure[0] == 1

block historyBudget:
  var s: Scene
  for i in 1 .. 34:
    s.addItem(aiItem(Text, @[p(i)], ink, 20, i, text = repeat('x', 1024 * 1024)))
  var count = 0
  while s.undo(): inc count
  doAssert count in 30 .. 31
  while s.redo(): dec count
  doAssert count == 0 and s.items.len == 34

block randomizedHistory:
  var rng = initRand(42)
  var s: Scene
  var states: seq[seq[Item]] = @[@[]]
  var index = 0
  var cached: Mesh
  for i in 1 .. 500:
    let op = rng.rand(6)
    if op == 0:
      doAssert s.undo() == (index > 0)
      if index > 0: dec index
    elif op == 1:
      doAssert s.redo() == (index < states.high)
      if index < states.high: inc index
    else:
      if s.items.len == 0 or op >= 5:
        s.addMarker(p(i), 5, ink)
      elif op == 2:
        s.clear()
      elif op == 3:
        s.removeAt(rng.rand(s.items.high))
      else:
        s.beginMove(rng.rand(s.items.high), p(0))
        s.moveItem(p(i))
        s.finishMove()
      inc index
      states.setLen(index)
      states.add(s.items)
    doAssert s.items == states[index]
    cached.update(s)
    var rebuilt: Mesh
    rebuilt.update(s)
    doAssert cached == rebuilt

block layerOrder:
  # A blue placeholder texture must cover earlier ink and be covered by later ink.
  let surface = createSurface(40, 40, PIXELFORMAT_RGBA32)
  doAssert surface != nil
  defer: destroySurface(surface)
  let renderer = createSoftwareRenderer(surface)
  doAssert renderer != nil
  defer: destroyRenderer(renderer)
  var s: Scene
  s.addItem(aiItem(Rectangle, @[p(0), p(40, 40)], ink, 2, 1, filled = true))
  s.addItem(aiItem(Text, @[p(0)], ink, 12, 1, text = "label"))
  s.addItem(aiItem(Rectangle, @[p(20), p(40, 40)], ink, 2, 1, filled = true))
  var mesh: Mesh
  mesh.update(s)
  renderer.drawScene(mesh, s, proc(index: int) =
    doAssert index == 1
    doAssert renderer.setRenderDrawColor(0, 0, 255, 255)
    doAssert renderer.renderFillRect(nil))
  doAssert renderer.renderPresent()
  var r, g, b, a: uint8
  doAssert surface.readSurfacePixel(10, 15, r, g, b, a) and b == 255
  doAssert surface.readSurfacePixel(30, 15, r, g, b, a) and r == 255

block pressureHit:
  var s: Scene
  s.begin(Pen, p(0), ink, 40, pressure = 0.1'f32)
  s.finish(p(100))
  doAssert s.hitTest(p(0, 20)) == -1
  doAssert s.hitTest(p(100, 20)) == 0
