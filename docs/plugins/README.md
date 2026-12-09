# Plugins

[Русская версия](README.ru.md)

macDeck runs plugins written for the **Elgato Stream Deck SDK** and for **Mirabox Stream Dock**. A plugin is a folder named `<uuid>.sdPlugin` with a `manifest.json`, the plugin code and its images. The same folder works in all three apps, as long as the plugin supports macOS.

- [Installing plugins](#installing-plugins)
- [Using plugins](#using-plugins)
- [Writing a plugin](#writing-a-plugin)
- [Reference](#reference)
- [Troubleshooting](#troubleshooting)

## Installing plugins

Open **Plugins…** from the macDeck menu bar icon, or **More Plugins…** at the bottom of the editor's action list.

| Way | How |
|---|---|
| **Catalog** | The *Catalog* tab. The list and the plugins come from this repository's [`Plugins`](../../Plugins) folder and refresh each time you open the window. Most plugins also ship inside macDeck and install without a download; a newer version in the repository is downloaded. |
| **File** | Double-click a `.streamDeckPlugin` file, drag it (or a `.sdPlugin` folder) onto the Plugins window, or use *Install from File…*. |
| **From Stream Dock** | *Import from Stream Dock…* copies plugins already installed in the vendor app. The vendor's folder is only read, never changed. |
| **By hand** | Copy a `.sdPlugin` folder to `~/Library/Application Support/macDeck/Plugins/` and reopen the Plugins window. |

Installing a newer version of the same plugin replaces the old one (the running copy is stopped first). *Uninstall* moves the folder to the Trash.

Plugins that need Node.js get it automatically: on first use macDeck downloads the Node.js version the plugin asks for from nodejs.org (checksum-verified) into `~/Library/Application Support/macDeck/Runtimes/`, and runs `npm install` if the plugin has a `package.json` without `node_modules`.

## Using plugins

The editor's right-hand list shows built-in actions and, below them, every installed plugin (with a **Plugin** badge) and its actions.

1. **Drag** an action onto a key, or select a key and **double-click** the action.
2. The key's settings appear under the device: on the left its background and title colours, on the right the plugin's own settings page (its *Property Inspector*).
3. Press the key on the device. The plugin draws the key itself: picture, title, state.

A plugin runs only while at least one of its actions is on a key, on any page, and stops when the last one is removed. Settings are saved per key in your macDeck profile; settings shared by all keys of a plugin (logins, API keys) are saved in `~/Library/Application Support/macDeck/PluginSettings/`.

Some plugins open a separate window for setup or sign-in (for example Spotify). macDeck opens such windows over the editor; web links open in your browser.

## Writing a plugin

A working example lives in [`example/com.macdeck.example.counter.sdPlugin`](example/com.macdeck.example.counter.sdPlugin): a key that counts presses, with a Property Inspector to set the step and reset the count. Copy it, change the UUIDs, and build from there. macDeck's test suite runs this example, so it stays correct.

### 1. Folder layout

```
com.example.myplugin.sdPlugin/
├── manifest.json
├── plugin.html            ← the plugin (or plugin/index.js for Node.js)
├── inspector.html         ← settings page shown in the editor (optional)
├── en.json, ru.json, …    ← translations (optional)
└── images/
    ├── icon.png, icon@2x.png       ← plugin icon (28×28 / 56×56)
    ├── action.png, action@2x.png   ← action icon in the list (20×20 / 40×40)
    └── key.png, key@2x.png         ← default key image (72×72 / 144×144)
```

The folder name should be the plugin UUID plus `.sdPlugin`. Image paths in the manifest have no extension; macDeck looks for `@2x.png`, `.png`, `.jpg`, `.svg`, `.gif` and `.webp`.

### 2. manifest.json

```json
{
  "UUID": "com.example.myplugin",
  "Name": "My Plugin",
  "Version": "1.0.0",
  "Author": "You",
  "Description": "What it does.",
  "Icon": "images/icon",
  "CodePath": "plugin.html",
  "SDKVersion": 2,
  "OS": [{ "Platform": "mac", "MinimumVersion": "12" }],
  "Actions": [
    {
      "UUID": "com.example.myplugin.hello",
      "Name": "Hello",
      "Tooltip": "Shown when hovering the action",
      "Icon": "images/action",
      "PropertyInspectorPath": "inspector.html",
      "Controllers": ["Keypad"],
      "States": [{ "Image": "images/key", "TitleAlignment": "middle" }]
    }
  ]
}
```

| Field | Notes |
|---|---|
| `UUID` | Reverse-DNS, unique. Action UUIDs usually start with it. If missing, the folder name is used. |
| `CodePath` / `CodePathMac` | `.html` runs in a web view, `.js` runs with Node.js, anything else is started as a Mac executable. `CodePathMac` wins on a Mac. |
| `OS` | Must include `mac`, or the plugin is not offered. |
| `Nodejs.Version` | For `.js` plugins: the Node.js major version, e.g. `"20"` (default 20). |
| `PropertyInspectorPath` | Per action or for the whole plugin. |
| `Controllers` | `Keypad` (or none) to appear for keys. Actions only for `Encoder`/knobs are hidden: the 293S has no knobs. |
| `States` | One or two states. With two states the key toggles on each press unless `DisableAutomaticStates` is `true`. |
| `VisibleInActionsList` | `false` hides an action from the list. |

### 3. Connecting

When the plugin starts, macDeck calls the global function `connectElgatoStreamDeckSocket(port, pluginUUID, registerEvent, info)`. Stream Dock's names `connectSocket`, `connectSDSocket` and `connectMiraBoxSDSocket` work too.

- **HTML plugin:** define the function in the page; it is called after the page loads.
- **Node.js plugin:** read the same values from the command line: `-port 1234 -pluginUUID … -registerEvent registerPlugin -info '{…}'`.

Open a WebSocket to `ws://127.0.0.1:<port>` and register first:

```js
ws.send(JSON.stringify({ event: registerEvent, uuid: pluginUUID }));
```

Nothing else is accepted until a connection registers. `info` is JSON with `application` (`platform: "mac"`, `language`, `version`), `plugin` (`uuid`, `version`) and `devices` (one 6×3 device, like Stream Dock reports the 293S).

### 4. Events your plugin receives

| Event | When |
|---|---|
| `willAppear` / `willDisappear` | A key with your action becomes visible or hidden (page change, key edited). `payload.settings` holds the key's settings. |
| `keyDown`, then `keyUp` | The key is pressed. The 293S reports one event per press, so both arrive together: react to `keyDown`. |
| `didReceiveSettings` | The key's settings changed in the Property Inspector. |
| `didReceiveGlobalSettings` | Reply to `getGlobalSettings`, or after the Property Inspector changed them. |
| `sendToPlugin` | A message from your Property Inspector. |
| `propertyInspectorDidAppear` / `…DidDisappear` | The key's settings page opened or closed. |
| `applicationDidLaunch` / `…DidTerminate` | For apps listed in `ApplicationsToMonitor.mac` (bundle IDs). |
| `systemDidWakeUp`, `deviceDidConnect`, `deviceDidDisconnect`, `titleParametersDidChange` | As in the Stream Deck SDK. |

Every message has `event`, and key events also `action`, `context` (identifies the key) and `payload` (`settings`, `coordinates`, `state`).

### 5. Commands your plugin sends

```js
const send = (event, context, payload) => ws.send(JSON.stringify({ event, context, payload }));

send("setTitle", context, { title: "42" });
send("setImage", context, { image: "data:image/png;base64,…" });
send("setState", context, { state: 1 });
send("setSettings", context, { count: 3 });   // saved in the profile
send("getSettings", context);
send("showOk", context);                       // or "showAlert"
ws.send(JSON.stringify({ event: "setGlobalSettings", context: pluginUUID, payload: { token: "…" } }));
ws.send(JSON.stringify({ event: "getGlobalSettings", context: pluginUUID }));
ws.send(JSON.stringify({ event: "openUrl", payload: { url: "https://example.com" } }));
ws.send(JSON.stringify({ event: "logMessage", payload: { message: "hello" } }));
send("sendToPropertyInspector", context, { anything: true });
```

`setImage` accepts PNG, JPEG, GIF, WebP or BMP data URLs, SVG (data URL or raw `<svg>` markup) and paths to image files inside the plugin folder. Sending `setImage` without an image, or `setTitle` without a title, restores the default. Keys on the 293S are 85×85 pixels; 72×72 and 144×144 images are scaled.

### 6. Property Inspector

The settings page is a normal HTML page shown in the key's settings. macDeck calls `connectElgatoStreamDeckSocket(port, context, "registerPropertyInspector", info, actionInfo)` in it. The second argument is the key's `context`; `actionInfo` is JSON with `action` and `payload.settings`. Register with `{ event, uuid: context }`, then:

- `setSettings` / `getSettings` with `context` to edit the key's settings (the plugin gets `didReceiveSettings`);
- `sendToPlugin` with `action` and `context` to talk to the plugin;
- `setGlobalSettings` / `getGlobalSettings` for plugin-wide values.

The page height follows its content. `window.open` with a page from the plugin folder opens a macDeck window whose `window.opener` is the inspector, which is handy for sign-in dialogs. Links to `http`, `https` and `mailto` open in the browser.

### 7. Translations

Put `en.json`, `ru.json`, `de.json`, … next to `manifest.json`:

```json
{ "Name": "Мой плагин", "Description": "…",
  "com.example.myplugin.hello": { "Name": "Привет", "Tooltip": "…" } }
```

macDeck picks the file for the app's language, then falls back to the manifest.

### 8. Trying it out and packaging

1. Copy the folder to `~/Library/Application Support/macDeck/Plugins/`, or drag it onto the Plugins window.
2. Put the action on a key. After editing the code, reinstall the folder to restart the plugin.
3. Read the log: `~/Library/Application Support/macDeck/Logs/<plugin uuid>.log`. It collects the plugin's output, `console.log` from web views and `logMessage`.

To share a plugin, zip the folder (the zip must contain `<uuid>.sdPlugin/` at its top) and rename it to `.streamDeckPlugin`:

```sh
ditto -c -k --keepParent com.example.myplugin.sdPlugin com.example.myplugin.streamDeckPlugin
```

## Reference

**Where things are**

| Path in `~/Library/Application Support/macDeck/` | Contents |
|---|---|
| `Plugins/` | Installed plugins |
| `PluginSettings/` | Plugin-wide (global) settings |
| `Runtimes/` | Downloaded Node.js |
| `Logs/` | One log per plugin |

**Not supported yet:** multi-actions, profiles switching (`switchToProfile`), knobs, touch strips and their events (`setFeedback`, `dialRotate`, …), drawing on the 293S's three small screens, Windows-only plugins (`.exe`, `.dll`).

## Troubleshooting

- **A plugin is not in the action list.** Its manifest has no `mac` in `OS`, it runs only Windows code, or all its actions are knob-only. The Plugins window marks such plugins *Unsupported*.
- **The key stays blank or the status says "Failed".** Read the plugin's log (see above). Node.js plugins need an internet connection the first time, for Node.js and `npm install`.
- **A native plugin does not start.** It may be built for Intel only; install Rosetta (`softwareupdate --install-rosetta`).
- **Settings page shows nothing to set up.** Some plugins expect a sign-in window; it opens over the editor. If it doesn't, check the log.
