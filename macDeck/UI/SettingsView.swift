import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var device: DeviceManager
    @ObservedObject var updater: AppUpdater
    @State private var language = AppLanguage.current
    @State private var trusted = KeyboardEvents.ensureAccessibility(prompt: false)
    private let initialLanguage = AppLanguage.current

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsBlock(title: L("Device"), systemImage: "square.grid.3x3") {
                    HStack {
                        Text(L("Brightness"))
                        Slider(value: Binding(get: { Double(store.profile.brightness) },
                                              set: { store.setBrightness(Int($0)) }), in: 0...100, step: 5)
                        Text("\(store.profile.brightness)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    Divider()
                    BootLogoSection(device: device)
                }
                SettingsBlock(title: L("General"), systemImage: "gearshape") {
                    HStack {
                        Text(L("Language"))
                        Spacer()
                        Picker(L("Language"), selection: $language) {
                            ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .onChange(of: language) { $0.apply() }
                    }
                    if language != initialLanguage {
                        HStack {
                            Text(L("Restart macDeck to apply.")).foregroundColor(.secondary)
                            Button(L("Restart Now")) { AppLanguage.relaunch() }
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundColor(trusted ? .green : .orange)
                        Text(trusted ? L("Accessibility access granted") : L("Accessibility access needed for hotkeys and typing"))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !trusted {
                        HStack {
                            Button(L("Open Settings")) {
                                KeyboardEvents.ensureAccessibility(prompt: true)
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                            }
                            Button(L("Reset Permission")) { KeyboardEvents.resetAccessibility() }
                        }
                        Text(L("If macDeck is already in the list and switched on, but this still says access is needed, reset the permission and allow it again."))
                            .font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                SettingsBlock(title: L("Updates"), systemImage: "arrow.triangle.2.circlepath") {
                    UpdatesSection(updater: updater)
                }
                SettingsBlock(title: L("About macDeck"), systemImage: "info.circle") {
                    SupportSection()
                }
            }
            .padding(20)
        }
        .frame(width: 460)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            trusted = KeyboardEvents.ensureAccessibility(prompt: false)
        }
    }
}

/// A titled group of settings: a heading above a rounded box.
struct SettingsBlock<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
    }
}

/// Automatic checks and installs, and a manual check.
private struct UpdatesSection: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L("Check for updates automatically"), isOn: Binding(
                get: { updater.automaticallyChecks }, set: { updater.automaticallyChecks = $0 }))
            Toggle(L("Download and install updates automatically"), isOn: Binding(
                get: { updater.automaticallyDownloads }, set: { updater.automaticallyDownloads = $0 }))
                .disabled(!updater.automaticallyChecks)
            HStack {
                Text(lastCheckText).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(L("Check Now")) { updater.checkNow() }
                    .disabled(!updater.canCheck)
            }
        }
    }

    private var lastCheckText: String {
        guard let date = updater.lastCheck else { return L("Not checked yet") }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return String(format: L("Last checked: %@"), f.string(from: date))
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

/// Picks a picture and stores it as the device's boot logo.
private struct BootLogoSection: View {
    @ObservedObject var device: DeviceManager
    @State private var preview: NSImage? = BootLogoSection.loadSaved()
    @State private var progress: Double?
    @State private var message: String?

    static var savedURL: URL { ProfileStore.defaultDirectory.appendingPathComponent("bootlogo.png") }

    static func loadSaved() -> NSImage? { NSImage(contentsOf: savedURL) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Device logo")).font(.subheadline.weight(.semibold))
            Text(L("Stored in the device and shown while macDeck isn't running."))
                .font(.caption).foregroundColor(.secondary)
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color.black)
                    if let img = preview {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 171, height: 96).clipped()
                    } else {
                        Image(systemName: "photo").foregroundColor(.secondary)
                    }
                }
                .frame(width: 171, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 6) {
                    Button(L("Choose Image…")) { choose() }
                    Button(L("Upload to Device")) { upload() }
                        .disabled(preview == nil || !device.isConnected || progress != nil)
                    Button(L("Show on Device")) { device.previewBootLogo() }
                        .disabled(!device.isConnected || progress != nil)
                }
            }
            // Fixed-height status line so the form doesn't jump.
            ZStack(alignment: .leading) {
                if let p = progress { ProgressView(value: p) }
                else if let m = message { Text(m).font(.caption).foregroundColor(.secondary) }
            }
            .frame(height: 16)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url,
              let img = NSImage(contentsOf: url),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let canvas = BootLogo.canvas(from: cg, model: device.model)
        let rep = NSBitmapImageRep(cgImage: canvas)
        try? rep.representation(using: .png, properties: [:])?.write(to: Self.savedURL, options: .atomic)
        preview = NSImage(cgImage: canvas, size: NSSize(width: canvas.width, height: canvas.height))
        message = L("Not uploaded yet.")
    }

    private func upload() {
        guard let img = preview, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let bgr = BootLogo.bitmap(from: cg, model: device.model)
        progress = 0
        message = nil
        device.uploadBootLogo(bgr, progress: { progress = $0 }) { ok in
            progress = nil
            message = ok ? L("Logo saved to the device.") : L("Upload failed. Check the connection and try again.")
        }
    }
}
