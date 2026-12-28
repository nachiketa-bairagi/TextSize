# TextSize

**Bigger or smaller everything on your external monitor, with one slider.**

macOS offers few scaling choices on many 1080p monitors. TextSize sits in the menu bar and lets you pick from five sizes, from 1920 × 1080 to 1280 × 720, in HiDPI for smoother text. It also aims to keep your screen arrangement when you change size.

## Build and install
1. Install Apple's tools: `xcode-select --install`
2. In this folder run: `bash build.sh`
3. Drag TextSize onto Applications, then open it and use **Aa** in the menu bar.

## Limits
- It creates a virtual screen and mirrors your monitor to it.
- It relies on undocumented macOS features, so an update may break it.
- The app is not notarized by Apple.
- Sizes are fixed for 16:9, 1080p monitors.

## The problem
Some MacBook Neo users report limited scaling on external monitors:
text is too small, and the other resolutions look blurry or too big.
TextSize adds in-between HiDPI sizes using a virtual screen.

![TextSize menu](screenshot.png)

## Known issues
- The screen arrangement may reset when the size changes.
- Tested only on my own setup: MacBook Neo with a 1080p monitor.
