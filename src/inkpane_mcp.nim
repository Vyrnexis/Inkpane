import std/[json, math, strutils]
import inkpane/desktop/[dbus, glib]
import inkpane/version
import inkpane/mcp/[permissions, client, drawing, input, tools]
from std/posix import read

# inkpane-mcp: an MCP server (newline-delimited JSON-RPC 2.0 on stdio) that lets an AI
# client draw on the user's screen and take screenshots by calling the running Inkpane
# over D-Bus. Only JSON-RPC goes to stdout; diagnostics go to stderr.

const
  GuideTimeoutMs = 610_000     # Inkpane waits up to 10 min for the user's button click
  Versions = ["2024-11-05", "2025-03-26", "2025-06-18"]
  Instructions = """Inkpane draws on the user's real screen. You point; the user clicks (unless they turned on AI clicking, which adds click and typing tools).
Ask the user before your first screenshot in a session, and say when you take one.
Teach one step at a time: take a screenshot, mark one thing (`circle` it, or an arrow, plus a 2-4 word label, or a step marker), explain why in chat, wait for the user, screenshot again to check, then `clear` before the next step.
Keep at most about three marks on screen.
Coordinates are pixels of the latest screenshot of that monitor, origin top-left."""

proc send(message: JsonNode)

# Guide replies are deferred by Inkpane. Keep reading JSON-RPC while the user decides.
const Gio = "libgio-2.0.so.0"
type AsyncReady = proc(source, res, data: pointer) {.cdecl.}
proc g_dbus_connection_call(conn: GDBusConnection, busName, path, iface, meth: cstring,
    parameters: GVariant, replyType: pointer, flags, timeout: cint, cancellable: pointer,
    callback: AsyncReady, data: pointer) {.cdecl, importc, dynlib: Gio.}
proc g_dbus_connection_call_finish(conn: GDBusConnection, res: pointer,
    error: ptr ptr GError): GVariant {.cdecl, importc, dynlib: Gio.}

var guideId: JsonNode

proc guideDone(conn, res, data: pointer) {.cdecl.} =
  var error: ptr GError
  let response = g_dbus_connection_call_finish(conn, res, addr error)
  let id = move(guideId)
  var answer: JsonNode
  if response.isNil:
    answer = reply(takeErrorMessage(error, "Guide request failed"))
    answer["isError"] = %true
  else:
    var rawAction: cstring
    g_variant_get(response, "(&s)", addr rawAction)
    answer = reply("Guide action: " & $rawAction)
    g_variant_unref(response)
  if id != nil:
    try: send(%*{"jsonrpc":"2.0", "id":id, "result":answer})
    except IOError: discard

proc cancelGuide() =
  if guideId != nil:
    try: g_variant_unref(call("CancelGuide", nil, 2000))
    except DBusError: discard

proc guideStep(args: JsonNode): JsonNode =
  if guideId != nil:
    raise newException(ToolError, "A guide step is already active.")
  let body = plain(text(args, "text")).strip()
  if body.len == 0:
    raise newException(ToolError, "text must not be empty")
  var step = 0
  if args.hasKey("step") and args["step"].kind != JNull:
    if args["step"].kind != JInt or args["step"].getInt < 1:
      raise newException(ToolError, "step must be an integer >= 1")
    step = args["step"].getInt
  var total = 0
  if args.hasKey("total") and args["total"].kind != JNull:
    if args["total"].kind != JInt or args["total"].getInt < 1:
      raise newException(ToolError, "total must be an integer >= 1")
    total = args["total"].getInt
  if step > high(cint) or total > high(cint):
    raise newException(ToolError, "Step number out of range")
  let (index, m) = pick(args)
  var meth = "GuideStep"
  var parameters: GVariant
  if args.hasKey("target"):
    let (l, t, r, b) = box(args, "target")
    let (w, h) = m.modelSize
    if not (0 <= l and l < r and r <= float(w) and 0 <= t and t < b and b <= float(h)):
      raise newException(ToolError, "target must fit the monitor")
    meth = "GuideAt"
    parameters = g_variant_new("(isiiiiii)", cint(index), body.cstring, cint(step), cint(total),
      cint(l / m.scale), cint(t / m.scale), cint(ceil((r-l)/m.scale)), cint(ceil((b-t)/m.scale)))
  else:
    parameters = g_variant_new("(isii)", cint(index), body.cstring, cint(step), cint(total))
  g_dbus_connection_call(bus(), Service, ObjectPath, Service, meth.cstring, parameters, nil,
    GDBusCallFlagsNone, GuideTimeoutMs, nil, guideDone, nil)
  nil  # handle() records this request's id before the next GLib iteration

