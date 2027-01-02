# TCL Glow ☀️

<img src="icons/tcl-glow.svg" width="110" alt="">

A small macOS menu bar app that makes normal content brighter on an HDR monitor and adds HDR highlights. Made for the TCL 27C3A Pro.

<img src="docs/panel.png" width="320" alt="The TCL Glow panel: modes, brightness, presets and local AI">

> **Another monitor?** Get **[AnyGlow Screen](https://github.com/pooost/tcl-glow/releases/latest/download/AnyGlow-Screen.zip)**, the same app for every screen. See [below](#anyglow-screen-for-every-monitor).

## Modes

| | Light | Enhanced |
|---|---|---|
| What | brightness only | everything |
| Colour | same gain on red, green and blue | same, with the default look |
| HDR highlights, AI, blacks, colour | no | yes |

## Recording on or off (Netflix)

The app starts without recording anything, so macOS asks for nothing. You choose with the **SCREEN RECORDING** switch or ⌃⌥⌘N, and the panel groups everything by what it needs.

| | Recording off | Recording on |
|---|---|---|
| Permission | none | Screen Recording |
| Netflix, Apple TV and other protected video | not recorded or covered | can turn black |
| Brightness, super bright, blacks, shadows, contrast, warmth, colour match | yes | yes |
| HDR highlights, local AI, saturation, sharpness, before / after | no | yes |
| Screenshots | asks the first time | yes |

- **Off** raises the screen's own brightness curve (`curve.swift`). Nothing is filmed or drawn over the picture, and it adds no delay. HDR video can lose detail in its brightest parts, so lower the brightness for HDR films.
- **On** captures the screen, runs a Metal shader and shows the result on top (2–2.6 ms GPU per frame in Enhanced on an M1 Max at 4K). There is no frame limit, but macOS decides how many frames it hands over: 83 to 108 per second on a 144 Hz 4K monitor in our tests, and far fewer when the Mac is busy. Check yours with `tclglow --fps`.
- Only one of these tools should change the brightness at a time: quit f.lux, BetterDisplay, Lunar and similar apps.

The colour numbers are measured on the signal the Mac sends, not on the light leaving the monitor. The recording-free curve can't be measured that way: macOS accepts it, but how it looks has to be judged by eye.

## AnyGlow Screen, for every monitor

<img src="icons/anyglow-screen.svg" width="110" alt="">

<img src="docs/anyglow-screen.png" width="320" alt="The AnyGlow Screen panel: it shows the monitor's name, size, refresh rate and HDR state">

It reads what your monitor tells the Mac about itself (name, size, HDR, peak brightness, refresh rate) and tunes itself to that.

- **HDR monitors and XDR MacBooks**: brighter pages and HDR highlights, stronger or gentler depending on the panel. OLED gets gentler white pages.
- **No HDR**: it cannot go brighter, but contrast, shadows and warmth work. Such a screen is never filmed, so it costs almost nothing.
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

Turn on HDR for the monitor in System Settings → Displays. With recording on, the app needs Screen Recording permission; reopen it after allowing, and if you build it yourself, sign with your own certificate (see `build.sh`) or macOS forgets the permission each time. Switched on but still not working? Remove the app from the list with **–** and open it again. Nothing is saved or sent anywhere.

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

## It is on, but nothing gets brighter

macOS only opens its extra brightness for something brighter than white. If it is closed, for example after a restart, the app asks with a tiny light in the bottom left corner for a few seconds. The light grows only if needed and goes away as soon as there is room.

- If macOS still refuses, the panel says so. Lowering the screen's brightness a little in System Settings → Displays can help.
- If the app goes off while you want it on, it starts itself again after 10 to 15 seconds.
- `~/Library/Logs/TCL Glow.log` (or `AnyGlow Screen.log`) notes when it went on or off and why. It stays on your Mac and holds no pictures or window names.

## Good to know

- Local AI is Apple's built-in Vision image classifier. It turns white pages down, opens the shadows in dark scenes and lets lights shine in films. The panel shows what it is changing, and **hold to see it without AI** compares. It never changes colour and pauses while super bright is on.
- Black depth darkens near-blacks. The monitor controls its own dimming zones; no app can steer them from here.
- **Super bright**: white goes to the most macOS allows on the monitor, and darker tones are lifted further, up to about 8 times. Hue stays the same, but above 35% pictures look paler and flatter.
- With recording on there is a frame or two of delay. Switch recording off for games and protected video.
