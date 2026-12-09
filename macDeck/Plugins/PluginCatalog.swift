import Foundation

/// The bundled list of Mirabox open-source plugins that run on a Mac (`PluginCatalog.json`).
struct PluginCatalog: Decodable {
    enum Runtime: String, Decodable { case html, node, native }

    struct Entry: Decodable, Identifiable, Equatable {
        var uuid: String
        var name: String
        var version: String
        /// Folder in the repository, e.g. `Plugins/com.httprequest.streamdock.sdPlugin`.
        var path: String
        var runtime: Runtime
        /// Language code → short description.
        var descriptions: [String: String]
        /// Path prefixes (relative to `path`) that are not downloaded, e.g. Windows-only binaries.
        var exclude: [String] = []
        /// Folder name under the app's `Plugins` resources when the plugin ships with macDeck (no download).
        var bundled: String?

        var id: String { uuid }

        enum CodingKeys: String, CodingKey { case uuid, name, version, path, runtime, descriptions = "description", exclude, bundled }

        init(uuid: String, name: String, version: String, path: String, runtime: Runtime,
             descriptions: [String: String], exclude: [String] = [], bundled: String? = nil) {
            self.uuid = uuid; self.name = name; self.version = version; self.path = path
            self.runtime = runtime; self.descriptions = descriptions; self.exclude = exclude; self.bundled = bundled
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            name = try c.decode(String.self, forKey: .name)
            version = try c.decode(String.self, forKey: .version)
            path = try c.decode(String.self, forKey: .path)
            runtime = try c.decode(Runtime.self, forKey: .runtime)
            descriptions = try c.decode([String: String].self, forKey: .descriptions)
            exclude = try c.decodeIfPresent([String].self, forKey: .exclude) ?? []
            bundled = try c.decodeIfPresent(String.self, forKey: .bundled)
        }

        func description(language: String) -> String {
            descriptions[String(language.prefix(2))] ?? descriptions["en"] ?? ""
        }
    }

    enum Status: Equatable {
        case notInstalled
        case installed
        case updateAvailable(installed: String)
    }

    var repository: String
    var branch: String
    var plugins: [Entry]

    /// Only catalogs that point at this repository are accepted from the network.
    static let trustedRepository = "pluralplay/macDeck"
    /// The latest catalog: the same file as the bundled one, on the repository's main branch.
    static let remoteURL = URL(string: "https://raw.githubusercontent.com/pluralplay/macDeck/main/macDeck/Resources/PluginCatalog.json")!

    enum RemoteError: Error { case http(Int), untrusted }

