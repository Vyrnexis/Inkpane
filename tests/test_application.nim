# Exercise the private event handlers without a compositor or a real desktop bus.
const inkpaneUnitTest = true
include ../src/inkpane

block readableFd:
  var fds: array[2, cint]
  doAssert pipe(fds) == 0
  let source = g_unix_fd_add(fds[0], GIoIn, onWaylandReadable, nil)
  doAssert write(fds[1], "x".cstring, 1) == 1
  dbus.pump()
  doAssert g_source_remove(source) != 0
  for fd in fds: discard posix.close(fd)

block transitions:
  var app = App(board: Whiteboard, hideToolbar: true)
  app.handleKey(KeyboardEvent(key: SDLK_V))
  doAssert app.board == Transparent and app.passthrough
  app.setPassthrough(false)
  app.board = Blackboard
  app.press(Button(kind: PassButton))
  doAssert app.board == Transparent and app.passthrough
  app.setPassthrough(false)
  let left = Overlay(pointerInside: true)
  let right = Overlay()
  app.overlays = @[left, right]
  for o in app.overlays: o.scene.addMarker(FPoint(), 10, FColor())
  app.handleKey(KeyboardEvent(key: SDLK_F4))
  doAssert app.hidden and left.scene.items.len == 1
  app.handleKey(KeyboardEvent(key: SDLK_F4))
  doAssert not app.hidden
  app.handleKey(KeyboardEvent(key: SDLK_C, `mod`: Keymod(KMOD_SHIFT)))
  doAssert left.scene.items.len == 0 and right.scene.items.len == 1
  doAssert left.scene.undo()
  left.scene.addMarker(FPoint(), 10, FColor(), 2, owner = "client")
  app.handleKey(KeyboardEvent(key: SDLK_DELETE, `mod`: Keymod(KMOD_CTRL or KMOD_SHIFT)))
  doAssert left.scene.items.len == 1 and left.scene.items[0].aiGroup == 0
  doAssert left.scene.undo() and left.scene.items.len == 2

block failedBatch:
  var app = App(board: Blackboard, overlays: @[Overlay()])
  app.overlays[0].scene.addMarker(FPoint(), 10, FColor())
  let shapes = newBuilder("a(isa(dd)sdbs)")
  let points = newBuilder("a(dd)")
  g_variant_builder_add(points, "(dd)", 0.0, 0.0)
  g_variant_builder_add(points, "(dd)", 10.0, 10.0)
  g_variant_builder_add(shapes, "(is@a(dd)sdbs)", 0'i32, "line".cstring,
    points.finish(), "".cstring, -1.0, 0.cint, "".cstring)
  let request = g_variant_new("(@a(isa(dd)sdbs)ss)", shapes.finish(), "all".cstring, "whiteboard".cstring)
  defer: g_variant_unref(request)
  doAssertRaises(ValueError):
    discard app.answer(CmdApplyBatch, request, "client")
  doAssert app.board == Blackboard and app.overlays[0].scene.items.len == 1
