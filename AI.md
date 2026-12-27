# Inkpane with AI (optional)

Inkpane is a drawing tool for people first. This page is about an optional extra:
**`inkpane-mcp`**, a small [MCP](https://modelcontextprotocol.io) server that lets an AI
assistant use Inkpane too. It can point at things on your real screen, write on a
whiteboard and take screenshots to see the result. Nothing here is needed to use
Inkpane, and `inkpane-mcp` only runs when an AI client starts it.

<p align="center"><img src="assets/demo-ai.gif" alt="Staged demo: in Claude Code, the user asks how to install only PhotoCraft's update. Claude takes a screenshot, circles Updates in AppGlider's sidebar, the user clicks it and says done, then Claude numbers the old and new versions 1 and 2 and circles PhotoCraft's Update button" width="800"></p>

- [Set up with Claude Code](#set-up-with-claude-code)
- [What you can ask](#what-you-can-ask)
- [What to expect](#what-to-expect)
- [Tutorials](#tutorials)
- [Letting the AI click (opt-in)](#letting-the-ai-click-opt-in)
- [Privacy](#privacy)
- [Other MCP clients](#other-mcp-clients)
- [Troubleshooting](#troubleshooting)

## Set up with Claude Code

**What you need first:**

- Both `inkpane` and `inkpane-mcp` installed and on your `PATH` (see the
  [README](README.md#install)).
- **SDL3_ttf** (`sdl3_ttf` on Arch, `libsdl3-ttf0` on Debian/Ubuntu, `SDL3_ttf` on Fedora)
  for text labels, callouts, step markers and the walkthrough card.
- **SDL 3.4** (or `SDL3_image`) and your desktop's screenshot portal for screenshots.
- Optional: **`wl-clipboard`** if you enable [AI clicking](#letting-the-ai-click-opt-in),
  so typed text pastes cleanly on any keyboard layout.

Then, in [Claude Code](https://claude.com/claude-code):

```
/plugin marketplace add Vyrnexis/Inkpane
/plugin install inkpane@inkpane
```

The plugin brings the MCP server and a skill that teaches Claude how to guide people
well: one step at a time, few marks, explanations in the chat.

## What you can ask

Ask the way you'd ask someone looking over your shoulder:

- *"How do I change the screen brightness schedule in KDE? Show me."*
- *"Where are this app's keyboard shortcuts? Point at it."*
- *"Explain how a web page gets from the server to my browser, on the whiteboard."*
- *"Review this dialog: mark anything that looks wrong."*
- *"Read AppGlider's user guide and make a tutorial for adding a GitHub repo."*

## What to expect

- **On your screen**, Claude circles the right control, adds a short label or numbered
  steps, and explains *why* in the chat. For multi-step walkthroughs it can also show an
  on-screen card with **Next**, **I'm stuck** and **Stop** buttons so you don't have to
  switch back to the terminal after every step. Otherwise just tell it "done" (or what
  happened) in chat; it takes a screenshot to check and shows the next step.
- **On the whiteboard**, it draws a small lesson that stands on its own (title, diagram,
  numbered notes), because the board covers the chat. **Ctrl+W** takes you back to your
  desktop and **Esc** closes it.
- **Its colours mean something**: green for "do this", blue for "look here", red for
  "not this one".
- **Its marks are kept apart from your drawing.** It removes only its own when it moves
  on, and you can undo or erase them like anything else. Closing Inkpane clears
  everything.
- **Inkpane opens in click-through for the AI**, so your mouse and keyboard stay yours.
- **By default, the AI can draw and take screenshots.** You do every click.

## Tutorials

Ask Claude to *make a tutorial* and it writes one from your real app:

1. It reads the docs you point it at and plans the steps, then checks the plan with you.
2. For each step, it puts a numbered callout card next to the control and saves an image
   of the requested region. Check each crop before sharing your tutorial. Then you
   click, and it checks the result.
3. At the end you get a folder with `tutorial.md` and the step images, written for
   other people to follow.

Want a video too? Start Spectacle or OBS before you begin: Claude's marks are really on
screen, so they're in the recording.

## Letting the AI click (opt-in)

Edit the existing `[ai]` section of `~/.config/inkpane/inkpane.conf`, or add
one if missing. For example, to allow mouse actions and keep keyboard input off, use

```ini
[ai]
pointer = yes
keyboard = no
```

| Setting | Default | What it controls |
|---|---|---|
| `drawing` | yes | Drawing, guides, clearing, boards and closing the overlay |
| `screenshots` | yes | Capturing a monitor or region |
| `save_screenshots` | yes | Saving images to files, also requires `screenshots` |
| `clicking` | no | Default for both input devices |
| `pointer` | inherits `clicking` | Clicking and scrolling |
| `keyboard` | inherits `clicking` | Typing and keyboard shortcuts |

Use each key only once. A repeated or invalid value disables that option. To disable
all input, remove any device overrides and set `clicking = no`. Inkpane MCP reads
the settings on each call. Restart your client if its list of available tools is stale.

- Each MCP process requests a desktop portal session before its first input action.
  Share only the monitors you need. If Inkpane cannot positively identify a shared
  monitor it refuses the click. After rearranging monitors, check a fresh screenshot.
- While drawing, switch to click-through with **1** or **V** before asking the
  assistant to interact with other apps. Inkpane rejects clicks on its toolbar and guide.
- **Stop AI input** in the tray menu stops active Inkpane MCP input sessions.
  To resume, restart the MCP server and grant portal approval again. Change your
  configuration as well to disable input for future sessions.
- With `wl-clipboard`, Inkpane MCP can paste text and restore an existing plain-text
  clipboard. If the clipboard cannot be restored, including when it contains an image,
  only ASCII letters, numbers and spaces can use individual keystrokes. Other text is refused.

## Privacy

- The teaching skill asks the assistant to request permission before the first screenshot,
  announce each capture, crop tutorial images and ask before sensitive actions. These are
  instructions for the assistant. Other clients may behave differently.
- Inkpane captures through your desktop's screenshot portal, which may show a permission
  dialog. A screenshot can send the entire selected monitor to the assistant. The
  `save_screenshot` region is optional and is clipped at monitor boundaries.
- Inkpane shows **AI took a screenshot** on the overlay or requests a desktop
  notification when no overlay or font is available. Desktop notification settings
  can suppress these alerts.
- Each capture has a separate temporary file. Inkpane MCP removes it after reading or
  copying it. Files explicitly saved by the assistant remain where requested.
- Ordinary `clear` and `undo_last` apply to the current MCP process's own marks.
  Marks survive a disconnected client. Use **Ctrl+Shift+Delete** in drawing mode
  to remove AI marks from every session while keeping your own annotations.
  Explicit `clear` with `scope=all` and `close` still affect everyone.
- These settings govern the bundled MCP server. They do not restrict other programs
  with independent access to your desktop or session bus.

## Other MCP clients

`inkpane-mcp` is a standard MCP server on stdio. To add only the server to Claude Code
(without the skill), run:

```bash
claude mcp add inkpane -- inkpane-mcp
```

For other MCP clients (Cursor, Zed, Claude Desktop, OpenCode, etc.), add it to your MCP
config:

```json
{
  "mcpServers": {
    "inkpane": {
      "command": "inkpane-mcp"
    }
  }
}
```

Coordinates are pixels of the latest screenshot of a monitor, origin top-left.

| Tool | Does |
|---|---|
| `screen_info` | Monitors and the size of each one's screenshot |
| `screenshot` | One monitor, with the AI's marks, without Inkpane's toolbar |
| `draw` | Rectangle, ellipse, diamond, arrow, line, highlighter or pen; cards with `fill_color`, labels on boxes and arrows; shapes by `center` and `radius` |
| `batch` | Many marks in one call, with shared `defaults`, optionally on a board. Undo removes the new marks only |
| `circle` | Frames a control from its own box, with an optional label outside |
| `callout` | A step card with an arrow to a control and a step number |
| `guide_step` | Interactive walkthrough card with **Next**, **I'm stuck**, and **Stop** buttons; accepts a `target` box to avoid covering the control |
| `add_text`, `add_step_marker` | Text (optionally wrapped or centred) and numbered markers |
| `save_screenshot` | Saves a full-resolution image of an area to a file |
| `undo_last`, `clear`, `set_board`, `close` | Remove the last call's marks, clear, show a board, close |
| `click`, `scroll`, `type_text`, `press_keys` | Require pointer or keyboard permission |

A batch validates all marks before applying its optional clear or board change.
While `guide_step` waits, clients can keep sending requests or cancel the card with
`notifications/cancelled` and its request ID. Only one guide can be pending per client.

Install matching versions of both executables. The MCP server uses D-Bus and needs no SDL.

## Troubleshooting

- **"Inkpane is not running":** `inkpane-mcp` starts Inkpane when needed. It looks next
  to itself and then on your PATH. Check that both are installed:
  `which inkpane inkpane-mcp`.
- **Callouts, labels or the walkthrough card fail:** install **SDL3_ttf** (`sdl3_ttf` on
  Arch, `libsdl3-ttf0` on Debian/Ubuntu, `SDL3_ttf` on Fedora) and restart Inkpane.
- **Screenshots fail or time out:** your desktop's permission dialog may be waiting
  behind another window. Allow it and try again.
- **Clicks or keys are refused:** Inkpane is in drawing mode (press **1** or **V** for
  click-through), or the spot is under Inkpane's toolbar (drag it away or hide it with
  **Tab**).
- **AI typing misses symbols or pastes nothing:** install **`wl-clipboard`**. In
  terminals, the AI should use `paste_keys: "ctrl+shift+v"`.
