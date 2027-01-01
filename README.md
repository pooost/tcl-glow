# TCL Glow ☀️

A small macOS menu bar app that makes normal content brighter on an HDR monitor and adds HDR highlights. Made for the TCL 27C3A Pro.

<img src="docs/panel.png" width="320" alt="The TCL Glow panel: modes, brightness, presets and local AI">

## Modes

| | Light | Enhanced |
|---|---|---|
| How | one HDR layer multiplies the screen | screen capture → Metal shader → overlay |
| Colour | slightly more saturated (up to 8% on strong colours) | same gain on red, green and blue, within 0.3% |
| Load (M1 Max, 4K) | about 1% CPU | about 13–17% CPU, 2–2.6 ms GPU per frame |
| HDR highlights, AI, blacks, colour | no | yes |

The colour numbers are measured on the signal the Mac sends, not on the light leaving the monitor.

## Build

Needs an Apple Silicon Mac, macOS 15 or later and Xcode. Only tested on macOS 27 with an M1 Max.

```sh
./build.sh
open "TCL Glow.app"
```

Turn on HDR for the monitor in System Settings → Displays. Enhanced asks for Screen Recording permission. Nothing is saved or sent anywhere.

- Click the icon for the panel, right-click for on / off, or press ⌃⌥⌘B.
- Another monitor: change `27C3A` in `tcl()` in `main.swift` to part of its name.
- Test the colours: `"TCL Glow.app/Contents/MacOS/tclglow" --measure` (flashes test patches for about 40 seconds).

## Good to know

- Local AI is Apple's built-in Vision image classifier. It adjusts brightness, highlights and blacks, never colour.
- Black depth darkens near-blacks. The monitor controls its own dimming zones; no app can steer them from here.
- Enhanced adds a little delay, and protected video may show black. Use Light for games.
