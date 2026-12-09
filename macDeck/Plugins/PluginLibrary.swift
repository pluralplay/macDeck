import Foundation

/// Installed plugins: every `*.sdPlugin` folder with a readable manifest.
final class PluginLibrary: ObservableObject {
    @Published private(set) var plugins: [PluginManifest] = []
    let directory: URL

    init(directory: URL = PluginPaths.plugins) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        reload()
    }

    /// Rescans the directory. Broken plugins are logged and skipped.
    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        plugins = folders
            .filter { $0.pathExtension == "sdPlugin" }
            .compactMap { folder in
                do { return try PluginManifest.load(from: folder) }
                catch { NSLog("macDeck: skipping plugin %@: %@", folder.lastPathComponent, "\(error)"); return nil }
            }
            .sorted { $0.uuid < $1.uuid }
    }

    func plugin(uuid: String) -> PluginManifest? { plugins.first { $0.uuid == uuid } }

    /// Stand-in where no plugin host exists (unit tests, previews).
    static let empty = PluginLibrary(directory: FileManager.default.temporaryDirectory.appendingPathComponent("macdeck-no-plugins", isDirectory: true))
}
