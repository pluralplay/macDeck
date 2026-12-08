import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var device: DeviceManager
    @State private var language = AppLanguage.current
    @State private var trusted = KeyboardEvents.ensureAccessibility(prompt: false)
    private let initialLanguage = AppLanguage.current

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(L("Brightness"))
                    Slider(value: Binding(get: { Double(store.profile.brightness) },
                                          set: { store.setBrightness(Int($0)) }), in: 0...100, step: 5)
                    Text("\(store.profile.brightness)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            Section {
                Picker(L("Language"), selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: language) { $0.apply() }
                if language != initialLanguage {
                    HStack {
                        Text(L("Restart macDeck to apply.")).foregroundColor(.secondary)
                        Button(L("Restart Now")) { AppLanguage.relaunch() }
                    }
                }
            }
            Section {
                HStack {
                    Image(systemName: trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(trusted ? .green : .orange)
                    Text(trusted ? L("Accessibility access granted") : L("Accessibility access needed for hotkeys and typing"))
                    Spacer()
                    if !trusted {
                        Button(L("Open Settings")) {
                            KeyboardEvents.ensureAccessibility(prompt: true)
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            }
            Section {
                HStack {
                    Text("macDeck \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    Spacer()
                    Button(L("Source Code")) { NSWorkspace.shared.open(URL(string: "https://github.com/pluralplay/macDeck")!) }
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            trusted = KeyboardEvents.ensureAccessibility(prompt: false)
        }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, ru
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L("System")
        case .en: return "English"
        case .ru: return "Русский"
        }
    }

    static var current: AppLanguage {
        guard let langs = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String],
              let first = langs.first else { return .system }
        return AppLanguage(rawValue: String(first.prefix(2))) ?? .system
    }

    func apply() {
        if self == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([rawValue], forKey: "AppleLanguages") }
    }

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
