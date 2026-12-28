<p align="center">
  <img src="docs/shhifter-icon.png" alt="Shhifter Icon" width="112" />
</p>

<h1 align="center">Shhifter</h1>

<p align="center">
  A lightweight, native per-app volume mixer for macOS 26+ built with Swift, SwiftUI Liquid Glass, and Core Audio Process Taps.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%2B-black?style=flat-square&logo=apple" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.2" />
  <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" />
</p>

<br />

| Mixer | Output Switcher | Live Demo |
| :---: | :---: | :---: |
| <img src="docs/shhifter-compact.png" alt="Shhifter Compact Mixer" width="260" /> | <img src="docs/shhifter-expanded.png" alt="Shhifter Expanded Output Drawer" width="260" /> | <img src="docs/shhifter-demo.gif" alt="Shhifter Demo" width="260" /> |

## Features

- **Per-app volume & mute** — Adjust or mute individual apps without installing any virtual audio driver or HAL plugin (automatically groups browser/Electron helper processes under one slider).
- **Scroll-to-adjust** — Scroll with a trackpad or mouse wheel over any card, the Volume HUD, or the menu bar icon to smoothly adjust volume.
- **Native Liquid Glass UI** — Floating Control Center–style cards using Apple's native SwiftUI Liquid Glass. No Screen Recording permission required.
- **Expandable Sound & Output card** — Switch output devices smoothly inline, just like macOS Control Center.
- **Dynamic menu bar icon** — Smoothly transitions between volume levels, mute, and headphones.
- **Optional Volume HUD** — Replace or complement the system volume overlay (toggleable via right-click on the menu bar icon).
- **Control Center widget & shortcuts** — Open the mixer with `⌃⌥⌘M` or preview the HUD with `⌥⌘V`.
- **Launch at Login** — Available directly from the menu bar right-click menu.

## Installation

1. Download **`Shhifter-1.0.1-macOS.dmg`** from [GitHub Releases](https://github.com/nemoyworks/Shhifter/releases/latest).
2. Open the `.dmg` and drag **Shhifter** into **Applications**.
3. Because Shhifter is an independent open-source app and isn't Apple-notarized yet, macOS Gatekeeper may block it on first launch. To open it:
   - Run once in Terminal:
     ```bash
     xattr -cr /Applications/Shhifter.app
     ```
   - Or go to **System Settings → Privacy & Security** and click **Open Anyway**.

## Requirements

- macOS 26.0 or later (Apple Silicon)
- Xcode / Swift 6.2+ (only if building from source)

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

Shhifter is free and open source under the MIT License. If you find it useful and want to support future macOS utilities (and an Apple Developer ID for notarization), you can buy me a coffee on Ko-fi:

[![Support on Ko-fi](https://img.shields.io/badge/Support_on_Ko--fi-FF5E5B?style=flat-square&logo=ko-fi&logoColor=white)](https://ko-fi.com/nemoyworks)

## License

MIT © [nemoyworks](https://github.com/nemoyworks)
