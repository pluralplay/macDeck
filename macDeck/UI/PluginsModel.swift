import AppKit
import Combine

/// State and actions behind the Plugins window. Owned by the app delegate so downloads survive closing it.
final class PluginsModel: ObservableObject {
    struct Message: Equatable {
        var text: String
        var isError: Bool
    }

    struct Progress: Equatable {
        var done: Int
        var total: Int
    }

    let library: PluginLibrary
    let installer: PluginInstaller
    @Published private(set) var catalog: PluginCatalog?
    private var downloader: CatalogDownloader?
    private let session: URLSession
    private var catalogRefreshed: Date?

    /// Catalog downloads in flight, by plugin UUID.
    @Published private(set) var downloads: [String: Progress] = [:]
    /// Background installs/imports in flight (drives the spinner).
    @Published private(set) var activeJobs = 0
    @Published var message: Message?

    /// File extensions accepted by drag-and-drop and the open panel.
    static let acceptedExtensions: Set<String> = ["streamdeckplugin", "zip", "sdplugin"]

    init(library: PluginLibrary, installer: PluginInstaller, catalog: PluginCatalog? = try? PluginCatalog.bundled(),
         session: URLSession = .shared) {
        self.library = library
        self.installer = installer
        self.session = session
        use(catalog)
    }

    private func use(_ catalog: PluginCatalog?) {
        self.catalog = catalog
        downloader = catalog.map { CatalogDownloader(repository: $0.repository, branch: $0.branch, session: session, installer: installer) }
    }

    /// Fetches the latest catalog from GitHub (at most every 10 minutes); keeps the current one if that fails.
    func refreshCatalog() {
        if let last = catalogRefreshed, Date().timeIntervalSince(last) < 600 { return }
        let session = self.session
        Task { @MainActor [weak self] in
            guard let latest = try? await PluginCatalog.fetchLatest(session: session), let self = self else { return }
            self.catalogRefreshed = Date()
            self.use(latest)
        }
    }

    static var language: String { Bundle.main.preferredLocalizations.first ?? "en" }

    static func isAccepted(_ url: URL) -> Bool { acceptedExtensions.contains(url.pathExtension.lowercased()) }

    // MARK: - Installing files

    func install(files urls: [URL]) {
        let accepted = urls.filter(Self.isAccepted)
        guard !accepted.isEmpty else {
            message = Message(text: L("Choose a .streamDeckPlugin, .zip or .sdPlugin file."), isError: true)
            return
        }
        runInstalls(accepted.map { ($0, $0.lastPathComponent) })
    }

    func importFromStreamDock(_ candidates: [StreamDockImport.Candidate]) {
        guard !candidates.isEmpty else { return }
        runInstalls(candidates.map { ($0.manifest.folder, $0.manifest.localizedName(language: Self.language)) })
    }

    private func runInstalls(_ items: [(URL, String)]) {
        activeJobs += 1
        message = nil
        installer.installAllInBackground(from: items.map(\.0)) { [weak self] results in
            guard let self = self else { return }
            self.activeJobs -= 1
            self.message = Self.summary(results.enumerated().map { (items[$0.offset].1, $0.element) })
        }
    }

    /// One line describing a batch of installs.
    static func summary(_ results: [(String, Result<PluginManifest, Error>)]) -> Message {
        let ok = results.compactMap { try? $0.1.get() }
        let failures = results.compactMap { item -> String? in
            guard case .failure(let e) = item.1 else { return nil }
            return String(format: L("%@: %@"), item.0, e.localizedDescription)
        }
        if failures.isEmpty {
            if ok.count == 1, let m = ok.first {
                return Message(text: String(format: L("Installed “%@” %@."), m.localizedName(language: language), m.version), isError: false)
            }
            return Message(text: String(format: L("Installed %d plugins."), ok.count), isError: false)
        }
        if results.count == 1 { return Message(text: failures[0], isError: true) }
        return Message(text: String(format: L("Installed %d of %d plugins. %@"), ok.count, results.count, failures[0]), isError: true)
    }

    // MARK: - Catalog

    func status(of entry: PluginCatalog.Entry) -> PluginCatalog.Status {
        PluginCatalog.status(of: entry, installed: library.plugin(uuid: entry.uuid))
    }

    func install(_ entry: PluginCatalog.Entry) {
        if let folder = PluginCatalog.appCopy(for: entry) {
            guard downloads[entry.uuid] == nil else { return }
            downloads[entry.uuid] = Progress(done: 0, total: 0)
            message = nil
            installer.installInBackground(from: folder) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.downloads[entry.uuid] = nil
                    switch result {
                    case .success(let m):
                        self.message = Message(text: String(format: L("Installed “%@” %@."), m.localizedName(language: Self.language), m.version), isError: false)
                    case .failure(let error):
                        self.message = Message(text: String(format: L("%@: %@"), entry.name, error.localizedDescription), isError: true)
                    }
                }
            }
            return
        }
        guard let downloader = downloader, downloads[entry.uuid] == nil else { return }
        downloads[entry.uuid] = Progress(done: 0, total: 0)
        message = nil
        let uuid = entry.uuid
        Task { @MainActor [weak self] in
            do {
                let m = try await downloader.install(entry) { done, total in
                    DispatchQueue.main.async {
                        guard let self = self, self.downloads[uuid] != nil else { return }
                        self.downloads[uuid] = Progress(done: done, total: total)
                    }
                }
                self?.downloads[uuid] = nil
                self?.message = Message(text: String(format: L("Installed “%@” %@."), m.localizedName(language: Self.language), m.version), isError: false)
            } catch {
                self?.downloads[uuid] = nil
                self?.message = Message(text: String(format: L("%@: %@"), entry.name, error.localizedDescription), isError: true)
            }
        }
    }

    // MARK: - Uninstall

    func uninstall(_ plugin: PluginManifest) {
        do {
            try installer.uninstall(uuid: plugin.uuid)
            message = Message(text: String(format: L("Moved “%@” to the Trash."), plugin.localizedName(language: Self.language)), isError: false)
        } catch {
            message = Message(text: error.localizedDescription, isError: true)
        }
    }

    // MARK: - Open panel

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = L("Install Plugin")
        panel.prompt = L("Install")
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        install(files: panel.urls)
    }
}
