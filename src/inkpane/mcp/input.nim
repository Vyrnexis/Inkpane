import std/[json, os, sequtils, strutils, unicode]
import ../desktop/[dbus, glib, remote]
import ../spawn
import client, permissions

############################
# Clicking and typing (only when the user allowed it)
############################

var session: RemoteSession   # started on the first click or key, kept for the session

proc inputActive*(): bool =
  ## While the portal is active, check for permission changes even when idle.
  session != nil

proc resetSession*() =
  ## Release the portal session before losing the handle.
  if not session.isNil:
    session.close()
    session = nil

var
  stopped, subscribed: bool
  sessionPermissions: Permissions
  sessionDisplays: seq[Monitor]

proc onStop(conn: GDBusConnection, sender, path, iface, signal: cstring,
    params: GVariant, data: pointer) {.cdecl.} =
  stopped = true

proc revokeIfNeeded*() =
  ## Drop portal access on a tray stop or permission change.
  if session != nil and (stopped or permissions() != sessionPermissions):
    resetSession()

proc checkInput() =
  dbus.pump()
  revokeIfNeeded()
  if session == nil:
    raise newException(ToolError, "Input control stopped. Ask the user to restart the MCP session.")

proc ensureSession(keys = false) =
  if not subscribed:
    subscribe(Service, Service, "InputStopped", ObjectPath, "", onStop)
    subscribed = true
  dbus.pump()
  revokeIfNeeded()
  let p = permissions()
  if stopped or not (if keys: p.keyboard else: p.pointerInput):
    raise newException(ToolError, "Input control is disabled. Ask the user to do this step.")
  let displays = monitors()
  if session != nil and displays != sessionDisplays:
    resetSession()
    raise newException(ToolError, "Monitor layout changed. Check the new screen before retrying.")
  if session.isNil:
    sessionPermissions = p
    sessionDisplays = displays
    session = remote.start(p.pointerInput, p.keyboard)
    checkInput()
    monitorCache.setLen(0)
    if monitors() != displays:
      resetSession()
      raise newException(ToolError, "Monitor layout changed during approval. Check the new screen.")

proc checkReachable(index: int, x, y: float, keys = false) =
  ## A click must reach the app: not draw on Inkpane's overlay, not press its toolbar.
  ## Keys (`keys`, no point) must not reach Inkpane, which holds the keyboard while
  ## drawing: there a letter picks a tool, C clears and Esc closes.
  let status = call("Status2")
  var open, through: cint
  var bars, guides: GVariant
  g_variant_get(status, "(bb@a(iiii)@a(iiii))", addr open, addr through, addr bars, addr guides)
  g_variant_unref(status)
  defer: g_variant_unref(bars)
  defer: g_variant_unref(guides)
  if open != 0 and through == 0:
    raise newException(ToolError, "Inkpane is in drawing mode (or showing a board), so " &
      (if keys: "keys would go to Inkpane, not the app" else: "a click would draw") &
      ". Ask the user to switch to click-through (1 or V), or call clear and close if " &
      "your marks are no longer needed.")
  if keys or open == 0: return
  for rects in [bars, guides]:
    if index >= int(g_variant_n_children(rects)):
      raise newException(ToolError, "Cannot identify the overlay for this monitor.")
    let rect = g_variant_get_child_value(rects, csize_t(index))
    var bx, by, bw, bh: int32
    g_variant_get(rect, "(iiii)", addr bx, addr by, addr bw, addr bh)
    g_variant_unref(rect)
    if x >= float(bx) and x < float(bx + bw) and y >= float(by) and y < float(by + bh):
      raise newException(ToolError, "That spot is under Inkpane's toolbar or guide card.")

proc pointAt(args: JsonNode): (int, CastStream, float, float) =
  ## The monitor's stream and the point on it in logical px, after the checks.
  let (index, m) = pick(args)
  let (x, y) = (number(args, "x", -1) / m.scale, number(args, "y", -1) / m.scale)
  if x < 0 or y < 0 or x >= float(m.w) or y >= float(m.h):
    raise newException(ToolError, "x and y must be inside the screenshot")
  checkReachable(index, x, y)
  ensureSession()
  checkReachable(index, x, y)
  if sessionDisplays.countIt(it.x == m.x and it.y == m.y) != 1:
    raise newException(ToolError, "Multiple monitors at that position.")
  let stream = session.streams.streamFor(m.x, m.y)
  checkInput()
  # Stream sizes can differ from the monitor's logical size; scale into them.
  let sx = float(stream.w) / float(m.w)
  let sy = float(stream.h) / float(m.h)
  (index, stream, x * sx, y * sy)

proc clickTool*(args: JsonNode): JsonNode =
  ## Move and click on a positively identified shared display.
  let which = text(args, "button", "left")
  var code = 0'i32
  for (name, c) in ButtonCodes:
    if name == which: code = c
  if code == 0:
    raise newException(ToolError, "button must be left, right or middle")
  let clicks = if flag(args, "double"): 2 else: 1
  let (index, stream, x, y) = pointAt(args)
  session.moveTo(stream, x, y)
  for _ in 1 .. clicks:
    checkInput()
    session.button(code, true)
    session.button(code, false)
  reply("Clicked " & which & " at " & $int(number(args, "x", 0)) & ", " &
    $int(number(args, "y", 0)) & " on monitor " & $index & ". Take a screenshot to see what it did.")

