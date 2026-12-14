import std/unittest

import sdl3

import ../src/inkpane/draw/scene

const red = FColor(r: 1, g: 0, b: 0, a: 1)

proc pt(x, y: float32): FPoint = FPoint(x: x, y: y)

proc drawRect(scene: var Scene, a, b: FPoint) =
  scene.begin(Rectangle, a, red, 4)
  discard scene.moveTo(b)
  scene.finish(b)

suite "toolNamed":
  test "any case":
    check toolNamed("pen") == Pen
    check toolNamed("RECTANGLE") == Rectangle
    check toolNamed("Laser") == Laser
    check toolNamed("eraser") == Eraser
  test "unknown":
    expect ValueError:
      discard toolNamed("brush")

suite "drawing":
  test "a dragged shape is kept":
    var scene: Scene
    scene.drawRect(pt(10, 10), pt(60, 50))
    check scene.items.len == 1
    check not scene.drawing
    check scene.items[0].kind == Rectangle
    check scene.items[0].points == @[pt(10, 10), pt(60, 50)]

  test "begin marks the scene as drawing; moveTo without begin is a no-op":
    var scene: Scene
    check not scene.moveTo(pt(1, 1))
    scene.begin(Line, pt(0, 0), red, 2)
    check scene.drawing
    check scene.moveTo(pt(30, 0))
    scene.finish(pt(30, 0))
    check not scene.drawing

  test "a click without a drag leaves nothing behind":
    var scene: Scene
    scene.begin(Rectangle, pt(5, 5), red, 2)
    scene.finish(pt(5, 5))
    check scene.items.len == 0
    check not scene.undo()

  test "pen keeps its path":
    var scene: Scene
    scene.begin(Pen, pt(0, 0), red, 3)
    for i in 1 .. 10:
      discard scene.moveTo(pt(float32(i * 10), 0))
    scene.finish(pt(100, 0))
    check scene.items.len == 1
    check scene.items[0].points.len > 2
    check scene.items[0].points[^1] == pt(100, 0)

  test "highlighter is wide and translucent":
    var scene: Scene
    scene.begin(Highlighter, pt(0, 0), red, 2)
    check scene.items[0].width >= 16
    check scene.items[0].color.a < 1

  test "cancel drops the item being drawn":
    var scene: Scene
    scene.begin(Rectangle, pt(0, 0), red, 2)
    discard scene.moveTo(pt(20, 20))
    let before = scene.revision
    scene.cancel()
    check scene.items.len == 0
    check not scene.drawing
    check scene.revision == before + 1
    scene.cancel()   # nothing to cancel
    check scene.revision == before + 1

suite "history":
  test "undo and redo":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(40, 40))
    scene.drawRect(pt(100, 100), pt(140, 140))
    check scene.undo()
    check scene.items.len == 1
    check scene.undo()
    check scene.items.len == 0
    check not scene.undo()
    check scene.redo()
    check scene.redo()
    check scene.items.len == 2
    check scene.items[1].points[0] == pt(100, 100)
    check not scene.redo()

  test "a new item drops the redo history":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(40, 40))
    check scene.undo()
    scene.drawRect(pt(0, 0), pt(10, 10))
    check not scene.redo()

  test "undo is refused mid-drag":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(40, 40))
    scene.begin(Line, pt(0, 0), red, 2)
    check not scene.undo()

  test "clear is one undo step":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(40, 40))
    scene.drawRect(pt(100, 100), pt(140, 140))
    scene.clear()
    check scene.items.len == 0
    check scene.undo()
    check scene.items.len == 2
    check scene.redo()
    check scene.items.len == 0

  test "clear on an empty scene records nothing":
    var scene: Scene
    scene.clear()
    check not scene.undo()

suite "stash":
  test "keeps the drawing as one undo step":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(40, 40))
    scene.drawRect(pt(100, 100), pt(140, 140))
    var kept = scene.stash()
    check scene.items.len == 0
    check kept.items.len == 0
    check kept.undo()
    check kept.items.len == 2
    check not kept.undo()

  test "cleared then closed keeps the clear":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(40, 40))
    scene.clear()
    var kept = scene.stash()
    check kept.items.len == 0
    check kept.undo()
    check kept.items.len == 1

  test "an empty scene stashes to nothing":
    var scene: Scene
    var kept = scene.stash()
    check not kept.undo()

  test "stash drops an item still being drawn":
    var scene: Scene
    scene.begin(Rectangle, pt(0, 0), red, 2)
    var kept = scene.stash()
    check scene.items.len == 0
    check not kept.undo()

