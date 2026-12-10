import AppKit

/// What a key does when pressed.
enum ActionConfig: Codable, Equatable {
    case none
    case openApp(path: String)
    case openURL(String)
    case shell(String)
    case hotkey(Hotkey)
    case text(String)
    case media(MediaKey)
    case page(PageTarget)
    /// An action provided by a Stream Deck / Stream Dock plugin.
    case plugin(PluginActionRef)
    /// Opens the folder with this ID (`Profile.folders`).
    case folder(UUID)
    /// Runs the steps in order: a macro made of existing keys, pauses and built-in actions.
    case multi([MacroStep])
}

/// One step of a multi-action.
enum MacroStep: Codable, Equatable {
    /// Presses the key with this `KeyConfig.id`, wherever it lives.
    case key(UUID)
    case pause(milliseconds: Int)
    /// A built-in action copied into the macro (see `ActionConfig.isAllowedInlineStep`).
    case action(ActionConfig)

    static let defaultPause = 500
    static func clampedPause(_ ms: Int) -> Int { min(max(ms, 50), 10_000) }
}

/// One placed instance of a plugin action. `context` is stable for the key's lifetime.
struct PluginActionRef: Codable, Equatable {
    var pluginUUID: String
    var actionUUID: String
    var context: String
    var settings: JSONValue = .object([:])
    var state: Int = 0
}

enum PageTarget: Codable, Hashable {
    case next
    case previous
    case index(Int)
}

enum MediaKey: String, Codable, CaseIterable {
    case playPause, next, previous, volumeUp, volumeDown, mute

    var title: String {
        switch self {
        case .playPause: return L("Play/Pause")
        case .next: return L("Next Track")
        case .previous: return L("Previous Track")
        case .volumeUp: return L("Volume Up")
        case .volumeDown: return L("Volume Down")
        case .mute: return L("Mute")
        }
    }
}

/// A keyboard shortcut: virtual key code plus device-independent modifier flags.
struct Hotkey: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt

    var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers).intersection(.deviceIndependentFlagsMask)
    }

    var displayString: String {
        let f = modifierFlags
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option) { s += "⌥" }
        if f.contains(.shift) { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        return s + (Self.keyNames[keyCode] ?? String(format: "Key %d", keyCode))
    }

    /// ANSI layout names for virtual key codes.
    static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I",
        35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
        46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋", 117: "⌦",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]
}

extension ActionConfig {
    var isPlugin: Bool { if case .plugin = self { return true } else { return false } }

    /// Built-in actions that can be copied into a macro as a step. Plugins take part through keys.
    var isAllowedInlineStep: Bool {
        switch self {
        case .none, .plugin, .multi, .folder: return false
        case .openApp, .openURL, .shell, .hotkey, .text, .media, .page: return true
        }
    }
}
