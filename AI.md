# Inkpane with an AI assistant

[Permissions](#permissions) · [Setup](#setup) · [Walkthroughs](#walkthroughs) · [Tool reference](#tool-reference) · [Troubleshooting](#troubleshooting)

An assistant can circle a button on your desktop, wait while you click it and
check the result. It can also sketch a diagram on a whiteboard. These features
use `inkpane-mcp`, an optional [Model Context Protocol](https://modelcontextprotocol.io)
server that your AI client starts.

**By default, a connected client can draw, take screenshots and save PNGs.
Mouse and keyboard control are off.** You can disable screenshots before
connecting and still use the whiteboard.

<p align="center"><img src="assets/demo-ai.gif" alt="Staged walkthrough showing an assistant circling Updates, numbering two versions and pointing to the update button for one app." width="800"></p>

## Permissions

Open `~/.config/inkpane/inkpane.conf`, or `$XDG_CONFIG_HOME/inkpane/inkpane.conf`
if you use a custom config directory. Edit the existing `[ai]` section or add it
if missing. For whiteboard lessons without screenshots or input control, use

```ini
[ai]
drawing = yes
screenshots = no
save_screenshots = no
pointer = no
keyboard = no
```

| Setting | Default | What it permits |
| --- | --- | --- |
| `drawing` | `yes` | Draw, show guides, switch boards, undo AI marks, clear marks or close the overlay |
| `screenshots` | `yes` | Return a monitor image to the client |
| `save_screenshots` | `yes` | Write PNGs to a requested path. Also requires `screenshots` |
| `clicking` | `no` | Set the default for both input devices |
| `pointer` | Inherits `clicking` | Click and scroll |
| `keyboard` | Inherits `clicking` | Type text and press key combinations |

Use each key once. Duplicate or invalid values disable that option.
Explicit device settings override `clicking`. The server checks permissions
on each call. Restart your client if it still shows an old tool list.
`screen_info` remains available and reports monitor names and image dimensions.

### Privacy

A screenshot can show everything visible on the selected monitor, including
other windows and notifications. Move private content off that display first.
A region is optional when saving a PNG. Check the crop before sharing it.

The desktop portal may ask you to approve capture. Inkpane shows **AI took a
screenshot** on an open overlay with text support. Otherwise it requests a
desktop notification, which your desktop may suppress.

The bundled teaching skill tells the assistant to ask before the first screenshot
unless you already gave permission, announce each capture and confirm sensitive
actions. These instructions depend on the assistant following them. The settings
above control the bundled MCP server. They cannot restrict other programs
with their own desktop or session bus access.

The server normally removes its temporary PNG after reading or copying it.
Files saved with `save_screenshot` remain on disk. Your client may also retain
images in conversation history.

## Setup

[Install Inkpane](README.md#install) and use matching versions of both
executables. After an upgrade, restart Inkpane and the MCP client. Check the
installation from the same desktop session as your client.

```bash
command -v inkpane
command -v inkpane-mcp
inkpane --doctor
```

Labels, callouts, markers and interactive cards need SDL3_ttf and a font.
Screenshots need PNG support and a working screenshot portal. The server
starts Inkpane as needed, looking beside its own executable and then on `PATH`.

### Set up with Claude Code

For the server and the teaching skill, enter these commands in Claude Code.

```text
/plugin marketplace add Vyrnexis/Inkpane
/plugin install inkpane@inkpane
```

If you only want the server, skip the plugin and run this in a terminal.

```bash
claude mcp add inkpane -- inkpane-mcp
```

### Other MCP clients

Configure a local **stdio** server with `inkpane-mcp` as the command and no
arguments. For clients that use an `mcpServers` object, merge this entry into
the existing configuration.

```json
{
  "mcpServers": {
    "inkpane": {
      "command": "inkpane-mcp"
    }
  }
}
```

If your client cannot find the executable, use the absolute path printed by
`command -v inkpane-mcp`. Graphical launchers may have a different `PATH`
from your terminal.

## Walkthroughs

Try a first request with the app you want help with already open.

> Show me where to change the keyboard shortcuts in this app. Mark one
> control at a time and wait for me to click it.

When the assistant opens a closed overlay to draw, it starts in click-through.
If you were already drawing, press **V** to interact with the app underneath.
An interactive card lets you choose **Next**, **I'm stuck** or **Stop**.
Without a card, tell the assistant what happened in chat.

For a lesson without sharing your screen, try a whiteboard request.

> Draw a diagram of how a browser loads a web page. Explain each step on
> the whiteboard and do not take screenshots.

The board covers your chat. Press **Ctrl+W** to return from a whiteboard,
**Ctrl+B** from a blackboard, or **Esc** to close the overlay in drawing mode.

### Tutorials

Ask the teaching skill to plan a tutorial and agree on the output folder
before capturing images. For example, ask it to create `tutorial.md` with one
numbered PNG per step, cropped to the app window. A client needs file-writing
support to create the Markdown document. Inkpane supplies annotations and PNGs.

### Removing marks

- Ask the assistant to clear its marks. By default, `clear` and `undo_last`
  affect only the current MCP process’s annotations.
- If you restart the client, old marks can remain. In drawing mode,
  **Ctrl+Shift+Delete** removes AI marks from all sessions and keeps your own.
- A client with drawing permission can also request `clear` with `scope=all`
  or `close`. Both affect your drawing too.

## Letting the AI click (opt-in)

To allow clicks and scrolling while keeping keyboard input disabled, set
these two keys in your existing `[ai]` section.

```ini
[ai]
pointer = yes
keyboard = no
```

Each MCP process requests a desktop portal session before its first input
action. Share only the monitors you intend to use. If the display layout
changes, ask for a fresh screenshot before continuing.

Input is refused while Inkpane holds the keyboard. Switch to click-through
with **V** or **1**. The server also rejects clicks over the toolbar or guide
card and refuses to guess which monitor you shared.

**To stop active control**, choose **Stop AI input** in Inkpane’s tray menu.
Restart the MCP process and approve a new portal session to resume.
To keep input off in future sessions, set both `pointer` and `keyboard` to `no`.

## Tool reference

Coordinates refer to the latest screenshot of one monitor. The origin is the
top-left corner, with x increasing rightwards and y downwards. Boxes use
`[left, top, right, bottom]`. Monitor numbering starts at zero.

| Tool | Purpose |
| --- | --- |
| `screen_info` | List monitors and their screenshot dimensions |
| `screenshot` | Return one monitor with visible marks and without Inkpane’s toolbar |
| `save_screenshot` | Save a full-resolution PNG, optionally clipped to a region |
| `draw` | Draw a shape, arrow, line, highlight or pen path |
| `circle` | Frame a control and optionally label it |
| `callout` | Add a numbered instruction card and arrow beside a target |
| `guide_step` | Wait for the user’s response to an interactive instruction |
| `add_text`, `add_step_marker` | Place a label or a numbered marker |
| `batch` | Draw several marks with shared defaults and an optional board or clear |
| `undo_last`, `clear` | Remove the latest group or clear marks |
| `set_board`, `close` | Change the background or close the overlay |
| `click`, `scroll` | Use an approved pointer session |
| `type_text`, `press_keys` | Use an approved keyboard session |

A batch validates all shapes before applying its clear or board change.
`undo_last` removes the new marks only. It cannot reverse a preceding clear
or board change.

Each client can have one pending `guide_step`. The optional `target` helps
position the card away from a control. The client can send other requests
while waiting, or cancel with `notifications/cancelled` and the request ID.
The card times out after ten minutes.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| The server cannot start Inkpane | Check both executable paths and run `inkpane --on` in the same Wayland session |
| A tool is missing | Check for duplicate or disabled [permissions](#permissions), then refresh the client’s tool list |
| Marks are hidden | Return to drawing mode and press **F4** to restore them |
| A click is refused | Check click-through, the shared monitor and whether the toolbar or guide covers the target |
| Text or screenshots fail | Run `inkpane --doctor` and follow the [desktop troubleshooting guide](GUIDE.md#troubleshooting) |

### Typing fails or punctuation is refused

With `wl-clipboard`, the server can temporarily replace and restore a plain-text
clipboard. If the clipboard is empty, contains an image or offers formats the
server cannot restore, direct typing is limited to ASCII letters, digits and
spaces. Copy a short piece of plain text before retrying. The default paste
shortcut is **Shift+Insert**. For a terminal, try `paste_keys: "ctrl+shift+v"`.
