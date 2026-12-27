import scene

type
  ToolKey* = object
    tool*: Tool
    digit*: int     # number key, by position; -1 for none
    letter*: char

const
  # Excalidraw's layout, in toolbar order. The key handling reads it too.
  ToolOrder* = [
    ToolKey(tool: Rectangle, digit: 2, letter: 'R'), ToolKey(tool: Diamond, digit: 3, letter: 'D'),
    ToolKey(tool: Ellipse, digit: 4, letter: 'O'), ToolKey(tool: Arrow, digit: 5, letter: 'A'),
    ToolKey(tool: Line, digit: 6, letter: 'L'), ToolKey(tool: Pen, digit: 7, letter: 'P'),
    ToolKey(tool: Text, digit: 8, letter: 'T'), ToolKey(tool: Highlighter, digit: 9, letter: 'H'),
    ToolKey(tool: Marker, digit: -1, letter: 'N'), ToolKey(tool: Laser, digit: -1, letter: 'K'),
    ToolKey(tool: Eraser, digit: 0, letter: 'E')]

proc boundKey*(key: ToolKey, shortcuts: array[Tool, char]): ToolKey =
  ## Use the chosen letter, preserving the physical number key.
  result = key
  if shortcuts[key.tool] != '\0':
    result.letter = shortcuts[key.tool]
