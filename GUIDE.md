# Inkpane user guide

Everything Inkpane does, and how to get the most out of it. For installation see the
[README](README.md).

- [The basics](#the-basics)
- [The tour](#the-tour)
- [Drawing tools](#drawing-tools)
- [Text and step markers](#text-and-step-markers)
- [Colour, width and fill](#colour-width-and-fill)
- [Fixing mistakes](#fixing-mistakes)
- [Freeze, magnify and hide](#freeze-magnify-and-hide)
- [Click-through](#click-through)
- [Whiteboard and blackboard](#whiteboard-and-blackboard)
- [Screenshots](#screenshots)
- [AI assistants (optional)](#ai-assistants-optional)
- [The toolbar](#the-toolbar)
- [Several monitors](#several-monitors)
- [Settings](#settings)
- [Controlling Inkpane from scripts](#controlling-inkpane-from-scripts)
- [Tips for screen recordings](#tips-for-screen-recordings)
- [Troubleshooting](#troubleshooting)

## The basics

Inkpane waits in the background with an icon in the system tray. It has three states:

```
          Meta+Z                      1 / V
 Closed ─────────▶ Drawing ─────────────────────▶ Click-through
   ▲                │  ▲                              │
   │   Meta+Z or    │  │  Meta+Z, or click a tool     │
   └──── Esc ───────┘  └──── in the toolbar ──────────┘
   (clears everything; Ctrl+Z next time brings it back)
```

- **Closed**: nothing on screen, nothing intercepted.
- **Drawing**: a transparent layer covers every monitor, panels included. It takes the
  mouse and keyboard, so everything you do draws.
- **Click-through**: the drawing stays visible, but the mouse and keyboard go to the apps
  underneath. See [Click-through](#click-through).

Closing always clears: nothing stays on your screen afterwards, and there is nothing
to save or tidy up. Closed by mistake? Start drawing again and press Ctrl+Z: the last
drawing comes back.

**Meta+Z** (the Windows/Super key and Z) is the main key. What it does depends on the state:

| Now | Meta+Z |
|---|---|
| Closed | Start drawing |
| Drawing | Close and clear |
| Click-through | Back to drawing, drawing kept |

A **left click on the tray icon** and `inkpane --toggle` do exactly the same. The tray
icon's **right-click menu** has *Start Drawing* / *Stop Drawing*, which always do what
they say, *Take the Tour* (see [the tour](#the-tour)) and *Quit Inkpane*.

The first time, KDE asks you to confirm the shortcut. To use another key, change it in
System Settings → Shortcuts → Inkpane.

**Esc** closes and clears from drawing mode (in click-through, Esc goes to the app you
are using, like any other key). In the middle of a drag, Esc only drops the shape or
stroke you are drawing. Pressed Esc too soon? Start drawing again and press Ctrl+Z.

## The tour

The quickest way to learn the keys is to press them. *Take the Tour* in the tray icon's
menu (or `inkpane --tour`) opens the whiteboard and shows one step at a time at the
bottom of the screen: a key, and what to do with it. Do it and the next step appears.

The seven steps cover a rectangle, an arrow, changing colour, erasing, undo,
click-through and an optional screenshot. **V** puts the whiteboard away so you
can try a real app. Use the tray icon or your global shortcut to return to drawing.

While Inkpane has keyboard focus, **→** skips a step and **←** goes back.
Finish by taking a screenshot or press **Esc** to close the overlay.

## Drawing tools

Pick a tool with its number key, its letter, or the toolbar. The number keys work by
position, so on AZERTY and other layouts it is the key where 2, 3, … would be. The keys
follow [Excalidraw](https://excalidraw.com), so if you know it you know Inkpane.

| Key | Tool | Use it for |
|---|---|---|
| 2 / R | **Rectangle** | Boxing a button, a window or a region |
| 3 / D | **Diamond** | Decisions in a quick diagram, or just variety |
| 4 / O | **Ellipse** | Circling something |
| 5 / A | **Arrow** | Pointing at things |
| 6 / L | **Line** | Underlining, connecting |
| 7 / P | **Pen** | Freehand: ticks, crosses, handwriting (the default) |
| 8 / T | **Text** | Labels, see [Text and step markers](#text-and-step-markers) |
| 9 / H | **Highlighter** | Marking a line of text or code |
| N | **Step marker** | Numbered circles 1, 2, 3 for walkthroughs |
| 0 / E | **Eraser** | Removing whole items |
| K | **Laser pointer** | Fading glowing trail for live demos; leaves nothing behind |

You can also toggle **Spotlight** mode with **S**: it dims the screen except a soft
circle around the cursor (use the mouse wheel, `-` `+` or `[` `]` to resize the circle;
press **S**, pick a tool or press **Esc** to turn it off).

The pointer previews what you will get at its real size: a ring as wide as the pen, the
eraser or the step marker, or a text cursor as tall as a line of text.

**Shapes, arrows, lines and the highlighter** are dragged from one corner or end to the
other. Hold modifiers while dragging (you can press and release them mid-drag):

| Hold | Rectangle, diamond, ellipse | Arrow, line, highlighter |
|---|---|---|
| Shift | Square, equal-sided diamond, circle | Snap to 15° steps (perfectly level, upright, 45°…) |
| Ctrl | Draw from the centre outwards | — |

A click without dragging draws nothing, so a stray click with a shape tool is harmless.
Changed your mind halfway through a drag? Press **Esc** before letting go.

**The pen** smooths out the jitter of your hand and mouse without lagging behind. It
ends exactly where you let go. On a supported stylus, pressure changes the stroke
width. Set `pressure = no` under `[pen]` for a fixed width.

**The highlighter** is a straight, wide, see-through bar in the current colour. Drag it
along a line of text; hold Shift to keep it perfectly level. Yellow (Shift+3) is the
classic choice. Where two bars cross they get darker, like a real highlighter.

**The eraser** removes every item it touches as you drag over them: a whole stroke,
shape or text at a time. You do not need to switch to it: **a right drag erases** with
any tool.

## Text and step markers

Both need SDL3_ttf, see [Troubleshooting](#text-tools-do-nothing).

**Text** (8 / T):

1. Click where the text should start. The first line is centred on the pointer.
2. Type. A hint under the text reminds you of the keys:
   - **Enter** finishes the text,
   - **Shift+Enter** starts a new line,
   - **Backspace** deletes,
   - **Ctrl+V** pastes,
   - **Esc** cancels and removes it.
3. A click anywhere else also finishes it (and with the text tool, starts the next one).

With the text tool selected, **double-click an existing label** to edit it.
**Enter** keeps the change. **Esc** restores the original text. While typing you
can write "Press R" without switching to the rectangle tool.

The text size follows the width (`-` `+`, `[` `]` or the mouse wheel): the default width gives
27 px text. Text has a thin halo, dark behind light colours and light behind dark ones,
so it stays readable over any background.

**Step markers** (N) are filled circles with a number. Each click places the next one:
1, 2, 3. Undo a marker and its number is free again, so the next click reuses it; erase
one from the middle and the next still counts on from the highest. Their size also
follows the width.

## Colour, width and fill

- **Colour**: Shift+1 to Shift+8, or the colour dots in the toolbar. The default
  palette is red, orange, yellow, green, blue, purple, white and black; you can change
  it in the [settings](#settings).
- **Width**: `-` and `+`, `[` and `]`, the mouse wheel, or the three width buttons in
  the toolbar. `[` and `]` are the two keys right of P, whatever your layout prints on them.
  It applies to the next thing you draw, not to what is already there.
- **Fill** (F, or the shape button in the toolbar): rectangles, diamonds and ellipses
  are drawn solid instead of outlined. Useful to cover something you do not want on a
  recording. The button shows the current shape solid or outlined, and is greyed out
  while a tool without an inside is selected.

## Fixing mistakes

| Key | Action |
|---|---|
| Ctrl+Z | Undo |
| Ctrl+Shift+Z or Ctrl+Y | Redo |
| Right drag, or the eraser | Remove items |
| Alt+drag | Move an annotation |
| Alt+Delete | Delete the annotation under the pointer |
| Shift+C | Clear only the active monitor |
| C or Delete | Clear everything, keep drawing |
| Esc while dragging | Drop the shape being drawn |
| Esc | Clear everything and close |

One **Ctrl+Z** restores everything removed in one eraser gesture. A batch of
AI marks also counts as one undo step on each monitor. You can undo moving an
item, editing a label or clearing the screen. To recover a drawing after closing
Inkpane, reopen the overlay and press Ctrl+Z.

## Freeze, magnify and hide

- **F2** freezes a snapshot of the desktop behind your drawing. Underlying apps
  keep running. Press **F2** again or **Esc** to return to the live view. Start
  from the transparent desktop, with whiteboard and blackboard switched off.
- **F3** freezes the desktop if needed and shows a 2× magnifier that follows the
  pointer. Press it again to hide the magnifier while keeping the desktop frozen.
  These two features use the same desktop permissions as screenshots.
- **F4** temporarily hides annotations without changing undo history. Press it
  again to restore them. Starting a new drawing gesture also reveals the marks.
- For a brief ring where you press the mouse while drawing, set `clicks = yes`
  under `[presentation]`. Inkpane cannot see clicks passed through to other apps.

## Click-through

Click-through keeps your drawing on screen while you use the apps underneath it. It is
made for walkthroughs: draw an arrow to a button, then actually click that button,
then draw the next step.

1. Draw your annotation.
2. Press **1** or **V**, or click the cursor button at the left of the toolbar.
3. Use your apps normally: click, scroll and type, even where you drew. Your drawing
   stays on top.
4. To draw again, either:
   - **click a tool in the toolbar**: you are drawing again with that tool, or
   - press **Meta+Z**: you are drawing again with the same tool as before.

Switching to click-through restores the live desktop, even from a frozen view
or an opaque board. The toolbar and any interactive guide card still take clicks.
If you hid it (Tab) before switching, use Meta+Z to come back.

Why not press 1 again? In click-through the keyboard belongs to the app you are using,
so Inkpane cannot hear ordinary keys. Only the global shortcut and the tray reach it.

## Whiteboard and blackboard

- **Ctrl+W** fills the screen with a whiteboard, **Ctrl+B** with a blackboard.
- The same key again goes back to drawing over your desktop.

Your drawing stays when you switch. White ink on the whiteboard is shown black, and black
ink on the blackboard is shown white, so nothing disappears; switch back and it has its
own colour again. Closing Inkpane puts the board away: the next time starts over your
desktop.

## Screenshots

Press **Ctrl+S** (or click the camera at the right end of the toolbar), then:

- **drag** a rectangle to capture that area, or
- **click** (or press **Enter**) to capture the whole monitor.

Or press **Ctrl+Shift+S** to capture the whole active monitor immediately without
entering selection mode.

**Esc** or a right click cancels. The screenshot includes your drawing but none of
Inkpane's own parts (toolbar, cursor ring, hints). By default it is saved as
`Inkpane_2026-10-30_14-05-09.png` in `~/Pictures/Inkpane/` (your Pictures folder, in
your language), copied to the clipboard so you can paste it straight into a chat or
document, and a notification says where it went. The overlay stays open, so you can
carry on drawing.

The camera button also works from click-through: annotate, click through to set the
app up, then click the camera.

**The first time**, your desktop asks whether Inkpane may take screenshots. Inkpane lets
go of the mouse and keyboard while it waits, so you can answer. Allow it once and it is
remembered. In [settings](#settings), set `destination = clipboard` to skip saving
a permanent file, or `destination = file` to leave the clipboard alone.

## AI assistants (optional)

An AI assistant such as Claude Code can use Inkpane too, through the separate
`inkpane-mcp` server: point at things on your screen, explain on a whiteboard, or make
tutorials. Everything about it is in [AI.md](AI.md).

## The toolbar

By default the toolbar floats near the top centre of each monitor. Controls
wrap onto more rows when the screen is narrow. In the `[toolbar]` section, choose
`layout = compact` for a shorter strip with multiple rows or `layout = vertical`
for a column at the left. The grip moves the toolbar in any layout.

```
 grip │ cursor │ tools … │ fill │ colours … │ widths │ camera
```

- Click a button to pick it; the current choices are highlighted.
- Rest the pointer on a button for its name and keys.
- **Drag the toolbar by the grip** (the six dots at its left end) to move it anywhere;
  the space between the buttons works too.
  It stays there after a restart. Press **Home** to reset its position.
- It steps out of the way while you draw near it, and comes back when you let go.
- **Tab** hides and shows it; you can also start with it hidden (see [Settings](#settings)).
- **F1** shows a cheat sheet of every key; F1 or Esc hides it.

## Several monitors

Inkpane covers every monitor at once, each at its own scale.

- What you draw belongs to the monitor you drew it on.
- **Undo and redo** work on one monitor: the one with the keyboard focus, normally the
  one you last clicked on.
- **C** clears all monitors. **Shift+C** clears only the monitor under the pointer.
- Colours, tools, the board and click-through apply to all monitors.
- The toolbar is on every monitor, at the same place.

## Settings

The settings file is `~/.config/inkpane/inkpane.conf`. Inkpane writes it the first
time it starts, with every setting and a comment explaining it. Edit it with any text
editor, then press **F5** in drawing mode to reload. After changing the font,
restart Inkpane (`inkpane --quit`, then start it again).

```ini
[colors]
# Up to 8 colours, picked with Shift+1 .. Shift+8 and shown in the toolbar.
palette = "#ed3333 #fa8c21 #fad926 #33c759 #3385fa #9e59e6 #ffffff #0d0d0d"
# Colour selected at start: 1 is the first in the palette.
start = 1
# Choose a palette defined below by uncommenting the next line.
# active = ocean

[palettes]
ocean = "#0077b6 #00b4d8 #90e0ef #03045e #ffbe0b #ffffff"

[pen]
# Width in logical pixels at start, and the toolbar's three width presets.
width = 6
presets = "2 6 14"
# Tool at start: pen, line, arrow, highlighter, rectangle, diamond, ellipse, text,
# marker, laser or eraser.
tool = pen
# Fill rectangles, diamonds and ellipses at start (F toggles it).
fill = no
# Restore the last tool and palette slot on startup.
remember = no
pressure = yes
highlighter_opacity = 0.35

[presentation]
laser_fade_ms = 900
clicks = no

[shortcuts]
# One letter per tool. Numbers stay unchanged.
# pen = J

[toolbar]
# Show the toolbar at start (Tab toggles it). Drag it by the dots at its left end.
visible = yes
# auto wraps on narrow screens. Alternatives are compact and vertical.
layout = auto

[text]
# Font file for text, step markers, tooltips and the F1 help. Empty: the desktop's
# default sans-serif font. Text needs SDL3_ttf (package sdl3_ttf or libsdl3-ttf).
font = ""

[screenshot]
# Folder for screenshots (Ctrl+S). Empty: Inkpane in your Pictures folder.
folder = ""
# both, clipboard or file
destination = both

[ai]
# Optional MCP permissions. Input also requires desktop approval.
# drawing = yes
# screenshots = yes
# save_screenshots = yes
# clicking = no
# pointer = no
# keyboard = no
```

- To switch colour sets, add named entries to `[palettes]`, set `active` under
  `[colors]` to a name and press F5. Clear `active` to return to `palette`.
- In `[shortcuts]`, assign one letter per tool. C, F, S and V are reserved.
  To swap two tool letters, set both before reloading. Duplicate letters leave
  the default bindings in place.
- `laser_fade_ms` accepts 100 to 10000 milliseconds. `highlighter_opacity`
  accepts 0.01 to 1. Use `remember = yes` to keep the last tool and palette slot.
- Delete a line to get its default back; delete the file to get a fresh, fully
  commented one.
- A value Inkpane does not understand is reported (in the terminal, if you started it
  from one) and the default is used instead.
- Where you dragged the toolbar is kept separately in `~/.local/state/inkpane/state`,
  so Inkpane never rewrites your settings file.

## Controlling Inkpane from scripts

The first `inkpane` you start stays running; running it again talks to that one:

| Command | Does |
|---|---|
| `inkpane` | Starts Inkpane, or toggles drawing if it is already running |
| `inkpane --toggle` | Same as Meta+Z |
| `inkpane --on` | Start drawing (or back to drawing from click-through) |
| `inkpane --off` | Close and clear |
| `inkpane --tour` | Start the [tour](#the-tour) |
| `inkpane --quit` | Quit Inkpane |

Starting Inkpane from the app menu while it is running also toggles drawing.

On compositors without the global-shortcut portal (Sway, niri and others), and on
Hyprland, bind `inkpane --toggle` to a key in the compositor's own config, for example
in Sway:

```
bindsym $mod+z exec inkpane --toggle
```

or in niri's `binds { }` section:

```
Mod+Z { spawn "inkpane" "--toggle"; }
```

or in Hyprland's `hyprland.conf`:

```
bind = SUPER, Z, exec, inkpane --toggle
```

## Tips for screen recordings

- Any recorder captures Inkpane (OBS, Spectacle, Kooha, …): the drawing really is on
  the screen, so there is nothing to configure.
- The cursor ring and the toolbar are recorded too. Hide the toolbar with **Tab** for a
  cleaner video; the keys still work.
- Use **click-through** to show a step and then do it, without cutting the recording.
- Use the **laser pointer** (**K**) or **spotlight** (**S**) to draw attention without
  leaving marks to clean up afterwards.
- **Step markers** plus short **text** labels make walkthroughs easy to follow.
- The **whiteboard** (Ctrl+W) gives you a clean page to sketch on mid-recording, and
  Ctrl+W again brings your desktop back with the drawing intact.
- **Esc** wipes everything instantly between scenes.

## Troubleshooting

Run `inkpane --doctor` to check SDL, layer-shell, fonts, PNG support, clipboard helpers, portals and monitor scaling. It does not take a screenshot.

### Meta+Z does nothing

- Inkpane has to be **installed** (`scripts/install-user.sh` or the package): the desktop
  only gives global shortcuts to apps with an installed `.desktop` file.
- The first time, KDE shows a dialog to confirm the shortcut; check it was not dismissed.
  You can also set it in System Settings → Shortcuts → Inkpane.
- On desktops without the global-shortcut portal, bind `inkpane --toggle` yourself (see
  [Controlling Inkpane from scripts](#controlling-inkpane-from-scripts)). The tray icon
  always works.

### Text tools do nothing

Text, step markers, tooltips and the F1 help need **SDL3_ttf**, which is a separate
package. Inkpane tells you once with a notification. Install it and restart Inkpane:

- Arch: `sudo pacman -S sdl3_ttf`
- Debian / Ubuntu: `sudo apt install libsdl3-ttf0` (name may vary by release)
- Fedora: `sudo dnf install SDL3_ttf`

Inkpane finds your desktop's default font through fontconfig. To use another, set
`font =` in the settings to the path of a `.ttf` or `.otf` file.

### "Needs a Wayland session" or the overlay does not appear

Inkpane needs a Wayland desktop with the layer-shell protocol: KDE Plasma, Hyprland,
Sway, niri, COSMIC and others. GNOME and X11 sessions do not have it yet.

### Screenshots don't work

- "Screenshots need SDL 3.4": Inkpane reads and writes PNG through SDL 3.4 or
  SDL3_image. Update SDL3, or install SDL3_image, and restart Inkpane.
- Nothing happens, or "Timed out waiting for the desktop portal": the desktop's
  permission dialog may be waiting behind another window. Allow it and try again.
- Pasting gives nothing: install `wl-clipboard`; Inkpane then copies through `wl-copy`,
  which works more reliably than its own clipboard.

### No tray icon

The tray uses the StatusNotifierItem standard. KDE shows it out of the box; on Sway or
Hyprland you need a bar with a tray, such as Waybar. Inkpane works without a tray
anyway: use Meta+Z or `inkpane --toggle`, and `inkpane --tour` for the tour.

### Where are the error messages?

Errors that need your attention appear as desktop notifications. Start Inkpane from a
terminal (`inkpane --quit; inkpane`) to see everything it reports, including settings
it could not read.
