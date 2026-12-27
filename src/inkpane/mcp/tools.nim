import std/[json, sequtils]
from drawing import BatchLimit
import permissions

############################
# Tool Schemas
############################

proc schema(description: string, properties: JsonNode, required: seq[string] = @[]): JsonNode =
  %*{"type": "object", "description": description, "properties": properties,
     "required": required}

let monitorProp = %*{"type": "integer", "minimum": 0,
  "description": "Monitor index from screen_info. Default 0."}
let colorProp = %*{"type": "string",
  "description": "red (default), orange, yellow, green, blue, purple, white, black, or #rrggbb."}

proc tool(name, description: string, inputSchema: JsonNode): JsonNode =
  %*{"name": name, "description": description, "inputSchema": inputSchema}

proc inputTools(): JsonNode =
  ## Offered only when the user turned AI clicking on.
  let xy = %*{"type": "number"}
  let caution = " Only when the user asked you to do the steps. Never confirm anything " &
    "that deletes, pays, sends or installs without asking them first, and never type " &
    "passwords. Take a screenshot after each action to see what happened."
  %*[
    tool("click", "Click at x, y (pixels of the latest screenshot of that monitor)." & caution,
      schema("", %*{"x": xy, "y": xy,
        "button": {"type": "string", "enum": ["left", "right", "middle"]},
        "double": {"type": "boolean"}, "monitor": monitorProp}, @["x", "y"])),
    tool("scroll", "Scroll the mouse wheel at x, y: amount in notches, positive down." & caution,
      schema("", %*{"x": xy, "y": xy, "amount": {"type": "integer"}, "monitor": monitorProp},
        @["x", "y", "amount"])),
    tool("type_text", "Type text into the focused field (click it first). It is pasted " &
      "through the clipboard (the user's clipboard text is put back), with Shift+Insert by " &
      "default; in a terminal use ctrl+shift+v. If the text doesn't appear, try other " &
      "paste_keys." & caution,
      schema("", %*{"text": {"type": "string"},
        "paste_keys": {"type": "string", "enum": ["shift+insert", "ctrl+v", "ctrl+shift+v"]}},
        @["text"])),
    tool("press_keys", "Press a key or combination, such as enter, tab, esc, ctrl+s or " &
      "alt+left." & caution, schema("", %*{"keys": {"type": "string"}}, @["keys"]))]

