import std/[assertions, tempfiles, os]
import sdl3
import ../src/inkpane/capture

block selected_monitor:
  let bounds = Rect(x: -100, y: 30, w: 100, h: 100)
  doAssert clippedRegion(bounds, Rect()) == Rect(w: 100, h: 100)
  doAssert clippedRegion(bounds, Rect(x: 90, y: 10, w: 30, h: 20)) ==
    Rect(x: 90, y: 10, w: 10, h: 20)
  doAssert clippedRegion(bounds, Rect(x: -10, y: -10, w: 20, h: 20)) ==
    Rect(w: 10, h: 10)
  doAssert clippedRegion(bounds, Rect(x: 100, w: 1, h: 1)) == Rect()
  doAssert clippedRegion(bounds, Rect(x: 1, w: high(cint), h: high(cint))) ==
    Rect(x: 1, w: 99, h: 100)
  doAssert clippedRegion(bounds, Rect(x: high(cint), w: high(cint), h: 1)) == Rect()
  doAssert clippedRegion(bounds, Rect(w: 1)) == Rect()

if pngAvailable():
  block two_monitors:
    let (file, path) = createTempFile("inkpane-test-", ".png")
    file.close()
    defer: removeFile(path)
    let image = createSurface(400, 200, PIXELFORMAT_RGBA32)
    doAssert image != nil
    defer: destroySurface(image)
    var blue = Rect(x: 200, w: 200, h: 200)
    doAssert image.fillSurfaceRect(nil, image.mapSurfaceRGB(255, 0, 0))
    doAssert image.fillSurfaceRect(blue.addr, image.mapSurfaceRGB(0, 0, 255))
    doAssert image.save(path)
    # A portal composing the whole desktop at its highest scale.
    let desktop = [Monitor(bounds: Rect(x: -100, w: 100, h: 100), scale: 2),
                   Monitor(bounds: Rect(w: 100, h: 100), scale: 1)]
    for i in 0 .. 1:
      let area = Rect(x: (if i == 0: 90 else: -20), y: 10, w: 30, h: 20)
      let clipped = crop(path, desktop, i, area)
      doAssert clipped != nil
      defer: destroySurface(clipped)
      doAssert clipped.w == 20 and clipped.h == 40
      for x in 0 ..< clipped.w:
        var r, g, b, a: uint8
        doAssert clipped.readSurfacePixel(x, 0, r, g, b, a)
        if i == 0: doAssert r == 255 and b == 0
        else: doAssert r == 0 and b == 255

    let packed = createSurface(300, 200, PIXELFORMAT_RGBA32)
    doAssert packed != nil
    defer: destroySurface(packed)
    doAssert packed.fillSurfaceRect(nil, packed.mapSurfaceRGB(255, 0, 0))
    doAssert packed.fillSurfaceRect(blue.addr, packed.mapSurfaceRGB(0, 0, 255))
    doAssert packed.save(path)
    let right = crop(path, [desktop[1], desktop[0]], 0, Rect())
    doAssert right != nil
    defer: destroySurface(right)
    doAssert right.w == 100 and right.h == 100
    var r, g, b, a: uint8
    doAssert right.readSurfacePixel(0, 0, r, g, b, a)
    doAssert r == 0 and b == 255
