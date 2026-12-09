# Plugins

The macDeck plugin catalog. The app reads the list from
[`macDeck/Resources/PluginCatalog.json`](../macDeck/Resources/PluginCatalog.json) on `main` and installs plugins from
these folders. Plugins marked *bundled* also ship inside the app and install without a download.

The plugins are copies from [MiraboxSpace/StreamDock-Plugins](https://github.com/MiraboxSpace/StreamDock-Plugins)
at commit `4294529e9725ea3f4a8dc6a44f794b6faff86808` (2026-12-03), licensed under the
GNU General Public License v3.0 or later, © MiraboxSpace. See [LICENSE](../LICENSE) for the full text.
The only change: Windows-only files (`.exe`, `.dll` and the Windows build of `@napi-rs/canvas`) are left out.

| Folder | Upstream path | Runtime | In the app |
|---|---|---|---|
| `com.mirabox.counter.sdPlugin` | `Examples/counter-plugin/com.mirabox.counter.sdPlugin` | HTML | bundled |
| `com.httprequest.streamdock.sdPlugin` | `Plugins/com.httprequest.streamdock.sdPlugin` | HTML | bundled |
| `com.mirabox.streamdock.weather.sdPlugin` | `Plugins/com.mirabox.streamdock.weather.sdPlugin` | HTML | bundled |
| `com.mirabox.streamdock.spotify.sdPlugin` | `Plugins/com.mirabox.streamdock.spotify.sdPlugin` | Node.js | bundled |
| `com.mirabox.streamdock.minecraftstats.sdPlugin` | `Plugins/com.mirabox.streamdock.minecraftstats.sdPlugin` | Node.js | bundled |
| `com.mirabox.streamdock.twitch_live_streaming.sdPlugin` | `Plugins/Twitch` (renamed to its UUID) | Node.js | bundled |
| `com.local.streamdock.layoutviewer.sdPlugin` | `Examples/layout-viewer-plugin/com.local.streamdock.layoutviewer.sdPlugin` | Node.js | bundled |
| `com.mirabox.streamdock.speedTest.sdPlugin` | `Plugins/com.mirabox.streamdock.speedTest.sdPlugin` | Node.js | download (63 MB) |
| `com.mirabox.streamdock.switchAudio.sdPlugin` | `Plugins/StreamdockSwitchAudio/com.mirabox.streamdock.switchAudio.sdPlugin` | native | download |

Speed Test's `librespeed-cli` and Switch Audio are Intel builds; on Apple Silicon they need Rosetta
(`softwareupdate --install-rosetta`).

**Adding or updating a plugin:** put its `.sdPlugin` folder here, add or update its entry in `PluginCatalog.json`
(`"bundled": "<folder>"` to also ship it in the app), and run the tests: they check that every entry matches its
manifest and that no Windows binaries slipped in. Once merged into `main`, everyone sees it in the catalog without
an app update. How to write plugins: [docs/plugins](../docs/plugins/README.md).

---

Каталог плагинов macDeck. Приложение берёт список из `PluginCatalog.json` в ветке `main` и ставит плагины из этих
папок; помеченные *bundled* ещё и встроены в приложение. Это копии из
[MiraboxSpace/StreamDock-Plugins](https://github.com/MiraboxSpace/StreamDock-Plugins) (коммит выше) без файлов для
Windows, лицензия GNU GPL v3.0 или новее, © MiraboxSpace. Новый плагин или новая версия, попавшие в `main`, сразу
появляются в каталоге у всех, без обновления приложения. Как писать плагины:
[docs/plugins](../docs/plugins/README.ru.md).
