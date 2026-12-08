import Foundation
import Darwin

/// Installs, updates and removes plugins in `PluginLibrary.directory`.
///
/// Accepts a `.streamDeckPlugin` file (a zip with one `<uuid>.sdPlugin/` folder), a `.zip`, or an
/// `.sdPlugin` folder (copied, never moved). A new version replaces the installed one only after it
/// passed every check, so a broken update leaves the old plugin working.
final class PluginInstaller {
    enum InstallError: LocalizedError, Equatable {
        case unreadableArchive
        case unsafeEntry(String)
        case noPlugin
        case multiplePlugins
        case invalidManifest
        case notForMac(String)
        case unsupportedRuntime(String)
        case missingCode(String)
        case invalidIdentifier(String)
        case notInstalled(String)
        case fileError(String)

        var errorDescription: String? {
            switch self {
            case .unreadableArchive: return L("The file is not a valid plugin archive.")
            case .unsafeEntry(let path): return String(format: L("The plugin contains an unsafe path: %@"), path)
            case .noPlugin: return L("No plugin (.sdPlugin folder) found.")
            case .multiplePlugins: return L("The archive contains more than one plugin.")
            case .invalidManifest: return L("The plugin's manifest.json is missing or damaged.")
            case .notForMac(let name): return String(format: L("“%@” does not support macOS."), name)
            case .unsupportedRuntime(let name): return String(format: L("“%@” has no code that can run on a Mac."), name)
            case .missingCode(let path): return String(format: L("The plugin's code file is missing: %@"), path)
            case .invalidIdentifier(let uuid): return String(format: L("The plugin identifier is not valid: %@"), uuid)
            case .notInstalled(let uuid): return String(format: L("The plugin is not installed: %@"), uuid)
            case .fileError(let message): return String(format: L("Could not install the plugin: %@"), message)
            }
        }
    }

    let library: PluginLibrary
    let temporaryDirectory: URL
    /// Called with the plugin UUID before an installed plugin's folder is removed (the host stops it).
    var onWillUninstall: ((String) -> Void)?
    /// Called with the plugin UUID before an installed plugin is replaced by a new version.
    var onWillUpdate: ((String) -> Void)?
    /// Called after a plugin was installed or updated and the library reloaded.
    var onDidInstall: ((PluginManifest) -> Void)?
    /// Removes an uninstalled plugin folder. Tests replace it to keep the real Trash clean.
    var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    private let fm = FileManager.default
    private let queue = DispatchQueue(label: "macDeck.plugin-installer")

    var pluginsDirectory: URL { library.directory }

    init(library: PluginLibrary, temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.library = library
        self.temporaryDirectory = temporaryDirectory
    }

    // MARK: - Install

