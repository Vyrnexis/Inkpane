# Package

version       = "0.3.0"
author        = "Vyrnexis"
description   = "Draw on your screen through a transparent Wayland overlay"
license       = "GPL-3.0-or-later"
srcDir        = "src"
binDir        = "bin"
bin           = @["inkpane", "inkpane_mcp"]


# Dependencies

requires "nim >= 2.2.0"
# Pinned to the commit packaging/aur/PKGBUILD builds with.
requires "https://github.com/nim-lang/sdl3#533d22196dab2ea637ea0131171ed3f8db61fe90"

task Release, "Build small, stripped binaries into ./bin":
  mkDir("bin")
  # -Os + link-time optimisation + strip: about half the size of plain -d:release.
  # Drawing runs on the GPU, so optimising for size costs nothing noticeable.
  const flags = "nim c -d:release --opt:size -d:lto -d:strip "
  exec flags & "--out:bin/inkpane src/inkpane.nim"
  exec flags & "--out:bin/inkpane-mcp src/inkpane_mcp.nim"

task Debug, "Build debug binaries into ./bin":
  mkDir("bin")
  exec "nim c --out:bin/inkpane src/inkpane.nim"
  exec "nim c --out:bin/inkpane-mcp src/inkpane_mcp.nim"

task Protocols, "Regenerate the Wayland protocol code with wayland-scanner":
  const dir = "src/inkpane/wayland/"
  # xdg-shell is only needed for its interface table (layer-shell refers to xdg_popup).
  for name in ["wlr-layer-shell-unstable-v1", "xdg-shell"]:
    exec "wayland-scanner private-code " & dir & "protocols/" & name & ".xml " &
      dir & "generated/" & name & "-protocol.c"
  exec "wayland-scanner client-header " & dir & "protocols/wlr-layer-shell-unstable-v1.xml " &
    dir & "generated/wlr-layer-shell-unstable-v1-client-protocol.h"

task test, "Run the unit and MCP smoke tests":
  mkDir("bin")
  # test_mcp talks to the real inkpane-mcp over stdio (nothing it runs needs D-Bus).
  if not fileExists("bin/inkpane-mcp"):
    exec "nim c --out:bin/inkpane-mcp src/inkpane_mcp.nim"
  for file in listFiles("tests"):
    if file.split('/')[^1].startsWith("test_") and file.endsWith(".nim"):
      exec "nim c -r --path:src --hints:off --outdir:nimcache/tests " & file
