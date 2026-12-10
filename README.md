<div align="center">

# macDeck

**A native macOS app for Mirabox Stream Dock. No vendor app, no closed drivers.**

[![macOS 12+](https://img.shields.io/badge/macOS-12%2B-black?logo=apple)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)](#building-from-source)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![Apple Silicon & Intel](https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-supported-555)](#requirements)

**English** · [Русский](README.ru.md)

<img src="docs/images/editor-en.png" alt="macDeck editor" width="820">

</div>

---

The vendor's Stream Dock app for Mac is heavy, slow and not built for macOS. macDeck talks to the device directly over USB HID and lives in the menu bar. It is small and fast, speaks your language (English and Russian), and still runs the plugins you already have.

## Supported devices

| Device | Status |
|---|---|
| **Mirabox Stream Dock 293S** (VID `0x5548`, PID `0x6670`) | Supported |
| **Ajazz AKP153** flashed with the Mirabox 293S firmware | Supported, works as a 293S |
| Ajazz AKP153 on its stock firmware | Not supported yet |

macDeck does not flash devices. Reflashing is done with the vendors' own tools and at your own risk. The code is built so other Mirabox models can be added; if you own one and want to help, open an issue.

## What it does

**Keys and pages**
- 15 keys, each with a picture or an SF Symbol plus title, background and text colours
- Unlimited pages; drag keys to rearrange; pages that switch on their own when an app comes to the front
- Folders: a key opens a nested set of keys with a Back key in the corner; folders can hold folders, and keys can be dragged into a folder or back up
- The three small screens next to the keys: clock, date, page, current app, CPU, memory, any text or picture
- Brightness, and a custom boot logo stored in the device itself

**Actions out of the box**
- Open an app, link or file
- Run a shell command
- Press a hotkey or type text
- Media keys: play/pause, next/previous track, volume, mute
- Switch pages
- Multi-actions: one key presses other keys (plugin keys included), types, waits and so on, step by step

**Plugins**
- Runs plugins built for **Elgato Stream Deck** and **Mirabox Stream Dock** (`.sdPlugin`): HTML/JavaScript, Node.js and native ones
- Node.js is downloaded on demand; you don't need to install anything
- Drag an action from the list onto a key; its settings page appears right in the editor
- Install from the built-in catalog, from a `.streamDeckPlugin` file, or import everything from the vendor app in one click
- Seven open-source plugins ship with the app: Weather, Spotify, HTTP Request, Twitch, Minecraft Stats, Counter, Layout Viewer ([details](Plugins/README.md))

Writing your own plugin, or wondering how to install one? See the **[plugin guide](docs/plugins/README.md)**.

## Requirements

- macOS 12 Monterey or newer, Apple Silicon or Intel
- Quit the vendor Stream Dock app first: only one program can own the device at a time
- For hotkeys and typing, allow macDeck in *System Settings → Privacy & Security → Accessibility* (there is a button for it in macDeck Settings)

## Download

Get the DMG for your Mac from the **[latest release](https://github.com/pluralplay/macDeck/releases/latest)**: `macDeck-<version>-apple-silicon.dmg` for M1 and later, `macDeck-<version>-intel.dmg` for Intel. Not sure which? Apple menu → *About This Mac*: "Chip: Apple M…" means Apple Silicon.

The builds are **not signed with an Apple Developer ID yet**, so macOS will refuse to open the app the first time. Open the DMG, drag macDeck to Applications, then either:

- open *System Settings → Privacy & Security*, scroll down and click **Open Anyway** next to macDeck, or
- run once in Terminal: `xattr -dr com.apple.quarantine /Applications/macDeck.app`

After that, macDeck keeps itself up to date (from 0.3 on): it checks for a new version once a day and installs it in the background. Turn this off or check by hand in *Settings → Updates*, or use *Check for Updates…* in the menu-bar menu. Every update is verified against the project's signing key before it is installed.

## Building from source

Building takes a minute:

```sh
brew install xcodegen
git clone https://github.com/pluralplay/macDeck.git
cd macDeck
xcodegen generate
open macDeck.xcodeproj   # then Run, or:
xcodebuild -scheme macDeck -configuration Release build
```

The build is signed ad-hoc by default, so anyone can build it. To sign with your own Developer ID, create `Config/Local.xcconfig` (see the comment in `Config/Base.xcconfig`). Run the tests with `xcodebuild test -scheme macDeck -destination 'platform=macOS'`.

The **[developer guide](docs/development/README.md)** covers the device protocol, the app's structure, releases, updates and the signing key, and what is still open.

## Where your data lives

Everything is in `~/Library/Application Support/macDeck/`: your profile and pages, installed plugins, plugin settings and logs, the downloaded Node.js. Delete the folder to start from scratch.

## Roadmap

- Developer ID signing
- More Mirabox and Ajazz models

## Support the project

macDeck is free and will stay that way. If it saves you time:

- **Star the repository** on GitHub, it really helps people find it
- **Donate USDT**. Send only USDT, and only on the network shown:

| Network | Address |
|---|---|
| BSC (BEP20) | `0x2058cBA2635a32d97A95CFd608992F078c458c07` |
| TRON (TRC20) | `TCAtQugsCKqV3K6QEu6LKQY4vzax5335DV` |

The same addresses, with copy buttons, are in the app's Settings.

## License

[GPL-3.0](LICENSE). The bundled plugins are © MiraboxSpace, GPL-3.0-or-later. Updates are handled by [Sparkle](https://sparkle-project.org) (MIT).

macDeck is not affiliated with Mirabox, HotSpot, Ajazz or Elgato. "Stream Deck" is a trademark of Corsair/Elgato; "Stream Dock" and "AKP153" belong to their respective owners.
