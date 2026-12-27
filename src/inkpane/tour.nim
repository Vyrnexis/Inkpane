import draw/scene

type
  TourView* = object
    ## A snapshot of completed work, across every monitor.
    counts*: array[Tool, int]
    items*, color*, undos*, screenshots*: int
    passthrough*: bool

  Step = enum
    Box, Point, Colour, Erase, Undo, Interact, Capture

  Tour* = object
    active*: bool
    step: Step
    start: TourView
    clickedThrough: bool

proc begin*(tour: var Tour, now: TourView) =
  ## Start a short practice session.
  tour = Tour(active: true, start: now)

proc skip*(tour: var Tour, by: int, now: TourView) =
  ## Arrow keys allow revisiting or skipping any exercise.
  tour.step = Step(clamp(ord(tour.step) + by, 0, ord(high(Step))))
  tour.start = now
  tour.clickedThrough = false

proc update*(tour: var Tour, now: TourView): bool =
  ## Wait for the return from click-through before suggesting a screenshot.
  if not tour.active: return false
  let start = tour.start
  if tour.step == Interact and now.passthrough:
    result = not tour.clickedThrough
    tour.clickedThrough = true
    return
  let done = case tour.step
    of Box: now.counts[Rectangle] > start.counts[Rectangle]
    of Point: now.counts[Arrow] > start.counts[Arrow]
    of Colour: now.color != start.color
    of Erase: now.items < start.items
    of Undo: now.undos > start.undos
    of Interact: tour.clickedThrough
    of Capture: now.screenshots > start.screenshots
  if done:
    if tour.step == Capture:
      tour.active = false
    else:
      tour.skip(1, now)
    return true

proc hint*(tour: Tour): string =
  ## The number keys remain available when users remap letters.
  let instruction = case tour.step
    of Box: "2  Drag a rectangle"
    of Point: "5  Draw an arrow pointing at the box"
    of Colour: "Shift+1–8  Choose another colour"
    of Erase: "Right-drag over a mark to erase it"
    of Undo: "Ctrl+Z  Bring the mark back"
    of Interact:
      if tour.clickedThrough: "Try your apps. Use the tray or global shortcut to return"
      else: "V  Click through to your desktop"
    of Capture: "Ctrl+S  Drag to capture, or Esc to finish. F1 for help"
  result = $(ord(tour.step) + 1) & " / " & $(ord(high(Step)) + 1) & "     " & instruction
  if tour.step != Capture and not tour.clickedThrough:
    result.add("        →  skip")
