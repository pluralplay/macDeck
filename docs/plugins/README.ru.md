# Плагины

[English version](README.md)

macDeck запускает плагины, написанные для **Elgato Stream Deck SDK** и для **Mirabox Stream Dock**. Плагин — это папка `<uuid>.sdPlugin` с файлом `manifest.json`, кодом и картинками. Одна и та же папка работает во всех трёх программах, если плагин поддерживает macOS.

- [Установка плагинов](#установка-плагинов)
- [Как пользоваться](#как-пользоваться)
- [Как написать плагин](#как-написать-плагин)
- [Справка](#справка)
- [Если что-то не работает](#если-что-то-не-работает)

## Установка плагинов

Откройте **Плагины…** в меню значка macDeck в строке меню или нажмите **Ещё плагины…** внизу списка действий в редакторе.

| Способ | Как |
|---|---|
| **Каталог** | Вкладка «Каталог». Список и сами плагины берутся из папки [`Plugins`](../../Plugins) этого репозитория и обновляются при каждом открытии окна. Большинство плагинов уже встроено в macDeck и ставится без скачивания; если в репозитории версия новее, она скачивается. |
| **Файл** | Дважды щёлкните файл `.streamDeckPlugin`, перетащите его (или папку `.sdPlugin`) в окно «Плагины» или нажмите «Установить из файла…». |
| **Из Stream Dock** | «Импорт из Stream Dock…» копирует плагины, уже установленные в фирменном приложении. Его папка только читается и не меняется. |
| **Вручную** | Скопируйте папку `.sdPlugin` в `~/Library/Application Support/macDeck/Plugins/` и заново откройте окно «Плагины». |

Установка более новой версии того же плагина заменяет старую; работающая копия перед этим останавливается. «Удалить…» перемещает папку в Корзину.

Плагинам на Node.js он ставится сам: при первом использовании macDeck скачивает нужную версию Node.js с nodejs.org (с проверкой контрольной суммы) в `~/Library/Application Support/macDeck/Runtimes/` и выполняет `npm install`, если у плагина есть `package.json`, но нет `node_modules`.

## Как пользоваться

Справа в редакторе — список действий: сначала встроенные, ниже каждый установленный плагин (с бейджем **Плагин**) и его действия.

1. **Перетащите** действие на кнопку или выберите кнопку и **дважды щёлкните** действие.
2. Под панелью появятся настройки кнопки: слева цвет фона и подписи, справа страница настроек самого плагина (*Property Inspector*).
3. Нажмите кнопку на устройстве. Картинку, подпись и состояние кнопки рисует плагин.

Плагин работает, только пока хотя бы одно его действие стоит на кнопке (на любой странице), и останавливается, когда убрано последнее. Настройки каждой кнопки хранятся в профиле macDeck, а общие настройки плагина (вход, ключи API) — в `~/Library/Application Support/macDeck/PluginSettings/`.

Некоторые плагины открывают отдельное окно для настройки или входа (например, Spotify). macDeck открывает такие окна поверх редактора, а ссылки на сайты — в браузере.

## Как написать плагин

Рабочий пример лежит в [`example/com.macdeck.example.counter.sdPlugin`](example/com.macdeck.example.counter.sdPlugin): кнопка считает нажатия, а на странице настроек можно задать шаг и сбросить счёт. Скопируйте его, поменяйте UUID и дорабатывайте. Тесты macDeck запускают этот пример, так что он всегда рабочий.

### 1. Структура папки

```
com.example.myplugin.sdPlugin/
├── manifest.json
├── plugin.html            ← сам плагин (или plugin/index.js для Node.js)
├── inspector.html         ← страница настроек в редакторе (необязательно)
├── en.json, ru.json, …    ← переводы (необязательно)
└── images/
    ├── icon.png, icon@2x.png       ← иконка плагина (28×28 / 56×56)
    ├── action.png, action@2x.png   ← иконка действия в списке (20×20 / 40×40)
    └── key.png, key@2x.png         ← картинка кнопки по умолчанию (72×72 / 144×144)
```

Папка называется как UUID плагина плюс `.sdPlugin`. Пути к картинкам в манифесте пишутся без расширения: macDeck ищет `@2x.png`, `.png`, `.jpg`, `.svg`, `.gif` и `.webp`.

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

| Поле | Пояснение |
|---|---|
| `UUID` | В обратной доменной записи, уникальный. UUID действий обычно начинаются с него. Если поля нет, берётся имя папки. |
| `CodePath` / `CodePathMac` | `.html` запускается в веб-представлении, `.js` — в Node.js, всё остальное — как программа для Mac. На Mac `CodePathMac` важнее. |
| `OS` | Должен содержать `mac`, иначе плагин не предлагается. |
| `Nodejs.Version` | Для плагинов на `.js`: основная версия Node.js, например `"20"` (по умолчанию 20). |
| `PropertyInspectorPath` | У действия или у всего плагина. |
| `Controllers` | `Keypad` (или ничего), чтобы действие было доступно для кнопок. Действия только для `Encoder`/крутилок скрыты: у 293S крутилок нет. |
| `States` | Одно или два состояния. С двумя кнопка переключается при каждом нажатии, если не указано `DisableAutomaticStates: true`. |
| `VisibleInActionsList` | `false` прячет действие из списка. |

### 3. Подключение

При запуске плагина macDeck вызывает глобальную функцию `connectElgatoStreamDeckSocket(port, pluginUUID, registerEvent, info)`. Имена из Stream Dock — `connectSocket`, `connectSDSocket` и `connectMiraBoxSDSocket` — тоже работают.

- **Плагин на HTML:** объявите функцию на странице, она вызывается после загрузки.
- **Плагин на Node.js:** те же значения приходят в командной строке: `-port 1234 -pluginUUID … -registerEvent registerPlugin -info '{…}'`.

Откройте WebSocket на `ws://127.0.0.1:<port>` и первым делом зарегистрируйтесь:

```js
ws.send(JSON.stringify({ event: registerEvent, uuid: pluginUUID }));
```

До регистрации соединение ничего не может делать. `info` — это JSON с `application` (`platform: "mac"`, `language`, `version`), `plugin` (`uuid`, `version`) и `devices` (одно устройство 6×3 — так Stream Dock описывает 293S).

### 4. События, которые получает плагин

| Событие | Когда |
|---|---|
| `willAppear` / `willDisappear` | Кнопка с вашим действием появилась или скрылась (смена страницы, правка кнопки). В `payload.settings` — настройки кнопки. |
| `keyDown`, затем `keyUp` | Кнопку нажали. 293S сообщает одно событие на нажатие, поэтому оба приходят сразу: реагируйте на `keyDown`. |
| `didReceiveSettings` | Настройки кнопки изменились на странице настроек. |
| `didReceiveGlobalSettings` | Ответ на `getGlobalSettings` или после изменения со страницы настроек. |
| `sendToPlugin` | Сообщение от страницы настроек. |
| `propertyInspectorDidAppear` / `…DidDisappear` | Страница настроек кнопки открылась или закрылась. |
| `applicationDidLaunch` / `…DidTerminate` | Для приложений из `ApplicationsToMonitor.mac` (bundle ID). |
| `systemDidWakeUp`, `deviceDidConnect`, `deviceDidDisconnect`, `titleParametersDidChange` | Как в Stream Deck SDK. |

У каждого сообщения есть `event`, а у событий кнопок ещё `action`, `context` (идентификатор кнопки) и `payload` (`settings`, `coordinates`, `state`).

### 5. Команды, которые отправляет плагин

```js
const send = (event, context, payload) => ws.send(JSON.stringify({ event, context, payload }));

send("setTitle", context, { title: "42" });
send("setImage", context, { image: "data:image/png;base64,…" });
send("setState", context, { state: 1 });
send("setSettings", context, { count: 3 });   // сохраняется в профиле
send("getSettings", context);
send("showOk", context);                       // или "showAlert"
ws.send(JSON.stringify({ event: "setGlobalSettings", context: pluginUUID, payload: { token: "…" } }));
ws.send(JSON.stringify({ event: "getGlobalSettings", context: pluginUUID }));
ws.send(JSON.stringify({ event: "openUrl", payload: { url: "https://example.com" } }));
ws.send(JSON.stringify({ event: "logMessage", payload: { message: "hello" } }));
send("sendToPropertyInspector", context, { anything: true });
```

`setImage` принимает data URL с PNG, JPEG, GIF, WebP или BMP, SVG (data URL или сам текст `<svg>`) и пути к картинкам внутри папки плагина. `setImage` без картинки и `setTitle` без подписи возвращают вид по умолчанию. Кнопки 293S — 85×85 пикселей, картинки 72×72 и 144×144 масштабируются.

### 6. Страница настроек (Property Inspector)

Это обычная HTML-страница, которая показывается в настройках кнопки. macDeck вызывает в ней `connectElgatoStreamDeckSocket(port, context, "registerPropertyInspector", info, actionInfo)`. Второй аргумент — `context` кнопки, `actionInfo` — JSON с `action` и `payload.settings`. Зарегистрируйтесь через `{ event, uuid: context }`, дальше:

- `setSettings` / `getSettings` с `context` — менять настройки кнопки (плагин получит `didReceiveSettings`);
- `sendToPlugin` с `action` и `context` — сообщение плагину;
- `setGlobalSettings` / `getGlobalSettings` — общие настройки плагина.

Высота страницы подстраивается под содержимое. `window.open` со страницей из папки плагина открывает окно macDeck, у которого `window.opener` — страница настроек; так удобно делать окна входа. Ссылки `http`, `https` и `mailto` открываются в браузере.

### 7. Переводы

Положите `en.json`, `ru.json`, `de.json` и т. д. рядом с `manifest.json`:

```json
{ "Name": "Мой плагин", "Description": "…",
  "com.example.myplugin.hello": { "Name": "Привет", "Tooltip": "…" } }
```

macDeck берёт файл для языка приложения, а если его нет — значения из манифеста.

### 8. Проверка и упаковка

1. Скопируйте папку в `~/Library/Application Support/macDeck/Plugins/` или перетащите её в окно «Плагины».
2. Поставьте действие на кнопку. После правки кода установите папку заново, чтобы перезапустить плагин.
3. Смотрите лог: `~/Library/Application Support/macDeck/Logs/<uuid плагина>.log`. В нём вывод плагина, `console.log` из веб-страниц и `logMessage`.

Чтобы поделиться плагином, упакуйте папку в zip (в архиве наверху должна быть `<uuid>.sdPlugin/`) и смените расширение на `.streamDeckPlugin`:

```sh
ditto -c -k --keepParent com.example.myplugin.sdPlugin com.example.myplugin.streamDeckPlugin
```

## Справка

**Где что лежит**

| Путь в `~/Library/Application Support/macDeck/` | Что там |
|---|---|
| `Plugins/` | Установленные плагины |
| `PluginSettings/` | Общие (глобальные) настройки плагинов |
| `Runtimes/` | Скачанный Node.js |
| `Logs/` | По логу на каждый плагин |

**Пока не поддерживается:** мульти-действия, переключение профилей (`switchToProfile`), крутилки, сенсорные полосы и их события (`setFeedback`, `dialRotate` и др.), рисование на трёх маленьких экранах 293S, плагины только для Windows (`.exe`, `.dll`).

## Если что-то не работает

- **Плагина нет в списке действий.** В манифесте нет `mac` в `OS`, у плагина только код для Windows или все его действия — для крутилок. В окне «Плагины» такие плагины помечены «Не поддерживается».
- **Кнопка пустая или в статусе «Ошибка».** Посмотрите лог плагина (см. выше). Плагинам на Node.js при первом запуске нужен интернет — для Node.js и `npm install`.
- **Программа-плагин не запускается.** Возможно, она собрана только под Intel — установите Rosetta (`softwareupdate --install-rosetta`).
- **На странице настроек нечего настраивать.** Некоторые плагины ждут окно входа, оно открывается поверх редактора. Если не открылось — смотрите лог.
