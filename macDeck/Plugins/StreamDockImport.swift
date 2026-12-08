import Foundation

/// Plugins installed in the vendor Stream Dock app, which macDeck can copy (never move or change).
enum StreamDockImport {
    static var vendorDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HotSpot/StreamDock/plugins", isDirectory: true)
    }

    struct Candidate: Identifiable {
        var manifest: PluginManifest
        var id: String { manifest.folder.path }
        var isCompatible: Bool {
            guard manifest.supportsMac else { return false }
            switch manifest.runtime {
            case .unsupported: return false
            case .html(let u), .node(let u, _), .native(let u): return FileManager.default.fileExists(atPath: u.path)
            }
        }
    }

    /// Every readable plugin in `directory`, sorted by name; incompatible ones are kept so the UI can explain.
    static func candidates(in directory: URL = vendorDirectory) -> [Candidate] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return folders
            .filter { $0.pathExtension == "sdPlugin" }
            .compactMap { try? PluginManifest.load(from: $0) }
            .map(Candidate.init)
            .sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
    }

    /// Installs each candidate by copying its folder. Call off the main thread for large plugins.
    static func importPlugins(_ list: [Candidate], using installer: PluginInstaller) -> [(Candidate, Result<PluginManifest, Error>)] {
        list.map { c in (c, Result { try installer.install(from: c.manifest.folder) }) }
    }
}
