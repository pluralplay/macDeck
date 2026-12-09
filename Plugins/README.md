# Bundled plugins

These plugins ship inside macDeck and install from the Plugins window without a download.
They are unmodified copies from [MiraboxSpace/StreamDock-Plugins](https://github.com/MiraboxSpace/StreamDock-Plugins)
at commit `4294529e9725ea3f4a8dc6a44f794b6faff86808` (2026-12-03), licensed under the
GNU General Public License v3.0 or later, © MiraboxSpace. See [LICENSE](../LICENSE) for the full text.

| Folder | Upstream path | Runtime |
|---|---|---|
| `com.mirabox.counter.sdPlugin` | `Examples/counter-plugin/com.mirabox.counter.sdPlugin` | HTML |
| `com.httprequest.streamdock.sdPlugin` | `Plugins/com.httprequest.streamdock.sdPlugin` | HTML |
| `com.mirabox.streamdock.weather.sdPlugin` | `Plugins/com.mirabox.streamdock.weather.sdPlugin` | HTML |
| `com.mirabox.streamdock.spotify.sdPlugin` | `Plugins/com.mirabox.streamdock.spotify.sdPlugin` | Node.js |
| `com.mirabox.streamdock.minecraftstats.sdPlugin` | `Plugins/com.mirabox.streamdock.minecraftstats.sdPlugin` | Node.js |
| `com.mirabox.streamdock.twitch_live_streaming.sdPlugin` | `Plugins/Twitch` (renamed to its UUID) | Node.js |
| `com.local.streamdock.layoutviewer.sdPlugin` | `Examples/layout-viewer-plugin/com.local.streamdock.layoutviewer.sdPlugin` | Node.js |

Other upstream plugins are not bundled: they are Windows-only, Intel-only binaries, need a build step,
or are very large (Speed Test). Speed Test and Switch Audio can still be downloaded from the catalog.

To add a plugin here: copy its `.sdPlugin` folder, add an entry with `"bundled": "<folder>"` to
`macDeck/Resources/PluginCatalog.json`, and run the tests (`BundledPluginsTests` checks that every
bundled entry matches its manifest). How to write plugins: [docs/plugins](../docs/plugins/README.md).

---

Эти плагины поставляются вместе с macDeck и ставятся из окна «Плагины» без скачивания. Это неизменённые
копии из [MiraboxSpace/StreamDock-Plugins](https://github.com/MiraboxSpace/StreamDock-Plugins) (коммит выше),
лицензия GNU GPL v3.0 или новее, © MiraboxSpace. Как писать плагины: [docs/plugins](../docs/plugins/README.ru.md).
