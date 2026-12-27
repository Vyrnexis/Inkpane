# Inkpane

Draw over a live Linux desktop, then click through your annotations to show how something works.
Inkpane runs on Wayland and keeps a separate drawing on each monitor.

[Install](#install) · [First drawing](#first-drawing) · [User guide](GUIDE.md) · [AI assistance](AI.md) · [Troubleshooting](GUIDE.md#troubleshooting)

<p align="center"><img src="assets/demo.gif" alt="A presenter highlights a control, draws a labelled arrow, then clicks through the overlay to open the Updates page." width="800"></p>

## Requirements

Use a **Wayland session with layer-shell**, such as KDE Plasma, Hyprland, Sway, niri or COSMIC.
GNOME and X11 sessions are unsupported.

| Feature | What you need |
| --- | --- |
| Drawing and click-through | SDL 3.2 or later, libwayland-client, GLib/GIO and a session D-Bus |
| Labels, numbered markers, tooltips, help and the tour | SDL3_ttf and a font. Inkpane uses `fc-match` to find the default font |
| Screenshots, freeze and magnification | SDL 3.4 or later, or SDL3_image, plus the desktop screenshot portal |
| Clipboard integration | `wl-clipboard` recommended |
| Global shortcut | A desktop shortcut portal or a [manual key binding](GUIDE.md#controlling-inkpane-from-scripts) |

## Install

Choose one method. After installation, run `inkpane --doctor` to check your desktop and optional features.

### Linux x86-64

Download the **Linux archive and its SHA-256 file** from the
[latest release](https://github.com/Vyrnexis/Inkpane/releases/latest).
The binaries require glibc 2.34 or later and use your system libraries.
Install the [requirements](#requirements) first.

Run these commands in the download directory, using the version you downloaded.

```bash
version=0.7.0
sha256sum -c "inkpane-$version-x86_64-linux.tar.gz.sha256" &&
  tar xf "inkpane-$version-x86_64-linux.tar.gz" &&
  cd "inkpane-$version" &&
  scripts/install-user.sh
```

The installer puts the executables in `~/.local/bin` by default. Make sure that
directory is on your `PATH`. Use `scripts/install-user.sh --autostart` to start
Inkpane at login. Keep the extracted directory for `scripts/uninstall-user.sh`.

### Arch Linux

The [inkpane-git AUR package](https://aur.archlinux.org/packages/inkpane-git)
builds the latest development commit. With an AUR helper such as yay, run

```bash
yay -S inkpane-git
```

Install `sdl3_ttf`, `fontconfig` and `wl-clipboard` for the optional features above.

### NixOS and Home Manager

Try the tour with `nix run github:Vyrnexis/Inkpane -- --tour`. For regular use,
install the package so your desktop can find the launcher. Add the flake input
inside your existing `inputs` block.

```nix
inkpane.url = "github:Vyrnexis/Inkpane";
inkpane.inputs.nixpkgs.follows = "nixpkgs";
```

In a module with `inputs` and `pkgs` in scope, add the package to
`environment.systemPackages` or Home Manager’s `home.packages`.

```nix
environment.systemPackages = [
  inputs.inkpane.packages.${pkgs.stdenv.hostPlatform.system}.default
];
```

The first build may take a while because the flake builds a Wayland-only SDL3.

### From source

Start in the repository root with Nim 2.2 or later, Nimble, a C compiler and
the development files for SDL3 and Wayland installed.

```bash
nimble install 'https://github.com/nim-lang/sdl3#533d22196dab2ea637ea0131171ed3f8db61fe90'
nimble Release
scripts/install-user.sh
```

For local development, run `nimble test` before the final `nimble Release`.
The tests rebuild the MCP executable with debug settings.

## First drawing

Run `inkpane --on` to draw immediately, or `inkpane --tour` for seven guided exercises.
Launching `inkpane` without arguments starts it in the background on the first run.

1. Press **A** and drag from the tail of an arrow to the control you want to explain.
2. Press **V**. The arrow stays visible while you click the control in the app underneath.
3. Click a drawing tool in the toolbar or press **Meta+Z** to draw again.
4. Press **Ctrl+S** and drag around the result. By default, Inkpane saves a PNG
   in your Pictures folder under `Inkpane` and copies it to the clipboard.
5. Press **Esc** in drawing mode to close the overlay. To recover the drawing,
   open it again and press **Ctrl+Z** before making new marks.

**Meta+Z** is the suggested global shortcut. Your desktop may ask you to approve
it or assign another key. If it does nothing, use `inkpane --toggle` or
[configure a shortcut](GUIDE.md#controlling-inkpane-from-scripts).

## Where to go next

- [Draw and edit](GUIDE.md#drawing-tools) with shapes, text, a pressure-sensitive pen and numbered markers.
- [Present or record](GUIDE.md#freeze-magnify-and-hide) with a frozen desktop, magnifier, spotlight or laser pointer.
- [Customise Inkpane](GUIDE.md#settings) with your own palette, shortcuts and toolbar layout.
- [Connect an AI assistant](AI.md) for optional on-screen walkthroughs. Review screenshot permissions before connecting.

## License

Copyright © 2026 Vyrnexis. Inkpane is licensed under the
[GNU General Public License v3.0 or later](LICENSE). The Wayland protocol
definitions and generated code retain their respective licences.
