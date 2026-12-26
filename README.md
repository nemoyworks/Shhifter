# Shhifter

A lightweight, native per-app volume mixer for macOS 26+ built with Swift, SwiftUI Liquid Glass, and Core Audio Process Taps.

<p align="center">
  <img src="docs/shhifter-demo.gif" alt="Shhifter Demo" width="320" />
</p>

<p align="center">
  <img src="docs/shhifter-compact.png" alt="Shhifter Compact Mixer" width="300" />
  &nbsp;&nbsp;&nbsp;
  <img src="docs/shhifter-expanded.png" alt="Shhifter Expanded Output Drawer" width="300" />
</p>

## Features

- **Per-app volume & mute** — Adjust or mute individual apps without installing any virtual audio driver or HAL plugin.
- **Native Liquid Glass UI** — Floating Control Center–style cards using Apple's native SwiftUI Liquid Glass. No Screen Recording permission required.
- **Expandable Sound & Output card** — Switch output devices smoothly inline, just like macOS Control Center.
- **Dynamic menu bar icon** — Smoothly transitions between volume levels, mute, and headphones.
- **Optional Volume HUD** — Replace or complement the system volume overlay (toggleable via right-click on the menu bar icon).
- **Control Center widget & shortcuts** — Open the mixer with `⌃⌥⌘M` or preview the HUD with `⌥⌘V`.
- **Launch at Login** — Available directly from the menu bar right-click menu.

## Requirements

- macOS 26.0 or later
- Apple Silicon (arm64) or Intel Mac with Xcode / Swift 6.2+ to build from source

## Permissions

Shhifter is designed to stay minimal and transparent about permissions:

- **System Audio Recording Only** *(required for per-app volume)* — Used exclusively by Apple's `CoreAudio` Process Taps API (`AudioHardwareCreateProcessTap`) to scale or mute audio for individual apps. **Screen Recording is never requested or used.**
- **Accessibility** *(optional)* — Only needed if you want Shhifter to intercept hardware volume keys (`F11`/`F12`/Mute) and show its own Liquid Glass Volume HUD.

## Build from Source

```bash
./build_app.sh
open build/Shhifter.app
```

The layered app icon source lives in `Resources/Shhifter.icon` and can be opened directly in Apple's **Icon Composer**.

## Support

Shhifter is free and open source under the MIT License.

<!-- Add your Buy Me a Coffee link here once created -->
<!-- [![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-support-FFDD00?logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/YOUR_HANDLE) -->

## License

MIT © [nemoyworks](https://github.com/nemoyworks)
