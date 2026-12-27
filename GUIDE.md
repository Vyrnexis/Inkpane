# Inkpane user guide

[Install Inkpane](README.md#install) · [Drawing tools](#drawing-tools) · [Editing](#fixing-mistakes) · [Presenting](#freeze-magnify-and-hide) · [Screenshots](#screenshots) · [Settings](#settings) · [Commands](#controlling-inkpane-from-scripts) · [Troubleshooting](#troubleshooting)

## The basics

Run `inkpane --on` to start drawing. Press **F1** for a shortcut reminder.
The suggested global shortcut is **Meta+Z**. Meta is often labelled Super or
shown as a Windows logo. If your desktop assigned another shortcut, use it
wherever this guide says Meta+Z.

| Current state | Where clicks and keys go | What Meta+Z does |
| --- | --- | --- |
| Background | Your apps | Opens the overlay |
| Drawing | Inkpane | Closes the overlay and clears the screen |
| Click-through | Your apps, except for clicks on the toolbar or a guide card | Returns to drawing with your marks intact |

A left-click on the tray icon and `inkpane --toggle` follow the same rules.
The tray menu also has **Start Drawing** or **Stop Drawing** and **Quit Inkpane**.

**Want to hide your work without losing it?** Press **F4** in drawing mode.
Closing the overlay clears the screen and keeps just one recovery step.
Quitting the application discards that recovery step.

### The tour

Choose **Take the Tour** from the tray menu or run `inkpane --tour`.
The tour starts on a whiteboard. Follow the prompt at the bottom of the screen
to draw a box and arrow, change colour, erase, undo, try click-through and
capture a screenshot. Use **←** and **→** to revisit or skip exercises while
drawing. At the last step, take a screenshot or press **Esc** to finish.

## Drawing tools

Pick a toolbar icon, press its letter, or use the number row. These are the
default letters. You can [remap them](#settings) without changing the numbers.

| Key | Tool | How to use it |
| --- | --- | --- |
| **2** or **R** | Rectangle | Drag between opposite corners |
| **3** or **D** | Diamond | Drag the bounding box for a decision in a diagram |
| **4** or **O** | Ellipse | Drag around a control or area |
| **5** or **A** | Arrow | Drag towards the point you want to indicate |
| **6** or **L** | Line | Drag between two points |
| **7** or **P** | Pen | Draw freehand. A supported stylus can vary the width with pressure |
| **8** or **T** | Text | Click to type a label or double-click a label to edit it |
| **9** or **H** | Highlighter | Drag a straight translucent stroke across text |
| **0** or **E** | Eraser | Drag across whole marks to remove them |
| **N** | Step marker | Click to place the next number |
| **K** | Laser pointer | Drag to leave a fading trail |

Hold **Shift** while dragging a rectangle, diamond or ellipse to keep its width
and height equal. Hold **Ctrl** to draw outwards from the centre. Combine them
to draw a circle around the pointer.

For lines, arrows and highlights, **Shift** snaps the angle in 15° steps.
You can press or release the modifier during the drag. **Esc** cancels an
unfinished stroke or shape.

### Colour, width and fill

- **Shift+1** through **Shift+8** pick a palette slot. The default palette starts
  with red, orange and yellow.
- Use the **mouse wheel**, **−** and **+**, or **[** and **]** to change width.
  The toolbar also has three preset widths. Width controls text and marker size.
- **F** toggles solid fill for new rectangles, diamonds and ellipses.
- With spotlight active, the width controls resize the spotlight instead.

### Text and step markers

Press **T**, click where the first line should begin and type. While editing,
letters go into the label. **Shift+Enter** starts another line, **Ctrl+V**
pastes and **Backspace** removes the last character.

Press **Enter** or click elsewhere to finish. To revise an existing label,
select Text and double-click it. **Esc** discards a new label or restores the
original wording of a label you were editing.

Press **N** and click to place a numbered circle. Each monitor counts from
its highest visible marker. Undoing the last marker frees that number.
Removing a marker in the middle leaves the other numbers in place.

Text and markers require [SDL3_ttf and a font](#text-tools-do-nothing).

## Fixing mistakes

| Action | Shortcut |
| --- | --- |
| Move an item | **Alt+drag** the item. Press **Esc** during the drag to cancel |
| Delete one item | Point at it and press **Alt+Delete** |
| Erase several items | **Right-drag** with any tool |
| Undo | **Ctrl+Z** |
| Redo | **Ctrl+Shift+Z** or **Ctrl+Y** |
| Clear the monitor under the pointer | **Shift+C** or **Shift+Delete** |
| Clear all monitors | **C** or **Delete** |
| Remove AI marks from every session and keep your own | **Ctrl+Shift+Delete** |

An eraser swipe removes every item it touches. **Ctrl+Z** restores the whole
swipe, even if you released the eraser with **Esc**. An AI batch groups its
new marks into one undo step per monitor. A preceding clear is separate.

**Closed the overlay by accident?** Reopen it and press **Ctrl+Z** before
drawing again. Recovery depends on the same monitors and dimensions still
being available. Each monitor has its own undo history.

## Click-through

Use this when the next step in a demonstration is to operate the app underneath.

1. Draw an arrow pointing to a button.
2. Press **V** or **1**, or click the cursor icon in the toolbar.
3. Click the button in the app. Your arrow stays on screen.
4. Choose a drawing tool in the toolbar or press **Meta+Z** to resume drawing.

In click-through, **V** and **Esc** go to the underlying app. If the toolbar
is hidden, use the global shortcut, tray icon or `inkpane --on` to return.
Switching to click-through also removes a board background and unfreezes the desktop.

## Freeze, magnify and hide

| Goal | Control | How to return |
| --- | --- | --- |
| Hold a desktop image still while you annotate it | **F2** from the transparent desktop | **F2** again or **Esc** |
| Inspect small details | **F3** shows a 2× magnifier and freezes the desktop if needed | **F3** hides the lens. **F2** returns to live video |
| Temporarily hide annotations | **F4** | **F4** again or begin drawing |
| Dim everything outside a circle | **S**, then adjust the radius with the wheel | **S**, **Esc** or a drawing tool |
| Point without leaving permanent marks | **K**, then drag | Release and let the trail fade |

Freezing captures a snapshot. Applications continue running behind it.
Freeze and magnification need the same [capture support](#screenshots-dont-work)
as screenshots.

### Whiteboard and blackboard

Press **Ctrl+W** for white or **Ctrl+B** for black. Press the same shortcut
again to see the desktop. Marks stay in place as you switch. Inkpane adjusts
near-white or near-black hand-drawn marks for contrast on the board and
restores their original colours over the desktop.

### Tips for screen recordings

Capture the entire display and make a short test recording. A recorder that
captures only the application window can leave out the overlay. Hide the
toolbar with **Tab** and use **K** to point without covering the next step
with old marks. Enable `clicks = yes` under `[presentation]` for a brief ring
on drawing clicks. Inkpane cannot see clicks passed through to other apps.

## Screenshots

| Capture | How |
| --- | --- |
| A region | **Ctrl+S**, then drag a rectangle on one monitor |
| A whole monitor | **Ctrl+S**, then click or press **Enter** |
| The active monitor immediately | **Ctrl+Shift+S** |
| Cancel a selection | **Esc** or right-click |

The toolbar camera also starts selection from click-through. A click or a
drag narrower or shorter than four logical pixels captures the **whole monitor**.
Check the result before sharing it.

Inkpane includes visible annotations and leaves out its toolbar, hints,
spotlight and laser trail. Your desktop may ask for capture permission.
The overlay stays open afterwards.

By default, Inkpane copies the PNG to the clipboard and saves a timestamped
file in the `Inkpane` subfolder of your XDG Pictures directory, usually
`~/Pictures/Inkpane/`. The notification tells you where the file went and
whether copying succeeded. Change [screenshot settings](#settings) for
clipboard-only or file-only output.

## The toolbar

Drag the dotted grip or a gap between buttons to reposition the toolbar.
**Home** resets its position. **Tab** hides or shows it. Hover over a button
for its shortcut if text support is installed.

The default layout wraps when space is tight. Choose `compact` for a shorter
strip with multiple rows or `vertical` to start along the left edge.

### Several monitors

Each display has its own drawing. Undo and redo act on the monitor with
keyboard focus, which can differ from the one under the pointer. Tool,
colour, width, toolbar position, board and click-through settings apply
across displays. Save a screenshot before disconnecting a monitor if you
need to keep its drawing.

## Settings

Inkpane creates `~/.config/inkpane/inkpane.conf` on first launch. If you set
`XDG_CONFIG_HOME`, look under `$XDG_CONFIG_HOME/inkpane/` instead.
Edit the existing sections and press **F5** in drawing mode to reload.
Restart Inkpane after changing the font.

For example, these settings give you a vertical toolbar, a slower laser
fade and clipboard-only screenshots.

```ini
[toolbar]
layout = vertical

[presentation]
laser_fade_ms = 1500
clicks = yes

[screenshot]
destination = clipboard
```

### Settings reference

| Section | Key | Default | Accepted values |
| --- | --- | --- | --- |
| `[colors]` | `palette` | Eight colours | One to eight space-separated hex colours in quotes |
| `[colors]` | `active` | Unset | Name of a palette in `[palettes]` |
| `[colors]` | `start` | `1` | Starting palette slot, counting from 1 |
| `[pen]` | `tool` | `pen` | Tool name, such as `arrow`, `marker` or `laser` |
| `[pen]` | `width` | `6` | 1–64 logical pixels |
| `[pen]` | `presets` | `"2 6 14"` | Three space-separated widths |
| `[pen]` | `fill` | `no` | Start with solid shapes |
| `[pen]` | `remember` | `no` | Restore the last tool and palette slot on startup |
| `[pen]` | `pressure` | `yes` | Vary pen width with stylus pressure |
| `[pen]` | `highlighter_opacity` | `0.35` | 0.01–1 |
| `[presentation]` | `laser_fade_ms` | `900` | 100–10000 milliseconds |
| `[presentation]` | `clicks` | `no` | Show a ring on drawing clicks |
| `[toolbar]` | `visible` | `yes` | Show the toolbar on startup |
| `[toolbar]` | `layout` | `auto` | `auto`, `compact`, `vertical` |
| `[text]` | `font` | System default | Path to a font file |
| `[screenshot]` | `folder` | Pictures/Inkpane | Directory for saved PNGs |
| `[screenshot]` | `destination` | `both` | `both`, `clipboard`, `file` |

### Palettes and shortcuts

Use a named palette to switch several colours at once. A named palette
overrides `palette` while it is active. This example also maps the pen to J.

```ini
[colors]
active = slides

[palettes]
slides = "#ed3333 #fad926 #3385fa #ffffff"

[shortcuts]
pen = J
```

Assign one letter per tool. **C**, **F**, **S** and **V** are reserved.
To swap two letters, change both bindings before reloading. Invalid or
duplicate assignments restore the default mapping. Number keys stay fixed.

Inkpane stores toolbar position and remembered selections separately in
`~/.local/state/inkpane/state` or `$XDG_STATE_HOME/inkpane/state`.
For the optional `[ai]` section, see [AI permissions](AI.md#permissions).

## Controlling Inkpane from scripts

The first instance stays running. Later commands contact it over the session bus.
For a script that needs a known state, use `--on` or `--off`.

| Command | Effect |
| --- | --- |
| `inkpane` | Start in the background, or toggle if already running |
| `inkpane --toggle` | Follow the global shortcut behaviour |
| `inkpane --on` | Start drawing or return from click-through |
| `inkpane --off` | Close the overlay and clear the screen |
| `inkpane --tour` | Start the guided tour |
| `inkpane --doctor` | Report desktop support, dependencies and monitor scaling |
| `inkpane --quit` | Exit the running application |
| `inkpane --help` | Print the available commands |

If your desktop lacks the global shortcut portal, bind `inkpane --toggle`
in the compositor configuration. Use the example for your desktop.

**Sway**

```text
bindsym $mod+z exec inkpane --toggle
```

**niri** (inside the `binds` block)

```kdl
Mod+Z { spawn "inkpane" "--toggle"; }
```

**Hyprland**

```text
bind = SUPER, Z, exec, inkpane --toggle
```

## Troubleshooting

Start with `inkpane --doctor` in a terminal in your desktop session. It checks
Wayland, layer-shell, SDL, PNG support, fonts, clipboard helpers, portals and
monitor scaling without taking a screenshot.

### Meta+Z does nothing

Try `inkpane --on`. If it works, check that the launcher is installed and
look for a shortcut approval prompt. On KDE, check **System Settings →
Shortcuts → Inkpane**. If the shortcut portal is unavailable, use a
[manual binding](#controlling-inkpane-from-scripts).

### Text tools do nothing

Install SDL3_ttf and fontconfig, then restart Inkpane. On Arch, the packages
are `sdl3_ttf` and `fontconfig`. If `fc-match sans-serif` cannot find a usable
font, set `font` in `[text]` to a readable TrueType or OpenType file.

### The overlay does not appear

Check that you are in a Wayland session on a compositor that supports
layer-shell. See the [desktop requirements](README.md#requirements).
Running `inkpane` alone on first launch only starts the background process.

### Screenshots don't work

Check PNG support and the screenshot portal separately in the diagnostic
output. For PNG support, install SDL 3.4 or later or SDL3_image, then restart.
For portal timeouts, look for a pending desktop permission dialog.
If files save but copying fails, check `destination` and install `wl-clipboard`.

### No tray icon

Use a panel with a StatusNotifierItem tray, such as Waybar. You can also
operate Inkpane entirely through the [command line](#controlling-inkpane-from-scripts).

### Settings are ignored

Finish your current edit and press **F5**. To see configuration warnings,
save anything you need, run `inkpane --quit`, then start `inkpane --on` in
a terminal. Quitting discards the current drawing and its undo history.