    /// Downloads the latest catalog. Rejects one that names another repository or paths outside `Plugins/`.
    static func fetchLatest(session: URLSession = .shared) async throws -> PluginCatalog {
        let request = URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw RemoteError.http(status) }
        let catalog = try JSONDecoder().decode(PluginCatalog.self, from: data)
        guard catalog.repository == trustedRepository, !catalog.plugins.isEmpty,
              catalog.plugins.allSatisfy({ $0.path.hasPrefix("Plugins/") && !$0.path.contains("..") }) else {
            throw RemoteError.untrusted
        }
        return catalog
    }

    /// The copy inside the app to install from, unless the catalog lists a newer version than the app carries.
    static func appCopy(for entry: Entry, in bundle: Bundle = .main) -> URL? {
        guard let folder = bundledFolder(for: entry, in: bundle),
              let shipped = try? PluginManifest.load(from: folder),
              !isNewer(entry.version, than: shipped.version) else { return nil }
        return folder
    }

    /// The plugin folder shipped inside the app, if this entry is bundled.
    static func bundledFolder(for entry: Entry, in bundle: Bundle = .main) -> URL? {
        guard let name = entry.bundled, !name.contains("/"), !name.hasPrefix("."),
              let folder = bundle.resourceURL?.appendingPathComponent("Plugins/\(name)", isDirectory: true),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) else { return nil }
        return folder
    }

    static func bundled(_ bundle: Bundle = .main) throws -> PluginCatalog {
        guard let url = bundle.url(forResource: "PluginCatalog", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(PluginCatalog.self, from: Data(contentsOf: url))
    }

    static func status(of entry: Entry, installed: PluginManifest?) -> Status {
        guard let installed = installed else { return .notInstalled }
        return isNewer(entry.version, than: installed.version) ? .updateAvailable(installed: installed.version) : .installed
    }

    /// Compares dotted versions numerically ("1.0.10" > "1.0.9"; "1.0" == "1.0.0").
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// Downloads a catalog entry from GitHub (one API call for the file list, then raw files) and installs it.
final class CatalogDownloader {
    enum DownloadError: LocalizedError, Equatable {
        case rateLimited(Date?)
        case http(Int)
        case network(String)
        case notFound
        case truncated
        case corrupted(String)

        var errorDescription: String? {
            switch self {
            case .rateLimited(let reset?):
                let f = DateFormatter()
                f.dateStyle = .none
                f.timeStyle = .short
                return String(format: L("GitHub download limit reached. Try again after %@."), f.string(from: reset))
            case .rateLimited(nil): return L("GitHub download limit reached. Try again in an hour.")
            case .http(let code): return String(format: L("GitHub returned an error (HTTP %d)."), code)
            case .network(let message): return String(format: L("Network error: %@"), message)
            case .notFound: return L("The plugin was not found in the repository.")
            case .truncated: return L("The repository file list is incomplete; try again later.")
            case .corrupted(let path): return String(format: L("Downloaded file is damaged: %@"), path)
            }
        }
    }

    struct RemoteFile: Equatable {
        var path: String          // relative to the entry folder
        var repoPath: String
        var size: Int?
        var executable: Bool
    }

    /// Extensions never downloaded: Windows binaries and debug files.
    static let skippedExtensions: Set<String> = ["exe", "dll", "pdb"]

    let repository: String
    let branch: String
    let session: URLSession
    let installer: PluginInstaller
    let temporaryDirectory: URL
    var maxConcurrentDownloads = 6

    init(repository: String, branch: String, session: URLSession = .shared,
         installer: PluginInstaller, temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.repository = repository
        self.branch = branch
        self.session = session
        self.installer = installer
        self.temporaryDirectory = temporaryDirectory
    }

    convenience init(catalog: PluginCatalog, installer: PluginInstaller) {
        self.init(repository: catalog.repository, branch: catalog.branch, installer: installer)
    }

    /// Lists the files of `entry` with one GitHub API request.
    func files(for entry: PluginCatalog.Entry) async throws -> [RemoteFile] {
        let url = URL(string: "https://api.github.com/repos/\(repository)/git/trees/\(branch)?recursive=1")!
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("macDeck", forHTTPHeaderField: "User-Agent")
        let data = try await fetch(request)

        struct Tree: Decodable {
            struct Item: Decodable { var path: String; var mode: String; var type: String; var size: Int? }
            var tree: [Item]
            var truncated: Bool?
        }
        guard let tree = try? JSONDecoder().decode(Tree.self, from: data) else { throw DownloadError.corrupted("tree") }
        if tree.truncated == true { throw DownloadError.truncated }

        let prefix = entry.path + "/"
        let files: [RemoteFile] = tree.tree.compactMap { item in
            guard item.type == "blob", item.mode != "120000", item.path.hasPrefix(prefix) else { return nil }
            let rel = String(item.path.dropFirst(prefix.count))
            guard ZipDirectory.isSafe(rel), !rel.isEmpty else { return nil }
            let name = (rel as NSString).lastPathComponent
            if name == ".DS_Store" || Self.skippedExtensions.contains((name as NSString).pathExtension.lowercased()) { return nil }
            if entry.exclude.contains(where: { rel == $0 || rel.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }) { return nil }
            return RemoteFile(path: rel, repoPath: item.path, size: item.size, executable: item.mode == "100755")
        }
        guard files.contains(where: { $0.path == "manifest.json" }) else { throw DownloadError.notFound }
        return files
    }

    /// Downloads every file of `entry` into a temporary `<uuid>.sdPlugin` folder and installs it.
    /// `progress(done, total)` is called from the installing task, starting with `(0, total)`.
    func install(_ entry: PluginCatalog.Entry, progress: @escaping (Int, Int) -> Void) async throws -> PluginManifest {
        let files = try await files(for: entry)
        let work = temporaryDirectory.appendingPathComponent("macDeck-download-\(UUID().uuidString)", isDirectory: true)
        let folder = work.appendingPathComponent("\(entry.uuid).sdPlugin", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        progress(0, files.count)
        var done = 0
        try await withThrowingTaskGroup(of: Void.self) { group in
            var pending = files[...]
            func next() {
                guard let file = pending.popFirst() else { return }
                group.addTask { try await self.download(file, into: folder) }
            }
            for _ in 0..<min(maxConcurrentDownloads, files.count) { next() }
            while try await group.next() != nil {
                done += 1
                progress(done, files.count)
                next()
            }
        }
        let installer = self.installer
        return try await withCheckedThrowingContinuation { cont in
            installer.installInBackground(from: folder) { cont.resume(with: $0) }
        }
    }

    private func download(_ file: RemoteFile, into folder: URL) async throws {
        let encoded = file.repoPath.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? String($0) }
            .joined(separator: "/")
        guard let url = URL(string: "https://raw.githubusercontent.com/\(repository)/\(branch)/\(encoded)") else {
            throw DownloadError.corrupted(file.path)
        }
        var request = URLRequest(url: url)
        request.setValue("macDeck", forHTTPHeaderField: "User-Agent")
        let data = try await fetch(request)
        if let size = file.size, size != data.count { throw DownloadError.corrupted(file.path) }
        let target = folder.appendingPathComponent(file.path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
        if file.executable {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        }
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            throw DownloadError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { return data }
        guard (200..<300).contains(http.statusCode) else {
            let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")
            if http.statusCode == 429 || (http.statusCode == 403 && remaining == "0") {
                let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
                throw DownloadError.rateLimited(reset)
            }
            throw DownloadError.http(http.statusCode)
        }
        return data
    }
}
