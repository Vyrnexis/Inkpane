import std/[assertions, strutils]
import sdl3
import ../src/inkpane/draw/toolbar
import ../src/inkpane/tour

block responsive_layout:
  var bar: Toolbar
  let palette = newSeq[FColor](8)
  let presets = [2'f32, 6, 14]
  for mode in ["auto", "compact", "vertical"]:
    for screen in [FPoint(x: 1920, y: 1080), FPoint(x: 800, y: 1000),
                   FPoint(x: 320, y: 480), FPoint(x: 640, y: 360)]:
      for place in [FPoint(), FPoint(x: -3000, y: 3000), FPoint(x: 3000, y: -3000)]:
        bar.update(screen, place, 1, ToolbarState(), palette, presets, mode)
        let b = bar.bounds
        doAssert b.x >= 0 and b.y >= 0
        doAssert b.x + b.w <= screen.x and b.y + b.h <= screen.y
        doAssert bar.buttons.len == 26
        for i, button in bar.buttons:
          var point = button.tooltipAnchor
          point.y -= 1
          doAssert point in b
          doAssert bar.hit(point) == i
        bar.update(screen, bar.offset, 1, ToolbarState(), palette, presets, mode)
        doAssert bar.bounds == b

block tour_clickthrough:
  var t: Tour
  var view: TourView
  t.begin(view)
  t.skip(5, view)
  doAssert not t.update(view)
  view.passthrough = true
  doAssert t.update(view)
  doAssert "return" in t.hint
  doAssert not t.update(view)
  view.passthrough = false
  doAssert t.update(view)
  doAssert "Ctrl+S" in t.hint
  inc view.screenshots
  doAssert t.update(view)
  doAssert not t.active
