# macDeck

**Open-source macOS app for Mirabox Stream Dock devices** — a native replacement for the vendor "Stream Dock" software.

[English](#english) · [Русский](#русский)

---

## English

macDeck drives Mirabox Stream Dock hardware directly over USB HID — no vendor app, no closed-source driver.

**Status:** early development, works day to day.

### Features
- Native Swift menu-bar app, macOS 12 Monterey and newer (Apple Silicon & Intel)
- Supported device: **Mirabox Stream Dock 293S** (VID `0x5548`, PID `0x6670`); architecture ready for more models
- Pages, pages that switch with the frontmost app, per-key pictures or icon + title, brightness
- The three small screens: clock, date, page, current app, CPU, memory, text or a picture
- Device boot logo, stored in the device
- Built-in actions: open app/URL/file, shell command, hotkey, type text, media keys, switch page
- **Plugins:** runs Stream Dock (Mirabox) and Elgato Stream Deck SDK plugins (`.sdPlugin`) — HTML/JS and Node.js (Node.js downloaded on demand). Drag actions from the list onto keys. A set of open-source plugins is [bundled](Plugins/README.md). [Using and writing plugins](docs/plugins/README.md)
- English and Russian UI

### Planned
- In-app updates (Sparkle)

### Requirements
- macOS 12+
- Quit the vendor Stream Dock app first — only one program can own the device at a time.

### Building
```sh
brew install xcodegen
xcodegen generate
open macDeck.xcodeproj
```

### Support the project
Donation links will appear here.

### License
[GPL-3.0](LICENSE). macDeck is not affiliated with Mirabox, HotSpot or Elgato. "Stream Deck" is a trademark of Corsair/Elgato; "Stream Dock" belongs to its respective owner.

---

## Русский

macDeck управляет устройствами Mirabox Stream Dock напрямую по USB HID — без фирменного приложения и закрытых драйверов.

**Статус:** ранняя разработка, уже пригоден для повседневной работы.

### Возможности
- Нативное приложение в строке меню на Swift, macOS 12 Monterey и новее (Apple Silicon и Intel)
- Устройство: **Mirabox Stream Dock 293S** (VID `0x5548`, PID `0x6670`); архитектура готова к другим моделям
- Страницы, привязка страниц к приложениям, картинка или иконка с подписью на кнопке, яркость
- Три маленьких экрана: часы, дата, страница, текущее приложение, ЦП, память, текст или картинка
- Заставка устройства, хранится в самом устройстве
- Встроенные действия: открыть приложение/ссылку/файл, shell-команда, хоткей, ввод текста, медиаклавиши, переключение страниц
- **Плагины:** запуск плагинов Stream Dock (Mirabox) и Elgato Stream Deck (`.sdPlugin`) — HTML/JS и Node.js (Node.js скачивается по требованию). Действия перетаскиваются из списка на кнопки. Набор открытых плагинов [встроен](Plugins/README.md). [Как подключать и писать плагины](docs/plugins/README.ru.md)
- Интерфейс на английском и русском

### В планах
- Обновления прямо в приложении (Sparkle)

### Требования
- macOS 12+
- Закройте фирменное приложение Stream Dock — устройством может владеть только одна программа.

### Сборка
```sh
brew install xcodegen
xcodegen generate
open macDeck.xcodeproj
```

### Поддержать проект
Ссылки для доната появятся здесь.

### Лицензия
[GPL-3.0](LICENSE). macDeck не связан с Mirabox, HotSpot или Elgato.
