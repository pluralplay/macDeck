import CryptoKit
import Foundation

/// Downloads Node.js on demand from nodejs.org (verified against SHASUMS256.txt) into `PluginPaths.runtimes`.
/// Blocking API: call from a background queue.
final class NodeRuntime {
    enum RuntimeError: Error, Equatable {
        case noBuild(String)
        case checksumMismatch(String)
        case download(String)
        case extract(String)
    }

    let directory: URL
    let arch: String
    /// Fetches a URL's bytes (blocking). Injected in tests.
    let fetch: (URL) throws -> Data
    private let lock = NSLock()
    private var locks: [String: NSLock] = [:]

    static let distBase = URL(string: "https://nodejs.org/dist/")!

    init(directory: URL = PluginPaths.runtimes, arch: String = NodeRuntime.machineArch(), fetch: @escaping (URL) throws -> Data = NodeRuntime.download) {
        self.directory = directory
        self.arch = arch
        self.fetch = fetch
    }

    /// nodejs.org's name for this Mac: "arm64" or "x64" (from `uname -m`).
    static func machineArch() -> String {
        var u = utsname()
        uname(&u)
        let machine = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return nodeArch(machine: machine)
    }

    static func nodeArch(machine: String) -> String { machine == "x86_64" ? "x64" : "arm64" }

    /// "20", "v20", "20.11.1" → "20".
    static func major(_ version: String) -> String {
        let v = version.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let m = v.split(separator: ".").first.map(String.init) ?? ""
        return m.isEmpty || Int(m) == nil ? "20" : m
    }

    static func releaseDirectory(major: String) -> URL { distBase.appendingPathComponent("latest-v\(major).x", isDirectory: true) }

    /// The tarball for `arch` listed in SHASUMS256.txt, with its checksum.
    static func pickBuild(shasums: String, arch: String) -> (file: String, sha256: String)? {
        for line in shasums.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let file = String(parts[1])
            if file.hasPrefix("node-v"), file.hasSuffix("-darwin-\(arch).tar.gz") { return (file, String(parts[0]).lowercased()) }
        }
        return nil
    }

    static func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    func installDirectory(major: String) -> URL { directory.appendingPathComponent("node-v\(major)", isDirectory: true) }

    /// The node binary if this major version is already installed.
    func installedNode(major: String) -> URL? {
        let url = installDirectory(major: major).appendingPathComponent("bin/node")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// Returns the node binary, downloading and verifying it first if needed. Concurrent callers share one download.
    func ensure(version: String, status: (String) -> Void = { _ in }) throws -> URL {
        let major = Self.major(version)
        let l: NSLock = lock.locked { locks[major] ?? { let n = NSLock(); locks[major] = n; return n }() }
        l.lock()
        defer { l.unlock() }
        if let node = installedNode(major: major) { return node }

        status(String(format: L("Downloading Node.js %@…"), major))
        let base = Self.releaseDirectory(major: major)
        let sums: Data
        do { sums = try fetch(base.appendingPathComponent("SHASUMS256.txt")) } catch { throw RuntimeError.download("\(error)") }
        guard let build = Self.pickBuild(shasums: String(decoding: sums, as: UTF8.self), arch: arch) else {
            throw RuntimeError.noBuild("darwin-\(arch) v\(major)")
        }
        let tarball: Data
        do { tarball = try fetch(base.appendingPathComponent(build.file)) } catch { throw RuntimeError.download("\(error)") }
        guard Self.sha256Hex(tarball) == build.sha256 else { throw RuntimeError.checksumMismatch(build.file) }
        try install(tarball: tarball, major: major)
        guard let node = installedNode(major: major) else { throw RuntimeError.extract("bin/node missing") }
        return node
    }

    /// Extracts `node-vX-darwin-arch/` from the tarball into `node-v<major>/`.
    private func install(tarball: Data, major: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let work = directory.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let file = work.appendingPathComponent("node.tar.gz")
        try tarball.write(to: file)
        let out = work.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", file.path, "-C", out.path]
        tar.standardOutput = FileHandle.nullDevice
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        ChildProcesses.shared.add(tar)
        tar.waitUntilExit()
        ChildProcesses.shared.remove(tar)
        guard tar.terminationStatus == 0 else { throw RuntimeError.extract("tar exit \(tar.terminationStatus)") }
        guard let root = try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).first(where: { $0.lastPathComponent.hasPrefix("node-v") }) else {
            throw RuntimeError.extract("unexpected archive layout")
        }
        let dest = installDirectory(major: major)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: root, to: dest)
    }

    // MARK: - npm

    /// The folder whose `package.json` lacks `node_modules` (next to the script first, then the plugin root).
    static func folderNeedingInstall(code: URL, pluginFolder: URL) -> URL? {
        let fm = FileManager.default
        for dir in [code.deletingLastPathComponent(), pluginFolder] {
            if fm.fileExists(atPath: dir.appendingPathComponent("package.json").path) {
                return fm.fileExists(atPath: dir.appendingPathComponent("node_modules").path) ? nil : dir
            }
        }
        return nil
    }

    /// `npm install --omit=dev` in `folder`, using the npm bundled with `node`. Output goes to `log`.
    static func npmInstall(node: URL, in folder: URL, log: FileHandle?) throws {
        let npm = node.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/node_modules/npm/bin/npm-cli.js")
        let p = Process()
        p.executableURL = node
        p.arguments = [npm.path, "install", "--omit=dev", "--no-audit", "--no-fund"]
        p.currentDirectoryURL = folder
        p.environment = environment(node: node)
        p.standardOutput = log ?? FileHandle.nullDevice
        p.standardError = log ?? FileHandle.nullDevice
        try p.run()
        ChildProcesses.shared.add(p)
        p.waitUntilExit()
        ChildProcesses.shared.remove(p)
        if p.terminationStatus != 0 { throw RuntimeError.download("npm install exit \(p.terminationStatus)") }
    }

    /// The current environment with the runtime's `bin` first on PATH.
    static func environment(node: URL) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let bin = node.deletingLastPathComponent().path
        env["PATH"] = bin + ":" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        return env
    }

    /// Blocking HTTP GET.
    static func download(_ url: URL) throws -> Data {
        let done = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(RuntimeError.download("no response"))
        let task = URLSession.shared.dataTask(with: url) { data, response, error in
            if let error = error { result = .failure(error) }
            else if let http = response as? HTTPURLResponse, http.statusCode != 200 { result = .failure(RuntimeError.download("HTTP \(http.statusCode) for \(url.lastPathComponent)")) }
            else { result = .success(data ?? Data()) }
            done.signal()
        }
        task.resume()
        done.wait()
        return try result.get()
    }
}

private extension NSLock {
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