    /// Installs on a background queue (one install at a time); `completion` runs on the main queue.
    func installInBackground(from source: URL, completion: @escaping (Result<PluginManifest, Error>) -> Void) {
        queue.async {
            let result = Result { try self.install(from: source) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Installs several sources one after another in the background; `completion` gets one result per source.
    func installAllInBackground(from sources: [URL], completion: @escaping ([Result<PluginManifest, Error>]) -> Void) {
        queue.async {
            let results = sources.map { source in Result { try self.install(from: source) } }
            DispatchQueue.main.async { completion(results) }
        }
    }

    /// Installs or updates a plugin and returns its manifest at the installed location.
    /// Safe to call from any thread; hooks and the library reload run on the main thread.
    @discardableResult
    func install(from source: URL) throws -> PluginManifest {
        let work = temporaryDirectory.appendingPathComponent("macDeck-install-\(UUID().uuidString)", isDirectory: true)
        try wrap { try fm.createDirectory(at: work, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: work) }

        let folder = try pluginFolder(for: source, work: work)
        try checkLinks(in: folder)
        let manifest: PluginManifest
        do { manifest = try PluginManifest.load(from: folder) } catch { throw InstallError.invalidManifest }
        try validate(manifest)

        try wrap { try fm.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true) }
        let destination = pluginsDirectory.appendingPathComponent("\(manifest.uuid).sdPlugin", isDirectory: true)
        // Stage next to the destination (same volume) so the final step is a rename.
        let staging = pluginsDirectory.appendingPathComponent(".\(manifest.uuid).installing-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try wrap { try fm.copyItem(at: folder, to: staging) }
        prepare(staging, runtime: manifest.runtime, sourceFolder: folder)

        let others = installedFolders(uuid: manifest.uuid).filter { $0.standardizedFileURL != destination.standardizedFileURL }
        let replacing = fm.fileExists(atPath: destination.path) || !others.isEmpty
        if replacing { onMain { self.onWillUpdate?(manifest.uuid) } }
        try swapIn(staging, at: destination)
        for old in others { try? fm.removeItem(at: old) }

        let installed: PluginManifest
        do { installed = try PluginManifest.load(from: destination) } catch { throw InstallError.invalidManifest }
        onMain {
            self.library.reload()
            self.onDidInstall?(installed)
        }
        return installed
    }

    private func validate(_ m: PluginManifest) throws {
        let id = m.uuid
        if id.isEmpty || id.hasPrefix(".") || id.contains("/") || id.contains(":") || id.contains("\0") {
            throw InstallError.invalidIdentifier(id)
        }
        guard m.supportsMac else { throw InstallError.notForMac(m.name) }
        let code: URL
        switch m.runtime {
        case .unsupported: throw InstallError.unsupportedRuntime(m.name)
        case .html(let u), .native(let u), .node(let u, _): code = u
        }
        guard fm.fileExists(atPath: code.path) else {
            throw InstallError.missingCode(relativePath(of: code, in: m.folder))
        }
    }

    /// Native executables become runnable; downloaded files lose their quarantine flag.
    private func prepare(_ staging: URL, runtime: PluginManifest.Runtime, sourceFolder: URL) {
        if case .native(let exe) = runtime {
            let target = staging.appendingPathComponent(relativePath(of: exe, in: sourceFolder))
            let mode = ((try? fm.attributesOfItem(atPath: target.path)[.posixPermissions]) as? NSNumber)?.uint16Value ?? 0o644
            try? fm.setAttributes([.posixPermissions: NSNumber(value: mode | 0o111)], ofItemAtPath: target.path)
        }
        removexattr(staging.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        guard let items = fm.enumerator(atPath: staging.path) else { return }
        for case let rel as String in items {
            removexattr(staging.appendingPathComponent(rel).path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
    }

    /// Moves `staging` to `destination`, atomically swapping out an existing install.
    private func swapIn(_ staging: URL, at destination: URL) throws {
        if !fm.fileExists(atPath: destination.path) {
            try wrap { try fm.moveItem(at: staging, to: destination) }
            return
        }
        if renamex_np(staging.path, destination.path, UInt32(RENAME_SWAP)) == 0 {
            // `staging` now holds the old version; the deferred cleanup deletes it.
            return
        }
        // File system without swap support: move the old one aside, then restore on failure.
        let backup = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).old-\(UUID().uuidString)")
        try wrap { try fm.moveItem(at: destination, to: backup) }
        do { try fm.moveItem(at: staging, to: destination) } catch {
            try? fm.moveItem(at: backup, to: destination)
            throw InstallError.fileError(error.localizedDescription)
        }
        try? fm.removeItem(at: backup)
    }

    /// Other folders in the library holding the same plugin (e.g. a folder named differently).
    private func installedFolders(uuid: String) -> [URL] {
        let folders = (try? fm.contentsOfDirectory(at: pluginsDirectory, includingPropertiesForKeys: nil)) ?? []
        return folders.filter { $0.pathExtension == "sdPlugin" && (try? PluginManifest.load(from: $0))?.uuid == uuid }
    }

    // MARK: - Locating the plugin

    private func pluginFolder(for source: URL, work: URL) throws -> URL {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir) else {
            throw InstallError.fileError(String(format: L("File not found: %@"), source.lastPathComponent))
        }
        if isDir.boolValue {
            if fm.fileExists(atPath: source.appendingPathComponent("manifest.json").path) { return source }
            return try findPlugin(in: source)
        }
        let entries = try ZipDirectory.entryNames(of: source)
        for name in entries where !ZipDirectory.isSafe(name) { throw InstallError.unsafeEntry(name) }
        let extracted = work.appendingPathComponent("extracted", isDirectory: true)
        try wrap { try fm.createDirectory(at: extracted, withIntermediateDirectories: true) }
        guard run("/usr/bin/ditto", ["-x", "-k", source.path, extracted.path]) else { throw InstallError.unreadableArchive }
        // ditto already refuses to write outside; double-check nothing escaped through links.
        try checkLinks(in: extracted)
        return try findPlugin(in: extracted)
    }

    /// The single `.sdPlugin` folder (or folder with a manifest) within two levels of `root`.
    private func findPlugin(in root: URL) throws -> URL {
        func children(_ dir: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? [])
                .filter { url in
                    let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    return v?.isDirectory == true && v?.isSymbolicLink != true && url.lastPathComponent != "__MACOSX"
                }
        }
        let level1 = children(root)
        let level2 = level1.filter { $0.pathExtension != "sdPlugin" }.flatMap(children)
        let candidates = level1 + level2
        var found = candidates.filter { $0.pathExtension == "sdPlugin" }
        if found.isEmpty {
            found = candidates.filter { fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
        }
        if found.isEmpty, fm.fileExists(atPath: root.appendingPathComponent("manifest.json").path) { found = [root] }
        guard !found.isEmpty else { throw InstallError.noPlugin }
        guard found.count == 1 else { throw InstallError.multiplePlugins }
        return found[0]
    }

    /// Rejects symbolic links whose target lies outside `root`.
    private func checkLinks(in root: URL) throws {
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        func inside(_ path: String) -> Bool { path == rootPath || path.hasPrefix(rootPath + "/") }
        guard let items = fm.enumerator(atPath: root.path) else { return }
        for case let rel as String in items {
            let link = root.appendingPathComponent(rel)
            guard let target = try? fm.destinationOfSymbolicLink(atPath: link.path) else { continue }
            let parent = link.deletingLastPathComponent().resolvingSymlinksInPath()
            let lexical = target.hasPrefix("/") ? URL(fileURLWithPath: target) : parent.appendingPathComponent(target)
            var ok = !target.hasPrefix("/") && inside(lexical.standardizedFileURL.path)
            if ok, fm.fileExists(atPath: link.path) {
                ok = inside(link.resolvingSymlinksInPath().standardizedFileURL.path)
            }
            if !ok { throw InstallError.unsafeEntry("\(rel) → \(target)") }
        }
    }

    // MARK: - Uninstall

    /// Stops the plugin (via `onWillUninstall`), moves its folder to the Trash and reloads the library.
    func uninstall(uuid: String) throws {
        let folder = library.plugin(uuid: uuid)?.folder ?? pluginsDirectory.appendingPathComponent("\(uuid).sdPlugin")
        guard fm.fileExists(atPath: folder.path) else { throw InstallError.notInstalled(uuid) }
        onWillUninstall?(uuid)
        try wrap { try trash(folder) }
        onMain { self.library.reload() }
    }

    // MARK: - Helpers

    private func relativePath(of url: URL, in folder: URL) -> String {
        let full = url.standardizedFileURL.path, base = folder.standardizedFileURL.path + "/"
        return full.hasPrefix(base) ? String(full.dropFirst(base.count)) : url.lastPathComponent
    }

    private func wrap(_ body: () throws -> Void) throws {
        do { try body() } catch let e as InstallError { throw e } catch { throw InstallError.fileError(error.localizedDescription) }
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.sync(execute: body) }
    }

    private func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}

/// Reads entry names from a zip's central directory without extracting it.
enum ZipDirectory {
    /// Lists entry names; throws `unreadableArchive` for anything that isn't a zip.
    static func entryNames(of url: URL) throws -> [String] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count >= 22 else {
            throw PluginInstaller.InstallError.unreadableArchive
        }
        func u16(_ o: Int) -> Int { Int(data[data.startIndex + o]) | Int(data[data.startIndex + o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func u64(_ o: Int) -> Int { u32(o) | u32(o + 4) << 32 }

        // End of central directory: the last "PK\5\6" within the final 64 KiB + 22 bytes.
        var eocd = -1
        var i = data.count - 22
        let lowest = max(0, data.count - 22 - 0xFFFF)
        while i >= lowest {
            if u32(i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw PluginInstaller.InstallError.unreadableArchive }
        var count = u16(eocd + 10), offset = u32(eocd + 16)
        if count == 0xFFFF || offset == 0xFFFF_FFFF, eocd >= 20, u32(eocd - 20) == 0x07064b50 {
            let z64 = u64(eocd - 20 + 8)
            guard z64 >= 0, z64 + 56 <= data.count, u32(z64) == 0x06064b50 else { throw PluginInstaller.InstallError.unreadableArchive }
            count = u64(z64 + 32)
            offset = u64(z64 + 48)
        }
        var names: [String] = []
        var p = offset
        for _ in 0..<count {
            guard p >= 0, p + 46 <= data.count, u32(p) == 0x02014b50 else { throw PluginInstaller.InstallError.unreadableArchive }
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            guard p + 46 + nameLen <= data.count else { throw PluginInstaller.InstallError.unreadableArchive }
            let raw = data.subdata(in: data.startIndex + p + 46 ..< data.startIndex + p + 46 + nameLen)
            names.append(String(data: raw, encoding: .utf8) ?? String(decoding: raw, as: UTF8.self))
            p += 46 + nameLen + extraLen + commentLen
        }
        return names
    }

    /// False for absolute paths and paths that climb out with `..`.
    static func isSafe(_ name: String) -> Bool {
        let n = name.replacingOccurrences(of: "\\", with: "/")
        if n.hasPrefix("/") || n.hasPrefix("~") || n.contains("\0") { return false }
        if n.count >= 2, n.dropFirst().first == ":" { return false } // "C:/…"
        return !n.split(separator: "/").contains("..")
    }
}
