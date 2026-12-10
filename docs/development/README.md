# macDeck developer guide

[Русская версия](README.ru.md)

Everything needed to keep working on macDeck: how the device talks, how the app is put together, how releases and updates work, and what is still open. User-facing docs are in the [main README](../../README.md); plugin docs are in [docs/plugins](../plugins/README.md).

- [Repository layout](#repository-layout)
- [Device protocol (Stream Dock 293S)](#device-protocol-stream-dock-293s)
- [How the app is built](#how-the-app-is-built)
- [Plugin catalog](#plugin-catalog)
- [Building and testing](#building-and-testing)
- [Releasing](#releasing)
- [Updates (Sparkle) and the signing key](#updates-sparkle-and-the-signing-key)
- [Code signing](#code-signing)
- [Removing macDeck completely](#removing-macdeck-completely)
- [Backlog](#backlog)

## Repository layout

| Path | What it is |
|---|---|
| `project.yml` | XcodeGen project, the source of truth. `macDeck.xcodeproj` is generated and not committed |
| `Config/Base.xcconfig` | Shared build settings (ad-hoc signing); optional `Config/Local.xcconfig` is gitignored |
| `macDeck/App` | Lifecycle (`AppDelegate`), menu-bar menu, `DeckController` (profile → device), page auto-switching, side screens, system stats, `AppUpdater` (Sparkle) |
| `macDeck/Device` | HID discovery and I/O, `MiraboxProtocol` packet builders, `DeviceModel` descriptors |
| `macDeck/Rendering` | Key and screen images (`KeyRenderer`), boot logo conversion, SF Symbol catalog |
| `macDeck/Profiles` | `Profile` model and `ProfileStore` (JSON on disk) |
| `macDeck/Actions` | Built-in actions, `ActionRunner`, synthetic keyboard and media keys |
| `macDeck/Plugins` | Plugin manifest, library, installer, catalog, WebSocket server, host, runners (HTML / Node / native), Stream Dock import |
| `macDeck/UI` | SwiftUI windows: editor, inspectors, plugins, settings, pickers |
| `macDeck/Resources` | `Info.plist`, `en.lproj` / `ru.lproj` strings, assets, `PluginCatalog.json` |
| `macDeckTests` | XCTest suite (the test host is the app itself) |
| `Plugins/` | Source of every catalog plugin (from MiraboxSpace, GPL-3.0-or-later); see [Plugins/README.md](../../Plugins/README.md) |
| `Scripts/` | `copy-bundled-plugins.sh` (build phase), `make-dmg.sh`, `make-appcast.sh`, `make-app-icon.swift` |
| `ReleaseNotes/<version>.md` | Notes shown on the GitHub release and in the update window |
| `.github/workflows/build.yml` | CI: tests, per-architecture builds, DMGs, update feeds, release |

## Device protocol (Stream Dock 293S)

Worked out from the vendor SDK (`MiraboxSpace/StreamDock-Device-SDK`: the Python wrapper and strings in `libtransport.dylib`) and confirmed on a real 293S. macDeck does not use `libtransport`.

**Connection**
- USB IDs: vendor `0x5548`, product `0x6670`. HID usage page `0xFFA0`, usage `1`.
- Reports are 512 bytes both ways, no report ID: `IOHIDDeviceSetReport(…, reportID: 0, 512 bytes)`.
- Only one process can own the device. The vendor app (`com.mirabox.streamdock`) must be quit, along with its leftover helper and `node20` plugin processes. macDeck notices the vendor app and offers to quit it.

**Commands** are ASCII, prefixed with `CRT\0\0`, padded with zeros to 512 bytes (`macDeck/Device/MiraboxProtocol.swift`):

| Command | Bytes after `CRT\0\0` | Meaning |
|---|---|---|
| Wake | `DIS` | Turn the display on |
| Brightness | `LIG 00 00 <0–100>` | Backlight percent |
| Clear | `CLE 00 00 00 <slot or FF>` | Clear one slot, or all with `FF` |
| Key image | `BAT <len, big-endian u32> <slot>` | Then the JPEG in raw 512-byte reports |
| Boot logo | `LOG <len, big-endian u32> 01` | Then the raw BGR888 bitmap in raw 512-byte reports; stored in flash |
| Flush | `STP` | Apply what was sent |
| Sleep | `HAN` | Display off |
| Keepalive | `CONNECT` | Sent every 10 seconds |
| Disconnect | `CLE 00 00 DC` | Sent on quit, after clearing all keys |

**Images**
- Keys: 85×85 JPEG. Side screens: 80×80 JPEG. Content is rotated **270° clockwise** to appear upright.
- Boot logo: 854×480 canvas as the user sees it, sent as BGR888.

**Slots** (row 0 is the top, col 0 the left):

```
        col0 col1 col2 col3 col4 | screens
row 0    13   10    7    4    1  |  16
row 1    14   11    8    5    2  |  17
row 2    15   12    9    6    3  |  18
```

`slot = 13 − 3·col + row` for keys, `16 + row` for the side screens (display only, no presses).

**Input**: `ACK\0\0OK\0\0` followed by the key code at byte 9; the key code equals the key's image slot. The 293S sends one event per press (byte 10 is always 0, no separate down/up), so macDeck sends plugins `keyDown` immediately followed by `keyUp`.

**For plugins** the device looks like the vendor app reports it: `type 0`, 6 columns × 3 rows; column 6 is the three side screens.

**Other models.** An Ajazz AKP153 reflashed with Mirabox firmware behaves as a 293S. Adding a model means a new `DeviceModel` (IDs, grid, image sizes, rotation, slot mapping) once its protocol is confirmed.

## How the app is built

- Native Swift (Swift 5 language mode), macOS 12+. Menu-bar app (`LSUIElement`), `NSStatusItem` plus SwiftUI windows (`MenuBarExtra` needs macOS 13).
- System frameworks only (IOKit HID, Network.framework, ImageIO, WebKit), plus one dependency, **Sparkle** (SwiftPM, pinned in `project.yml`).
- Bundle ID `io.github.pluralplay.macdeck`. Data lives in `~/Library/Application Support/macDeck/`: `profile.json`, `icons/`, `bootlogo.png`, `Plugins/` (installed plugins, settings, logs), the downloaded Node.js.
- Startup (`AppDelegate`): updater → profile store → device manager → `DeckController` → plugin library, installer, WebSocket server and host → menu → device start. Under XCTest the delegate returns early, so tests never touch the device, the network or user data.
- **Plugins.** Elgato Stream Deck and Mirabox Stream Dock `.sdPlugin` folders. A WebSocket server on `127.0.0.1` (random port) speaks the Stream Deck SDK protocol. Runners:
  - HTML plugins in a hidden `WKWebView`;
  - Node plugins in `Process`, with Node 20 downloaded on demand;
  - native binaries.

  Property Inspectors are shown in the editor. Built-in actions and plugin actions share one model.
- **Keys, folders, multi-actions** (since 0.4).
  - Every `KeyConfig` has a stable `id` (profiles from 0.3 get one on load). It survives edits, replacing the action in place, swaps and moves; only deleting the key ends it.
  - `Profile.folders` holds folders; a key with `.folder(id)` opens one. Folders never appear in `profile.pages`, so `page(.index(n))`, next/previous and the page list are unaffected. Folders no key reaches are dropped on load.
  - `ProfileStore.folderPath` is the open folder chain (not saved). `currentPage` returns the innermost folder with the synthesized Back key (`KeyConfig.back`) in slot (0,0); that slot is never stored or writable. Page switches clear the path; `reveal(folder:)` jumps to a folder wherever it lives. `viewChanges` fires on profile, page or folder changes and drives redraws and plugin visibility.
  - Replacing or clearing a folder key deletes its folder tree (the editor asks first). `moveKey(from:into:)` / `moveKey(from:toLevel:)` move a key with its ID and plugin context.
  - `.multi([MacroStep])`: steps are `.key(id)` (press that key, wherever it is), `.pause(milliseconds:)` (50–10 000) and `.action` (built-in actions only). `ActionRunner` runs them in order on the main queue; a macro never presses itself or another multi-action, a second press while it runs is ignored, a missing key is skipped.
  - A plugin key pressed by a macro while not on screen first gets `didReceiveSettings`: many Mirabox plugins (the common `utils/common.js` template, e.g. HTTP Request) only learn settings from `willAppear` or that message.
  - **Downgrade:** a profile with folders or multi-actions does not load in 0.3 (it is moved to `profile.json.bak-…` and the default profile is used).

## Plugin catalog

- The catalog is `macDeck/Resources/PluginCatalog.json`: `repository: pluralplay/macDeck`, `branch: main`, one entry per plugin with `path: Plugins/<folder>`, `version` and, for the ones shipped inside the app, `bundled: <folder>`.
- The build phase `Scripts/copy-bundled-plugins.sh` copies only the `bundled` folders into the app. The 63 MB Speed Test and Switch Audio (both Intel-only binaries) stay download-only.
- When the Plugins window opens, the app fetches the catalog from `main` on raw.githubusercontent.com (at most every 10 minutes). If the fetch fails, it keeps the copy it ships with. A fetched catalog is used only if its repository is `pluralplay/macDeck` and every path is under `Plugins/` without `..`.
- Install: from the app's own copy when the catalog version is not newer, otherwise downloaded from the repository (GitHub trees API + raw files).
- **Publishing a plugin update** therefore needs no app release: update the folder in `Plugins/`, bump `version` in both its manifest and `PluginCatalog.json`, push to `main`. Tests check that every entry matches its manifest and that no Windows binaries slip in.

## Building and testing

```sh
brew install xcodegen
xcodegen generate                    # after adding or removing files too
xcodebuild test -scheme macDeck -destination 'platform=macOS' CODE_SIGN_IDENTITY=-
```

- **Snapshot tests** (`ZZSnapshotTests`) are skipped unless `MACDECK_SNAP_DIR` is set (pass `TEST_RUNNER_MACDECK_SNAP_DIR` too). They show windows and write their window numbers to `ids*.txt` in that folder; grab them with `screencapture -x -o -l <id> out.png`. Add `-testLanguage en -testRegion US` for English.
- **Careful:** the test host is the app with the real bundle ID, so test runs write `~/Library/Caches`, `HTTPStorages` and `WebKit` entries for `io.github.pluralplay.macdeck`, the same as an installed macDeck. Do not clean those up while a real copy is installed. Tests must never write to `~/Library/Application Support/macDeck`.
- Never touch the vendor folder `~/Library/Application Support/HotSpot/StreamDock/plugins`; the import only reads it.

## Releasing

1. Set `MARKETING_VERSION` in `project.yml`.
2. Write `ReleaseNotes/<version>.md` (EN + RU). It goes to the top of the GitHub release and into the update window (Markdown).
3. Commit, push `main`, then tag and push: `git tag v<version> && git push origin v<version>`.
4. CI (`build.yml`) on a `v*` tag:
   - runs the tests;
   - builds Release separately for `arm64` and `x86_64` (`CFBundleVersion` = workflow run number) and re-signs each with the self-signed release identity (see [Code signing](#code-signing));
   - checks the signature;
   - packs `macDeck-<v>-apple-silicon.dmg` and `macDeck-<v>-intel.dmg` with `SHA256SUMS.txt`;
   - signs two update feeds, `appcast-apple-silicon.xml` and `appcast-intel.xml`;
   - creates the GitHub release with all of it.
5. Check: download the release, `shasum -a 256 -c SHA256SUMS.txt`, mount each DMG and check version, architecture (`lipo -archs`) and `codesign --verify --deep --strict`.

Pushes to `main` and pull requests run the same build without a release; DMG names then carry the short commit SHA. If a release run must be redone, delete the release and tag on GitHub, retag, push again.

## Updates (Sparkle) and the signing key

- **Since 0.3** the app updates itself with Sparkle 2. Defaults: check daily (`SUEnableAutomaticChecks`), download and install automatically (`SUAutomaticallyUpdate`). Users can change both in *Settings → Updates*; *Check for Updates…* is in the menu-bar menu.
- **Feeds.** Each build reads the feed for its own architecture: `https://github.com/pluralplay/macDeck/releases/latest/download/appcast-apple-silicon.xml` or `…/appcast-intel.xml` (`UpdateFeed` in `AppUpdater.swift`). Sparkle compares `sparkle:version` with `CFBundleVersion`, which is the CI run number, so it always grows.
- **Signing.** Each DMG is signed with an EdDSA (ed25519) key; `Scripts/make-appcast.sh` signs with OpenSSL 3 and writes the feed.
  - The public key is `SUPublicEDKey` in `project.yml`.
  - Sparkle accepts an update if the EdDSA signature checks out, even when the code signature changes (ad-hoc up to 0.3, the self-signed identity from 0.4).
- **The private key** (base64 of the 32-byte seed, the format Sparkle's `generate_keys -x` exports) lives in:
  - the GitHub Actions secret `SPARKLE_PRIVATE_KEY` (used by CI);
  - the owner's login Keychain as a backup: item "macDeck Sparkle private key", service `https://sparkle-project.org`, account `macDeck-ed25519`.

  Read it with `security find-generic-password -s https://sparkle-project.org -a macDeck-ed25519 -w`. Never commit it (`.gitignore` blocks `sparkle_private_key*`).
- **If the key is lost**, installed copies can never accept another update; users would have to reinstall by hand. Keep the Keychain backup (or another offline copy).
  - To rotate: ship a release still signed with the old key whose `SUPublicEDKey` is the new key; sign releases after that with the new key.
- **Accessibility and updates:** macOS ties the Accessibility permission to the app's designated requirement. Ad-hoc builds (up to 0.3) get `cdhash H"…"`, so every update looked like a new app: the old entry stayed switched on in System Settings but no longer matched. From 0.4 releases carry the self-signed identity, so the requirement stays the same across updates. Updating from 0.3 needs one more grant; *Settings → Reset Permission* (`tccutil reset Accessibility io.github.pluralplay.macdeck`) clears a stale entry.

## Code signing

- Ad-hoc (`CODE_SIGN_IDENTITY = -`) by default so anyone can build; Apple Silicon refuses to run unsigned code. Local builds and the CI test step stay ad-hoc.
- **Release identity (since 0.4):** a self-signed code-signing certificate, CN `macDeck Self-Signed`, SHA-1 `A07D6D0AD37DDB664F477040E1053D85BB987B82`, valid until 2036-12-07. Not a Developer ID: Gatekeeper still asks on first launch. Its only job is a stable designated requirement, `identifier "io.github.pluralplay.macdeck" and certificate root = H"a07d6d0a…"` (codesign may write `leaf` instead; for a self-signed certificate both name the same one).
  - CI: secrets `MACOS_SIGNING_P12` (base64 of the .p12) and `MACOS_SIGNING_P12_PASSWORD`. The *Signing identity* step imports them into a temporary keychain; the build is then re-signed with `Scripts/sign-app.sh <app> A07D6D0AD37DDB664F477040E1053D85BB987B82 <keychain>` (pinned by SHA-1, so a different certificate with the same name cannot ship), which signs Sparkle's nested code first and fails unless the requirement names exactly this certificate. Only tag builds are signed (and fail without the secret); pushes to `main` and pull requests stay ad-hoc, so the identity never signs unreleased code. Mention the one-time re-grant in `ReleaseNotes/0.4.md`.
  - Backup in the owner's login Keychain: the identity itself, plus generic passwords under service `macDeck code signing`: account `macDeck-self-signed-p12` (the .p12 password) and `macDeck-self-signed-p12-base64` (the .p12). Restore: `security find-generic-password -s "macDeck code signing" -a macDeck-self-signed-p12-base64 -w | base64 --decode > id.p12`.
  - Losing it is not fatal: a new certificate means users grant Accessibility once more, nothing else. Same for renewing it before 2036.
- No Apple Developer ID yet, so the first launch of a downloaded DMG needs *Open Anyway* or `xattr -dr com.apple.quarantine /Applications/macDeck.app`. Updates installed by Sparkle are not quarantined.
- With a Developer ID later: set it in `Config/Local.xcconfig` locally, and add signing + notarization to CI. Sparkle keeps working because the EdDSA key stays the same.

## Removing macDeck completely

```sh
osascript -e 'tell application id "io.github.pluralplay.macdeck" to quit'
mv /Applications/macDeck.app ~/.Trash/
mv ~/Library/Application\ Support/macDeck ~/.Trash/      # profile, plugins, Node.js
ID=io.github.pluralplay.macdeck
mv ~/Library/Preferences/$ID.plist ~/Library/Caches/$ID ~/Library/HTTPStorages/$ID ~/Library/WebKit/$ID ~/.Trash/ 2>/dev/null
tccutil reset All $ID                                     # permissions (Accessibility etc.)
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u ~/.Trash/macDeck.app
```

If two items with the same name are already in the Trash, `mv` fails with "Directory not empty"; move into a new subfolder of the Trash instead.

## Backlog

Not done yet, roughly in order of value:

- Developer ID with notarization (removes the Gatekeeper prompt).
- Prove the first real update (0.3 → next release) end to end.
- More Mirabox / Ajazz models.
- Plugin hardening:
  - `openUrl`: switch from a denylist to an allowlist (http, https, mailto);
  - inject the plugin connection secret only into the plugin's own file URLs;
  - WebSocket server: check `Origin`, time out connections that never register, cap frame size before registration;
  - pin the catalog to a commit instead of `main`;
  - run `npm install` with `--ignore-scripts`;
  - reject `CodePath` / Property Inspector paths that escape the plugin folder;
  - cap plugin log size; avoid `FileHandle.write` raising on a full disk.
- Plugin updates can race a relaunch between `onWillUpdate` and `library.reload`.
- Device:
  - `IOHIDManagerOpen` opens matched devices even while the vendor app runs;
  - there is no retry when opening fails without the vendor app;
  - the input buffer lifetime is tied to `HIDDevice`, not `IOHIDDevice`.
- Profiles: if moving the `.bak` copy fails, a corrupt file could later overwrite the good one; unused icon files are never cleaned up.
- 12-hour clock in the English locale is tight on the 80 px side screen.