proc toolList*(): JsonNode =
  ## List only tools currently permitted by the user.
  let xy = %*{"type": "number"}
  result = %*[
    tool("screen_info", "List the monitors and the size of each one's screenshot. " &
      "Coordinates you give to other tools are pixels of that monitor's screenshot.",
      schema("", %*{})),
    tool("screenshot", "Take a screenshot of one monitor (your own marks included, Inkpane's " &
      "toolbar hidden). Ask the user first, once per session. Draw with the returned " &
      "image's pixel coordinates, origin top-left.",
      schema("", %*{"monitor": monitorProp})),
    tool("draw", "Draw a shape on the user's screen. All points are [x, y] pixels of that " &
      "monitor's latest screenshot, origin top-left. Shapes take 2 points: for rectangle, " &
      "ellipse and diamond the start and the opposite corner; for arrow and line the tail " &
      "and the head (the arrowhead lands on the target); highlighter takes start and end. " &
      "pen takes 2 or more points. A rectangle, ellipse or diamond can instead take " &
      "`center` and `radius`. To circle a control, use the circle tool. For more than a " &
      "couple of marks, use batch.",
      schema("", %*{
        "kind": {"type": "string", "enum": ["rectangle", "ellipse", "diamond", "arrow",
          "line", "highlighter", "pen"]},
        "points": {"type": "array", "minItems": 2,
          "items": {"type": "array", "items": xy, "minItems": 2, "maxItems": 2}},
        "center": {"type": "array", "items": xy, "minItems": 2, "maxItems": 2,
          "description": "Instead of points, for rectangle, ellipse and diamond: [x, y] of the middle."},
        "radius": {"description": "With center: half the width and height, a number or [rx, ry]."},
        "color": colorProp,
        "width": {"type": "number", "description": "Line width in screenshot pixels. Default 3."},
        "filled": {"type": "boolean", "description": "Fill rectangle, ellipse or diamond with its own colour."},
        "fill_color": {"type": "string", "description": "Inside colour of a rectangle, ellipse or diamond, under an outline in `color`: a light tint such as #dbeafe makes a card. #rrggbb or a colour name."},
        "label": {"type": "string", "description": "For a rectangle, ellipse or diamond: text centred inside it. For an arrow or line: a short caption placed beside its middle, clear of the line."},
        "label_color": {"type": "string", "description": "Colour of the label; default red. On a board, black or white reads best."},
        "size": {"type": "number", "description": "Label font size in screenshot pixels. Default 16."},
        "monitor": monitorProp}, @["kind"])),
    tool("batch", "Draw many marks in one call: much faster than one call per mark, and " &
      "undo_last removes the whole batch. Each item is the arguments of draw, circle, " &
      "callout, add_text or add_step_marker plus \"tool\" (default \"draw\"). `defaults` " &
      "fills in keys an item leaves out (for example kind, color, fill_color, width, size), " &
      "so repeated shapes stay short: {\"center\": [400, 300], \"radius\": 20}. A default " &
      "that does not fit an item (a fill for an arrow) is ignored. Items are drawn in order, " &
      "later ones on top. Everything is checked first; if one item is wrong, nothing is " &
      "drawn and the error names it. Use it for diagrams and pictures on a board.",
      schema("", %*{
        "items": {"type": "array", "minItems": 1, "maxItems": BatchLimit,
          "items": {"type": "object"},
          "description": "The marks, in drawing order (back to front)."},
        "defaults": {"type": "object", "description": "Arguments shared by every item; an item's own keys win."},
        "board": {"type": "string", "enum": ["none", "whiteboard", "blackboard"],
          "description": "Show this board first, so the drawing never lands on the user's desktop by mistake."},
        "clear": {"type": "string", "enum": ["ai", "all"],
          "description": "Clear first: \"ai\" removes only your marks."},
        "monitor": monitorProp}, @["items"])),
    tool("circle", "Circle a control or area: give the box of the thing itself (its own " &
      "edges, in screenshot pixels) and Inkpane draws an ellipse that frames it with room " &
      "to spare. The best way to say \"click this\". Leave space around the box for it.",
      schema("", %*{
        "box": {"type": "array", "items": xy, "minItems": 4, "maxItems": 4,
          "description": "[left, top, right, bottom] of the thing to circle."},
        "label": {"type": "string", "description": "Optional label of 2-4 words, placed just outside the circle."},
        "label_side": {"type": "string", "enum": ["right", "left", "above", "below"],
          "description": "Side of the circle for the label: pick the side with empty space (no buttons or text). Default right."},
        "size": {"type": "number", "description": "Label font size in screenshot pixels. Default 16."},
        "color": colorProp,
        "width": {"type": "number", "description": "Line width in screenshot pixels. Omit for the default."},
        "monitor": monitorProp}, @["box"])),
    tool("callout", "A step card for walkthroughs and tutorials: a short paragraph (one or " &
      "two sentences: what to do and why) on a white card beside the target, with an arrow " &
      "to it and an optional step number on the card. Pick the side with empty space.",
      schema("", %*{
        "text": {"type": "string"},
        "target": {"type": "array", "items": xy, "minItems": 4, "maxItems": 4,
          "description": "[left, top, right, bottom] of the control the step is about."},
        "side": {"type": "string", "enum": ["right", "left", "above", "below"],
          "description": "Where the card goes, relative to the target. Default right."},
        "step": {"type": "integer", "minimum": 1, "description": "Step number shown on the card's corner."},
        "max_width": {"type": "number", "description": "Card text width in screenshot pixels. Default 320."},
        "size": {"type": "number", "description": "Font size in screenshot pixels. Default 16."},
        "color": {"type": "string", "description": "Accent for the card's border, arrow and number. Default blue."},
        "monitor": monitorProp}, @["text", "target"])),
    tool("guide_step", "Show an interactive walkthrough card on the user's screen with " &
      "Next, I'm stuck, and Stop buttons, and wait for the user to click one (up to 10 " &
      "minutes). Call this after marking the current step so the user can advance without " &
      "switching back to chat.",
      schema("", %*{
        "target": {"type": "array", "items": xy, "minItems": 4, "maxItems": 4,
          "description": "Optional [left, top, right, bottom] to keep visible."},
        "text": {"type": "string", "description": "Short instruction shown on the card."},
        "step": {"type": "integer", "minimum": 1, "description": "Optional current step number."},
        "total": {"type": "integer", "minimum": 1, "description": "Optional total number of steps."},
        "monitor": monitorProp}, @["text"])),
    tool("save_screenshot", "Save an image of the screen, with your marks on it, at full " &
      "resolution: for tutorials and documentation. Crop it to the app's window with " &
      "`region` so nothing else on the user's desktop ends up in the file. Ask the user " &
      "before saving screenshots to files.",
      schema("", %*{
        "file": {"type": "string", "description": "Where to save, ending in .png. Relative paths are from the current directory."},
        "region": {"type": "array", "items": xy, "minItems": 4, "maxItems": 4,
          "description": "[left, top, right, bottom] in screenshot pixels: usually the app's window. Omit for the whole monitor."},
        "monitor": monitorProp}, @["file"])),
    tool("add_text", "Write a short label on the screen (2-4 words works best), next to " &
      "what it explains.",
      schema("", %*{"x": xy, "y": xy, "text": {"type": "string"}, "color": colorProp,
        "size": {"type": "number", "description": "Font size in screenshot pixels. Default 16."},
        "centered": {"type": "boolean", "description": "x, y is the centre of the text instead of its top-left corner."},
        "max_width": {"type": "number", "description": "Wrap the text into lines no wider than this (screenshot pixels): for notes of a sentence or two on a board."},
        "monitor": monitorProp}, @["x", "y", "text"])),
    tool("add_step_marker", "Place a numbered circle (1, 2, 3, ... assigned automatically) " &
      "centred at x, y, to mark the order of steps.",
      schema("", %*{"x": xy, "y": xy, "color": colorProp,
        "size": {"type": "number", "description": "Radius in screenshot pixels. Default 11."},
        "number": {"type": "integer", "minimum": 1, "description": "Show this number instead of the next one in order."},
        "monitor": monitorProp}, @["x", "y"])),
    tool("undo_last", "Remove the marks of your most recent drawing call: one shape, a " &
      "labelled card or callout, or a whole batch.", schema("", %*{})),
    tool("clear", "Remove marks from the screen. \"ai\" (default) removes only the marks you " &
      "made; \"all\" also removes the user's own drawing (the user can undo that with Ctrl+Z).",
      schema("", %*{"scope": {"type": "string", "enum": ["ai", "all"]}})),
    tool("set_board", "Show a blank whiteboard or blackboard over the screen, for diagrams. " &
      "It hides everything, including the user's chat with you, so write the explanation " &
      "on the board itself (see add_text's max_width). The user's keyboard goes to Inkpane " &
      "and a hint tells them how to get back. \"none\" brings the screen back.",
      schema("", %*{"board": {"type": "string", "enum": ["none", "whiteboard", "blackboard"]}},
        @["board"])),
    tool("close", "Close Inkpane's overlay and clear everything, including the user's own " &
      "drawing. Only use this when the user is done.", schema("", %*{})),
  ]
  for t in inputTools(): result.add(t)
  let p = permissions()
  result.elems.keepItIf(p.allows(it["name"].getStr))
