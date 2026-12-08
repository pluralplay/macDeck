import SwiftUI

/// Click, then press a shortcut. Esc cancels.
struct HotkeyRecorder: View {
    @Binding var hotkey: Hotkey
    @StateObject private var recorder = Recorder()

    var body: some View {
        Button(recorder.isRecording ? L("Press a shortcut…") : hotkey.displayString) {
            recorder.isRecording ? recorder.stop() : recorder.start { hotkey = $0 }
        }
        .font(.system(.body, design: .monospaced))
        .onDisappear { recorder.stop() }
    }

    final class Recorder: ObservableObject {
        @Published var isRecording = false
        private var monitor: Any?

        func start(_ done: @escaping (Hotkey) -> Void) {
            isRecording = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
                if e.keyCode != 53 || !mods.isEmpty { done(Hotkey(keyCode: e.keyCode, modifiers: mods.rawValue)) }
                self?.stop()
                return nil
            }
        }

        func stop() {
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            isRecording = false
        }
    }
}
