# Run only on an isolated virtual Wayland display with a synthetic PNG.
const inkpaneUnitTest = true
include ../src/inkpane

when not defined(inkpaneTest):
  {.error: "Requires -d:inkpaneTest".}

doAssert getEnv("WAYLAND_DISPLAY") == "ink-testing"
doAssert fileExists(getEnv("INKPANE_TEST_SCREENSHOT"))
doAssert init(INIT_VIDEO)
let settings = loadSettings()
setFontLookup(proc (): string = settings.findFont())
var state = App(settings: settings, color: settings.palette[0], width: 6)
state.showOverlays()
doAssert state.drawing
let screen = state.overlays[0]
screen.pointerInside = true
screen.pointer = FPoint(x: 100, y: 130)
screen.scene.addMarker(screen.pointer, 15, state.color)
state.handleKey(KeyboardEvent(key: SDLK_F2))
doAssert screen.frozen != nil
state.handleKey(KeyboardEvent(key: SDLK_F3))
doAssert state.magnify
state.redraw(screen)
state.handleKey(KeyboardEvent(key: SDLK_V))
doAssert screen.frozen == nil and not state.magnify and state.passthrough
state.runCommand(CmdToggle)
doAssert not state.passthrough
state.handleKey(KeyboardEvent(key: SDLK_F4))
state.redraw(screen)
state.handleKey(KeyboardEvent(key: SDLK_F4))
state.redraw(screen)
state.hideOverlays()
state.showOverlays()
doAssert state.overlays[0].scene.undo()
doAssert state.overlays[0].scene.items.len == 1
state.hideOverlays()
sdl3.quit()
