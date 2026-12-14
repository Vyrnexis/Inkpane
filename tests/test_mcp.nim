import std/[json, os, osproc, streams, strutils, unittest]

# Talks to bin/inkpane-mcp over stdio. Only calls that never reach D-Bus are made, so
# no running Inkpane (or display) is needed.

const
  root = currentSourcePath().parentDir.parentDir
  binary = root / "bin" / "inkpane-mcp"

if not fileExists(binary):
  createDir(root / "bin")
  let (output, code) = execCmdEx("nim c --out:" & quoteShell(binary) & " " &
    quoteShell(root / "src" / "inkpane_mcp.nim"), workingDir = root)
  doAssert code == 0, "could not build inkpane-mcp:\n" & output

proc rpc(lines: openArray[string]): seq[JsonNode] =
  ## Runs the server on `lines` and returns its replies once stdin closes.
  let p = startProcess(binary, options = {poStdErrToStdout})
  defer: p.close()
  for line in lines:
    p.inputStream.writeLine(line)
  p.inputStream.close()
  for line in p.outputStream.lines:
    if line.strip.len > 0:
      result.add(parseJson(line))
  discard p.waitForExit()

proc request(id: int, meth: string, params = newJObject()): string =
  $(%*{"jsonrpc": "2.0", "id": id, "method": meth, "params": params})

suite "inkpane-mcp":
  test "initialize":
    let r = rpc([request(1, "initialize", %*{"protocolVersion": "2025-03-26",
      "capabilities": {}, "clientInfo": {"name": "test", "version": "0"}})])
    check r.len == 1
    check r[0]["id"].getInt == 1
    check r[0]["result"]["protocolVersion"].getStr == "2025-03-26"
    check r[0]["result"]["serverInfo"]["name"].getStr == "inkpane"
    check r[0]["result"].hasKey("capabilities")

  test "initialize with an unknown version falls back to a supported one":
    let r = rpc([request(1, "initialize", %*{"protocolVersion": "1999-01-01"})])
    check r[0]["result"]["protocolVersion"].getStr == "2025-06-18"

  test "ping":
    let r = rpc([request(7, "ping")])
    check r[0]["id"].getInt == 7
    check r[0]["result"].len == 0

  test "notifications get no reply":
    let r = rpc([$(%*{"jsonrpc": "2.0", "method": "notifications/initialized"}),
      request(2, "ping")])
    check r.len == 1
    check r[0]["id"].getInt == 2

  test "tools/list":
    let r = rpc([request(1, "tools/list")])
    var names: seq[string]
    for tool in r[0]["result"]["tools"]:
      names.add(tool["name"].getStr)
      check tool["inputSchema"]["type"].getStr == "object"
    for expected in ["screenshot", "draw", "batch", "circle", "callout", "undo_last",
                     "clear", "set_board", "close"]:
      check expected in names

  test "invalid JSON is a parse error":
    let r = rpc(["{not json", request(3, "ping")])
    check r.len == 2
    check r[0]["error"]["code"].getInt == -32700
    check r[0]["id"].kind == JNull
    check r[1]["id"].getInt == 3   # and the server carries on

  test "unknown method":
    let r = rpc([request(4, "no/such/method")])
    check r[0]["error"]["code"].getInt == -32601

  test "a request without a method is invalid":
    let r = rpc([$(%*{"jsonrpc": "2.0", "id": 5})])
    check r[0]["error"]["code"].getInt == -32600

  test "tools/call without a name":
    let r = rpc([request(6, "tools/call", %*{"arguments": {}})])
    check r[0]["error"]["code"].getInt == -32602

  test "unknown tool":
    let r = rpc([request(8, "tools/call", %*{"name": "no_such_tool", "arguments": {}})])
    check r[0]["result"]["isError"].getBool
    check "no_such_tool" in r[0]["result"]["content"][0]["text"].getStr
