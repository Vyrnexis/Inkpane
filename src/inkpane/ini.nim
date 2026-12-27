## Configuration shared with the SDL-free MCP executable.
import std/[os, strutils]

type Ini* = seq[tuple[section, key, value: string]]
  ## Retain duplicates so permissions can reject ambiguous values.

proc configPath*(): string =
  ## Location of the user's Inkpane configuration.
  getConfigDir() / "inkpane" / "inkpane.conf"

proc parseIni*(text: string): Ini =
  ## Parse exact section and key names, preserving quoted colours and paths.
  var section = ""
  for raw in text.splitLines:
    let line = raw.strip
    if line.len == 0 or line[0] in {'#', ';'}:
      continue
    if line[0] == '[':
      section = if line.endsWith(']'): line[1 ..< line.high].strip else: ""
      continue
    let eq = line.find('=')
    if eq < 1:
      continue
    var value = line[eq + 1 .. ^1].strip
    if value.startsWith('"'):
      let close = value.find('"', 1)
      if close > 0:
        let tail = value[close + 1 .. ^1].strip
        if tail.len == 0 or tail[0] in {'#', ';'}:
          value = value[1 ..< close]
    else:
      for i, c in value:
        if c in {'#', ';'} and i > 0 and value[i - 1] in Whitespace:
          value = value[0 ..< i].strip
          break
    result.add((section, line[0 ..< eq].strip, value))

proc get*(ini: Ini, section, key: string): string =
  ## Last value of a setting, or empty when absent.
  for entry in ini:
    if entry.section == section and entry.key == key:
      result = entry.value
