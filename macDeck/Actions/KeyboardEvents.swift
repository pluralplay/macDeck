import AppKit
import ApplicationServices

/// Asks for Accessibility at most once per launch; afterwards only checks.
final class AccessibilityGate {
    private let check: (_ prompt: Bool) -> Bool
    private var prompted = false

    init(check: @escaping (_ prompt: Bool) -> Bool) { self.check = check }

    /// True when trusted. The first untrusted call shows the system dialog.
    func allow() -> Bool {
        if check(false) { return true }
        if prompted { return false }
        prompted = true
        return check(true)
    }
}

/// Synthesized keyboard input. All of it needs Accessibility permission.
enum KeyboardEvents {
    /// True when trusted; with `prompt`, also shows the system dialog.
    @discardableResult
    static func ensureAccessibility(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static let gate = AccessibilityGate(check: { ensureAccessibility(prompt: $0) })

    /// UTF-16 units grouped per user-visible character, so emoji stay whole.
    static func typingChunks(_ text: String) -> [[UInt16]] {
        text.map { Array(String($0).utf16) }
    }

    static func post(_ hotkey: Hotkey) {
        guard gate.allow() else { return }
        let src = CGEventSource(stateID: .hidSystemState)
        var flags = CGEventFlags()
        let m = hotkey.modifierFlags
        if m.contains(.command) { flags.insert(.maskCommand) }
        if m.contains(.shift) { flags.insert(.maskShift) }
        if m.contains(.option) { flags.insert(.maskAlternate) }
        if m.contains(.control) { flags.insert(.maskControl) }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: hotkey.keyCode, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    static func type(_ text: String) {
        guard gate.allow() else { return }
        let src = CGEventSource(stateID: .hidSystemState)
        for ch in typingChunks(text) {
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: ch.count, unicodeString: ch)
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    /// NX_KEYTYPE_* codes from IOKit/hidsystem/ev_keymap.h.
    private static func nxCode(_ key: MediaKey) -> Int {
        switch key {
        case .volumeUp: return 0
        case .volumeDown: return 1
        case .mute: return 7
        case .playPause: return 16
        case .next: return 17
        case .previous: return 18
        }
    }

    static func media(_ key: MediaKey) {
        guard gate.allow() else { return }
        let code = nxCode(key)
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = (code << 16) | ((down ? 0xa : 0xb) << 8)
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