proc callTool(name: string, args: JsonNode): JsonNode =
  try:
    if args.kind != JObject:
      raise newException(ToolError, "arguments must be an object")
    let handler = case name
      of "screen_info": screenInfo
      of "screenshot": screenshot
      of "draw": drawTool
      of "batch": batch
      of "circle": circle
      of "callout": callout
      of "guide_step": guideStep
      of "save_screenshot": saveScreenshot
      of "click": clickTool
      of "scroll": scrollTool
      of "type_text": typeText
      of "press_keys": pressKeys
      of "add_text": addText
      of "add_step_marker": addStepMarker
      of "undo_last": undoLast
      of "clear": clear
      of "set_board": setBoard
      of "close": drawing.close
      else: raise newException(ToolError, "unknown tool " & name)
    if not permissions().allows(name):
      raise newException(ToolError, name & " disabled by [ai] permissions")
    ensureRunning()
    result = handler(args)
    flush()
  except CatchableError as e:
    dropPending()
    if e of DBusError:
      resetSession()
    # Inkpane's own message, without GDBus's "GDBus.Error:org.….Failed: " in front.
    let message = if e.msg.startsWith("GDBus.Error:"): e.msg.split(": ", 1)[^1] else: e.msg
    result = reply(message)
    result["isError"] = %true
  monitorCache.setLen(0)

############################
# JSON-RPC
############################

proc send(message: JsonNode) =
  stdout.writeLine($message)
  stdout.flushFile()

proc fail(id: JsonNode, code: int, message: string) =
  send(%*{"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})

proc handle(request: JsonNode) =
  if request.kind != JObject or not request.hasKey("method") or request["method"].kind != JString:
    fail(if request.kind == JObject and request.hasKey("id"): request["id"] else: newJNull(),
      -32600, "Invalid request")
    return
  if not request.hasKey("id"):
    if request["method"].getStr == "notifications/cancelled" and guideId != nil and
        request{"params", "requestId"} == guideId:
      cancelGuide()
    return   # notifications get no reply
  let id = request["id"]
  let params = if request.hasKey("params"): request["params"] else: newJObject()
  var result: JsonNode
  case request["method"].getStr
  of "initialize":
    var version = "2025-06-18"
    if params.kind == JObject and params.hasKey("protocolVersion") and
        params["protocolVersion"].kind == JString and params["protocolVersion"].getStr in Versions:
      version = params["protocolVersion"].getStr
    result = %*{"protocolVersion": version, "capabilities": {"tools": {}},
      "serverInfo": {"name": "inkpane", "version": AppVersion}, "instructions": Instructions}
  of "ping":
    result = newJObject()
  of "tools/list":
    result = %*{"tools": toolList()}
  of "tools/call":
    if params.kind != JObject or not params.hasKey("name") or params["name"].kind != JString:
      fail(id, -32602, "tools/call needs a tool name")
      return
    result = callTool(params["name"].getStr,
      if params.hasKey("arguments"): params["arguments"] else: newJObject())
    if result == nil:
      guideId = id
      return
  else:
    fail(id, -32601, "Method not found: " & request["method"].getStr)
    return
  send(%*{"jsonrpc": "2.0", "id": id, "result": result})

proc processLine(line: string) =
  if line.strip.len == 0: return
  var request: JsonNode
  try:
    request = parseJson(line)
  except CatchableError:
    fail(newJNull(), -32700, "Parse error")
    return
  try:
    handle(request)
  except CatchableError:
    stderr.writeLine("inkpane-mcp: " & getCurrentExceptionMsg())
    if request.kind == JObject and request.hasKey("id"):
      fail(request["id"], -32603, "Internal error")

proc wake(data: pointer): cint {.cdecl.} = 1

proc stdinReady(fd: cint, condition: cuint, data: pointer): cint {.cdecl.} =
  cast[ptr bool](data)[] = true
  0

proc main() =
  var buf: array[8192, char]
  var line: string
  defer:
    cancelGuide()
    resetSession()
  while true:
    # The source removes itself before dispatch so portal waits cannot reenter stdin.
    var ready = false
    discard g_unix_fd_add(0, GIoIn or GIoHup or GIoErr, stdinReady, addr ready)
    let timer = if inputActive(): g_timeout_add_seconds(1, wake, nil) else: 0.cuint
    while not ready:
      dbus.wait()
      revokeIfNeeded()
    if timer != 0: discard g_source_remove(timer)
    let n = read(0, addr buf[0], buf.len)
    if n <= 0:
      processLine(line)
      break
    for i in 0 ..< n:
      if buf[i] == '\n':
        processLine(line)
        line.setLen(0)
      else:
        line.add(buf[i])

main()
