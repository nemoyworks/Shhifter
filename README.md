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

- **Per-app volume & 200% boost** — Adjust or mute individual apps (`0%–200%`) without installing any virtual audio driver or HAL plugin, protected by a real-time soft-knee limiter (`tanh`) to prevent digital clipping. Automatically groups browser and Electron helper processes under one slider.
- **5-band Liquid Glass equalizer** — Real-time vertical biquad faders (`60 Hz`, `230 Hz`, `910 Hz`, `3.6 kHz`, `14 kHz`; `-12 dB` to `+12 dB`) with presets (*Flat*, *Bass*, *Vocal*, *Cinema*, *Night*), scroll-to-adjust, double-click reset, and automatic zero-CPU bypass when untouched.
- **Night Normalizer (`Norm`)** — Per-app real-time loudness normalizer that lifts quiet dialogue and compresses loud peaks for late-night listening.
- **Auto-Ducking on Calls** — Automatically lowers other apps to `35%` while Zoom, Discord, FaceTime, Microsoft Teams, Slack, Telegram, Signal, Skype, or Webex is outputting audio, and restores them when the call ends.
- **L/R Balance, `Mono`, and `Solo`** — Per-app stereo panning, stereo-to-mono mixdown, and one-tap Solo mode (temporarily mutes other apps and restores their previous mute states).
- **Live VU Meter & Per-Device Profiles** — Live 3-bar level indicator next to active apps, plus saved volume, balance, mono, normalizer, and EQ profiles per output device (AirPods, MacBook Speakers, HDMI, USB DAC).
- **Scroll-to-adjust** — Scroll with a trackpad or mouse wheel over any card, EQ fader, the Volume HUD, or the menu bar icon to smoothly adjust levels.
- **Native Clear Liquid Glass UI** — Floating Control Center–style cards using Apple's native SwiftUI Liquid Glass with adaptive contrast over both dark wallpapers and light windows. No Screen Recording permission required.
- **Expandable Sound & Output card** — Switch output devices smoothly inline, just like macOS Control Center.
- **Dynamic menu bar icon & Optional Volume HUD** — Smoothly transitions between volume levels, mute, and headphones, with an optional F11/F12 Volume HUD replacement.
- **Control Center widget & shortcuts** — Open the mixer with `⌃⌥⌘M`, preview the HUD with `⌥⌘V`, or hide/reset apps from the menu bar & context menus.
- **Full VoiceOver & 12 Languages** — Complete VoiceOver accessibility for every slider and control, localized in English, Ukrainian, Russian, German, French, Spanish, Italian, Portuguese (Brazil), Japanese, Korean, Simplified Chinese, and Polish.

## Installation

1. Download **`Shhifter-1.1.0-macOS.dmg`** from [GitHub Releases](https://github.com/nemoyworks/Shhifter/releases/latest).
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
swift test
./build_app.sh
open build/Shhifter.app
```

The layered app icon source lives in `Resources/Shhifter.icon` and can be opened directly in Apple's **Icon Composer**.

## Support

Shhifter is free and open source under the MIT License. If you find it useful and want to support future macOS utilities (and an Apple Developer ID for notarization), you can buy me a coffee on Ko-fi:

[![Support on Ko-fi](https://img.shields.io/badge/Support_on_Ko--fi-FF5E5B?style=flat-square&logo=ko-fi&logoColor=white)](https://ko-fi.com/nemoyworks)

## License

MIT © [nemoyworks](https://github.com/nemoyworks)