suite "eraser":
  test "eraseAt removes what is under the pointer; undo restores it":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(100, 100))
    check not scene.eraseAt(pt(50, 50))   # inside an unfilled rectangle
    check scene.eraseAt(pt(0, 50))        # on its edge
    check scene.items.len == 0
    check scene.undo()
    check scene.items.len == 1

  test "eraseAlong catches a thin line between two events":
    var scene: Scene
    scene.begin(Line, pt(50, 0), red, 2)
    discard scene.moveTo(pt(50, 100))
    scene.finish(pt(50, 100))
    check scene.eraseAlong(pt(0, 50), pt(100, 50))
    check scene.items.len == 0

  test "eraseAlong misses distant items":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(10, 10))
    check not scene.eraseAlong(pt(200, 200), pt(300, 200))
    check scene.items.len == 1

suite "markers":
  test "numbered from 1":
    var scene: Scene
    scene.addMarker(pt(20, 20), 10, red)
    scene.addMarker(pt(60, 20), 10, red)
    check scene.items[0].text == "1"
    check scene.items[1].text == "2"

  test "undoing the last marker frees its number":
    var scene: Scene
    scene.addMarker(pt(20, 20), 10, red)
    scene.addMarker(pt(60, 20), 10, red)
    check scene.undo()
    scene.addMarker(pt(100, 20), 10, red)
    check scene.items[1].text == "2"

  test "erasing a middle marker never duplicates a number":
    var scene: Scene
    for i in 0 ..< 3:
      scene.addMarker(pt(float32(20 + i * 100), 20), 10, red)
    check scene.eraseAt(pt(120, 20 - 10))   # the box edge of marker 2
    check scene.items.len == 2
    scene.addMarker(pt(400, 20), 10, red)
    check scene.items[^1].text == "4"

  test "explicit number":
    var scene: Scene
    scene.addMarker(pt(20, 20), 10, red, number = 3)
    check scene.items[0].text == "3"

suite "AI items":
  test "aiItem builds shapes by kind":
    let rect = aiItem(Rectangle, @[pt(0, 0), pt(10, 10)], red, 4, 1, filled = true)
    check rect.filled
    check rect.aiGroup == 1
    let line = aiItem(Line, @[pt(0, 0), pt(10, 10)], red, 4, 1, filled = true)
    check not line.filled
    let text = aiItem(Text, @[pt(5, 6)], red, 4, 2, text = "hi")
    check text.points == @[pt(5, 6), pt(5, 6)]
    check text.text == "hi"

  test "addItem is an undo step":
    var scene: Scene
    scene.addItem(aiItem(Rectangle, @[pt(0, 0), pt(10, 10)], red, 4, 1))
    check scene.items.len == 1
    check scene.undo()
    check scene.items.len == 0
    check scene.redo()
    check scene.items.len == 1

  test "addItem while the user is mid-drag goes before their item":
    var scene: Scene
    scene.begin(Rectangle, pt(0, 0), red, 2)
    discard scene.moveTo(pt(30, 30))
    let before = scene.revision
    scene.addItem(aiItem(Rectangle, @[pt(50, 50), pt(80, 80)], red, 4, 1))
    check scene.drawing
    check scene.items.len == 2
    check scene.items[0].aiGroup == 1
    check scene.items[1].aiGroup == 0
    check scene.revision == before + 1
    scene.finish(pt(30, 30))
    check scene.items.len == 2
    check scene.items[1].points[1] == pt(30, 30)
    check scene.undo()   # the user's item
    check scene.items.len == 1
    check scene.items[0].aiGroup == 1

  test "newestAiGroup":
    var scene: Scene
    check scene.newestAiGroup == 0
    scene.addItem(aiItem(Rectangle, @[pt(0, 0), pt(10, 10)], red, 4, 1))
    scene.addItem(aiItem(Rectangle, @[pt(0, 0), pt(10, 10)], red, 4, 2))
    check scene.newestAiGroup == 2
    check scene.undo()
    check scene.newestAiGroup == 1

  test "clearAi keeps the user's drawing":
    var scene: Scene
    scene.drawRect(pt(0, 0), pt(40, 40))
    scene.addItem(aiItem(Rectangle, @[pt(0, 0), pt(10, 10)], red, 4, 1))
    scene.addItem(aiItem(Rectangle, @[pt(0, 0), pt(10, 10)], red, 4, 2))
    check scene.clearAi(2)
    check scene.items.len == 2
    check scene.clearAi()
    check scene.items.len == 1
    check scene.items[0].aiGroup == 0
    check not scene.clearAi()
    check scene.undo()   # the AI items come back one at a time
    check scene.items.len == 2
