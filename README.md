# macDeck

**Open-source macOS app for Mirabox Stream Dock devices** — a native replacement for the vendor "Stream Dock" software.

[English](#english) · [Русский](#русский)

---

## English

macDeck drives Mirabox Stream Dock hardware directly over USB HID — no vendor app, no closed-source driver.

**Status:** early development.

### Planned features
- Native Swift menu-bar app, macOS 12 Monterey and newer (Apple Silicon & Intel)
- Supported device: **Mirabox Stream Dock 293S** (VID `0x5548`, PID `0x6670`); architecture ready for more models
- Pages/profiles, per-key icons and titles, brightness, the three secondary displays
- Built-in actions: open app/URL/file, shell command, hotkey, type text, media keys, switch page
- **Plugin support:** runs Stream Dock (Mirabox) and Elgato Stream Deck SDK plugins (`.sdPlugin`) — HTML/JS plugins and Node.js plugins (Node runtime downloaded on demand)
- English and Russian UI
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

**Статус:** ранняя разработка.

### Что планируется
- Нативное приложение в строке меню на Swift, macOS 12 Monterey и новее (Apple Silicon и Intel)
- Устройство: **Mirabox Stream Dock 293S** (VID `0x5548`, PID `0x6670`); архитектура готова к другим моделям
- Страницы/профили, иконки и подписи на кнопках, яркость, три дополнительных экрана
- Встроенные действия: открыть приложение/ссылку/файл, shell-команда, хоткей, ввод текста, медиаклавиши, переключение страниц
- **Плагины:** запуск плагинов Stream Dock (Mirabox) и Elgato Stream Deck (`.sdPlugin`) — HTML/JS и Node.js (Node скачивается по требованию)
- Интерфейс на английском и русском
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
