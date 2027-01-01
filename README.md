# TCL Glow ☀️

A small macOS menu bar app that makes normal content brighter on an HDR monitor and adds HDR highlights. Made for the TCL 27C3A Pro.

<img src="docs/panel.png" width="320" alt="The TCL Glow panel: modes, brightness, presets and local AI">

> **Another monitor?** Get **[AnyGlow Screen](https://github.com/pooost/tcl-glow/releases/latest/download/AnyGlow-Screen.zip)**, the same app for every screen. See [below](#anyglow-screen-for-every-monitor).

## Modes

| | Light | Enhanced |
|---|---|---|
| What | brightness only, at the monitor's full rate | everything, at the monitor's full rate |
| Colour | same gain on red, green and blue | same, with the default look |
| HDR highlights, AI, blacks, colour | no | yes |

Both capture the screen, run a Metal shader and show the result on top (measured 2–2.6 ms GPU per frame in Enhanced on an M1 Max at 4K). Without Screen Recording permission the app does nothing.

The colour numbers are measured on the signal the Mac sends, not on the light leaving the monitor.

## AnyGlow Screen, for every monitor

<img src="docs/anyglow-screen.png" width="320" alt="The AnyGlow Screen panel: it shows the monitor's name, size, refresh rate and HDR state">

It reads what your monitor tells the Mac about itself (name, size, HDR, peak brightness, refresh rate) and tunes itself to that.

- **HDR monitors and XDR MacBooks**: brighter pages and HDR highlights, stronger or gentler depending on the panel. OLED gets gentler white pages.
- **No HDR**: it cannot go brighter, but contrast, shadows, warmth, colour and sharpness work.
- **Every screen keeps its own settings**, and you can choose which screen it works on.
- **Local AI** looks at what is on screen and adjusts light and blacks. Nothing leaves the Mac.
- **Phone match** works too, next to an open MacBook.

Only tuned light, never colour: a monitor's colour error can't be known from its name. Only tried on a TCL 27C3A Pro (with and without HDR) and a MacBook Pro screen so far, so please report how it does on yours. Build it with `./build.sh any`.

## Download

[TCL-Glow.zip](https://github.com/pooost/tcl-glow/releases/latest/download/TCL-Glow.zip) or [AnyGlow-Screen.zip](https://github.com/pooost/tcl-glow/releases/latest/download/AnyGlow-Screen.zip) (Apple Silicon, macOS 15 or later). It is not checked by Apple, so macOS blocks it the first time: open it once, then System Settings → Privacy & Security → **Open Anyway**.

## Build

Needs an Apple Silicon Mac, macOS 15 or later and Xcode. Only tested on macOS 27 with an M1 Max.

```sh
./build.sh
open "TCL Glow.app"
```

Turn on HDR for the monitor in System Settings → Displays. Both modes need Screen Recording permission; reopen the app after allowing it, and allow it again after each rebuild unless you sign with your own certificate (see `build.sh`). Nothing is saved or sent anywhere.

- Click the icon for the panel, right-click for on / off, or press ⌃⌥⌘B.
- Another monitor: change `27C3A` in `tcl()` in `main.swift` to part of its name. Phone match expects a MacBook with its lid open.
- Test the colours: `"TCL Glow.app/Contents/MacOS/tclglow" --measure` (flashes test patches for about 40 seconds).

## Screenshots

⌃⌥⌘S copies the whole screen under the mouse, or an area, straight to the clipboard with no sound or animation. Add ⇧ for the other kind. The brightening is left out of the picture.

## Phone match

Uses an iPhone as a live camera (Continuity Camera) to match the monitor's whites and greys to the MacBook's display. Both screens are in the same picture and the MacBook shows a known grey ramp, so the phone's exposure, white balance and tone curve mostly cancel out. Each screen first shows one giant code so the phone can find both from a distance, then grey patches. It starts by itself once it sees both, follows small hand movements, makes a sound when it is done and keeps the result if it is better. It corrects tint only, not strong colours, and it is not a replacement for a colorimeter.

Tested on simulated camera pictures so far (`tclglow --simulate`), where it brought known tints of 11 to 21% down to about 1 to 4%, with blur and camera noise added. Not yet confirmed with a real phone.

### Use a match on another Mac

Easiest: in the app, **COLOUR MATCH → my TCL colours** switches one real phone match on and off. It is built in, or your own once you have made one. Without the app:

[`presets/TCL-27C3A-Pro-matched.icc`](https://github.com/pooost/tcl-glow/raw/main/presets/TCL-27C3A-Pro-matched.icc) is one real phone match saved as a macOS colour profile. It needs no app.

1. Download it and put it in `~/Library/ColorSync/Profiles` (Finder → Go → Go to Folder).
2. System Settings → Displays → choose the monitor → Color profile → **TCL 27C3A Pro matched**. Reopen System Settings if it is not in the list.

It lowers blue and green to reach the match, so white is about 7% dimmer or a little more. It was made for one monitor in one picture mode, next to one MacBook: another unit can look wrong. Don't combine it with phone match in the app, or the correction is applied twice. To undo it, choose the monitor's own profile again. Not yet tested with HDR on.

## Good to know

- Local AI is Apple's built-in Vision image classifier. It adjusts brightness, highlights and blacks, never colour.
- Black depth darkens near-blacks. The monitor controls its own dimming zones; no app can steer them from here.
- **Super bright**: white goes to the most macOS allows on the monitor, and darker tones are lifted further, up to about 8 times. Hue stays the same, but above 35% pictures look paler and flatter.
- Both modes add a frame or two of delay, and protected video may show black. Switch it off for games.
