import std/assertions
import inkpane/[ini, mcp/permissions]
import inkpane/desktop/[remote, portal]

block permissions:
  let defaults = permissions(parseIni(""))
  doAssert defaults.allows("draw") and defaults.allows("screenshot")
  doAssert not defaults.allows("press_keys")
  for text in ["clicking_backup = yes", "clicking = yes\nclicking = no",
               "clicking = no\nclicking = yes", "clicking = yes?", "clicking = \"yes"]:
    let p = permissions(parseIni("[ai]\n" & text))
    doAssert not p.allows("click")
    doAssert not p.allows("type_text")
  let p = permissions(parseIni("[ai]\nclicking = yes # enabled\nkeyboard = no\n" &
    "drawing = no\nsave_screenshots = no"))
  doAssert p.allows("scroll") and not p.allows("press_keys")
  doAssert not p.allows("batch") and not p.allows("guide_step")
  doAssert p.allows("screenshot") and not p.allows("save_screenshot")
  let q = permissions(parseIni("[ai]\nscreenshots = no\nsave_screenshots = yes"))
  doAssert not q.allows("save_screenshot")

block matching:
  let a = CastStream(node: 1, positioned: true, x: -900, w: 900, h: 600)
  let b = CastStream(node: 2, positioned: true, w: 1600, h: 900)
  doAssert [b,a].streamFor(-900,0).node == 1
  doAssertRaises(PortalError): discard [a].streamFor(0,0)
  doAssertRaises(PortalError): discard [b,b].streamFor(0,0)
  doAssertRaises(PortalError): discard [CastStream(w: 100, h: 80)].streamFor(0,0)
  doAssertRaises(PortalError): discard [CastStream(positioned: true)].streamFor(0,0)

from inkpane/mcp/input import safeToTypeDirectly
block typingFallback:
  doAssert safeToTypeDirectly("Hello 123")
  for unsafe in ["submit\n", "tab\t", "3:45", "ü"]:
    doAssert not safeToTypeDirectly(unsafe)
