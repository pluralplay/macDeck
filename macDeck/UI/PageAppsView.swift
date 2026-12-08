import SwiftUI
import UniformTypeIdentifiers

struct AppEntry: Equatable, Identifiable {
    let bundleID: String
    let name: String
    var id: String { bundleID }
}

/// Looking up apps for page bindings.
enum PageApps {
    /// Running apps that can still be bound: no duplicates, not already bound, not macDeck; sorted by name.
    static func quickAddCandidates(running: [AppEntry], bound: [String], ownBundleID: String?) -> [AppEntry] {
        var seen = Set(bound)
        if let own = ownBundleID { seen.insert(own) }
        return running
            .filter { seen.insert($0.bundleID).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func runningRegularApps() -> [AppEntry] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return nil }
            return AppEntry(bundleID: id, name: app.localizedName ?? id)
        }
    }

    static func bundleID(ofAppAt url: URL) -> String? { Bundle(url: url)?.bundleIdentifier }

    static func appURL(for bundleID: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    /// Display name of an installed app; the bundle ID itself when the app is not installed.
    static func entry(for bundleID: String) -> AppEntry {
        guard let url = appURL(for: bundleID) else { return AppEntry(bundleID: bundleID, name: bundleID) }
        let name = FileManager.default.displayName(atPath: url.path)
        return AppEntry(bundleID: bundleID, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }

    static func icon(for bundleID: String, size: CGFloat) -> NSImage {
        let icon = (appURL(for: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .application)).copy() as! NSImage
        icon.size = NSSize(width: size, height: size)
        return icon
    }
}

/// Popover listing the apps that switch the device to a page.
struct PageAppsView: View {
    @ObservedObject var store: ProfileStore
    let pageID: UUID

    private var bound: [String] { store.profile.pages.first { $0.id == pageID }?.boundApps ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Switch to this page when one of these apps comes to the front."))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if bound.isEmpty {
                Text(L("No apps yet.")).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(bound, id: \.self) { id in row(PageApps.entry(for: id)) }
                    }
                }
                .frame(height: min(CGFloat(bound.count) * 40, 200))
            }
            HStack {
                Button(L("Add App…"), action: chooseApp)
                Menu(L("Running Apps")) {
                    let candidates = PageApps.quickAddCandidates(running: PageApps.runningRegularApps(), bound: bound,
                                                                 ownBundleID: Bundle.main.bundleIdentifier)
                    if candidates.isEmpty { Button(L("No other apps running")) {}.disabled(true) }
                    ForEach(candidates) { app in
                        Button { store.bindApp(app.bundleID, toPage: pageID) } label: {
                            Label { Text(app.name) } icon: { Image(nsImage: PageApps.icon(for: app.bundleID, size: 16)) }
                        }
                    }
                }
                .fixedSize()
            }
            Text(L("When an app without its own page comes to the front, the previous page returns."))
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 380)
    }

    private func row(_ app: AppEntry) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: PageApps.icon(for: app.bundleID, size: 20))
            VStack(alignment: .leading, spacing: 0) {
                Text(app.name).lineLimit(1)
                if app.name != app.bundleID {
                    Text(app.bundleID).font(.caption2).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            Button { store.unbindApp(app.bundleID, fromPage: pageID) } label: { Image(systemName: "minus.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundColor(.secondary)
                .help(L("Remove"))
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = PageApps.bundleID(ofAppAt: url) { store.bindApp(id, toPage: pageID) }
        }
    }
}