proc scrollTool*(args: JsonNode): JsonNode =
  ## Scroll at a checked location in the selected stream.
  let steps = args{"amount"}.getInt(0)
  if steps == 0 or steps notin -30 .. 30:
    raise newException(ToolError, "amount must be -30 .. 30 notches, not 0")
  let (_, stream, x, y) = pointAt(args)
  session.moveTo(stream, x, y)
  checkInput()
  session.scroll(steps)
  reply("Scrolled " & $steps & " notches.")

proc pressCodes(codes: openArray[int]) =
  ## A key combination as physical keys, paced: modifiers first, released in reverse.
  checkInput()
  var down = 0
  try:
    for code in codes:
      dbus.pump()
      if stopped or permissions() != sessionPermissions:
        raise newException(ToolError, "Input permission revoked.")
      session.keycode(code, true)
      inc down
      sleep(15)
  finally:
    for i in countdown(down - 1, 0):
      try: session.keycode(codes[i], false)
      except DBusError: discard
      sleep(15)
    revokeIfNeeded()

proc wlCopy(text: string): bool =
  run(["wl-copy", "--type", "text/plain"], text).code == 0

proc pasteText(s, keys: string): bool =
  ## Types by pasting: KWin's keysym input applies Shift a key late ("3:45" became
  ## "3;$%"), and which keys need Shift depends on the layout anyway. The user's text
  ## clipboard is put back afterwards.
  if findExe("wl-copy").len == 0 or findExe("wl-paste").len == 0:
    return false
  let (typesCode, types) = run(["wl-paste", "--list-types"], output = true)
  # No reliable way to restore arbitrary MIME data or tell an empty selection from
  # a clipboard error. Use portal typing if the previous content cannot be restored.
  if typesCode != 0 or types.strip.len == 0: return false
  for mime in types.strip.splitLines:
    if mime notin ["text/plain", "text/plain;charset=utf-8", "UTF8_STRING", "TEXT", "STRING"]:
      return false
  let (savedCode, saved) = run(["wl-paste", "--no-newline", "--type", "text/plain"], output = true)
  if savedCode != 0: return false
  if not wlCopy(s):
    return false
  try:
    sleep(80)
    pressCodes(keys.split('+').mapIt(evdevCode(it.strip)))
    sleep(300)   # let the app read the clipboard before it changes back
  finally:
    if not wlCopy(saved): raise newException(ToolError, "Could not restore clipboard.")
  true

proc safeToTypeDirectly*(s: string): bool =
  ## Control characters can submit forms and shifted symbols depend on the layout.
  s.allCharsInSet(Letters + Digits + {' '})

proc typeText*(args: JsonNode): JsonNode =
  ## Paste restorable text or fall back to portal typing.
  let s = text(args, "text")
  if s.len == 0 or s.runeLen > 2000:
    raise newException(ToolError, "text must be 1 to 2000 characters")
  # Paste shortcuts differ: Shift+Insert works in most apps, terminals want Ctrl+Shift+V.
  let keys = text(args, "paste_keys", "shift+insert")
  if keys notin ["shift+insert", "ctrl+v", "ctrl+shift+v"]:
    raise newException(ToolError, "paste_keys must be shift+insert, ctrl+v or ctrl+shift+v")
  checkReachable(0, 0, 0, keys = true)
  ensureSession(keys = true)
  checkReachable(0, 0, 0, keys = true)
  if pasteText(s, keys):
    return reply("Pasted " & $s.runeLen & " characters with " & keys & ". Check the " &
      "screenshot; if nothing appeared, try other paste_keys.")
  if not safeToTypeDirectly(s):
    raise newException(ToolError, "Cannot safely paste this text. Copy plain text first and install wl-clipboard.")
  for rune in s.runes:   # no wl-clipboard: key by key, fine for letters, digits and spaces
    checkInput()
    session.typeRune(rune)
  reply("Typed " & $s.runeLen & " characters into the focused field, key by key. Check the screenshot.")

proc pressKeys*(args: JsonNode): JsonNode =
  ## "ctrl+s", "enter", "alt+f4" …: modifiers held while the last key is pressed, sent as
  ## physical keys (KWin's keysym input applies modifiers a key late).
  let combo = text(args, "keys")
  let parts = combo.split('+').mapIt(it.strip)
  if parts.len == 0 or parts.anyIt(it.len == 0):
    raise newException(ToolError, "keys must look like ctrl+s or enter")
  var codes: seq[int]
  for part in parts:
    let code = evdevCode(part)
    if code < 0:
      raise newException(ToolError, "unknown key " & part & " (use names like ctrl, shift, " &
        "alt, enter, tab, esc, up, f5, or a single letter or digit)")
    codes.add(code)
  checkReachable(0, 0, 0, keys = true)
  ensureSession(keys = true)
  checkReachable(0, 0, 0, keys = true)
  pressCodes(codes)
  reply("Pressed " & combo & ".")
