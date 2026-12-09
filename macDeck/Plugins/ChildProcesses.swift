import Foundation
import Darwin

/// Every process macDeck starts for plugins (runners, npm, tar), so none outlives the app.
/// The list is mirrored to disk; after a crash the next launch kills what was left behind.
final class ChildProcesses {
    struct Record: Codable, Equatable {
        let pid: Int32
        let path: String
    }

    /// Under unit tests nothing is written to the user's Application Support.
    static let shared = ChildProcesses(recordFile: NSClassFromString("XCTestCase") != nil
        ? nil : PluginPaths.root.appendingPathComponent("child-processes.json"))

    private let recordFile: URL?
    private let lock = NSLock()
    private var running: [Int32: (process: Process, path: String)] = [:]

    init(recordFile: URL?) { self.recordFile = recordFile }

    var records: [Record] {
        lock.lock(); defer { lock.unlock() }
        return running.map { Record(pid: $0.key, path: $0.value.path) }.sorted { $0.pid < $1.pid }
    }

    func add(_ p: Process) {
        guard let path = p.executableURL?.resolvingSymlinksInPath().path else { return }
        lock.lock(); running[p.processIdentifier] = (p, path); lock.unlock()
        persist()
    }

    func remove(_ p: Process) {
        lock.lock(); running[p.processIdentifier] = nil; lock.unlock()
        persist()
    }

    /// SIGTERM to all, wait up to `timeout`, then SIGKILL whatever is left. Blocks.
    func terminateAll(timeout: TimeInterval = 1.5) {
        lock.lock(); let all = running.values.map(\.process); lock.unlock()
        all.filter(\.isRunning).forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(timeout)
        while all.contains(where: \.isRunning), Date() < deadline { usleep(20_000) }
        for p in all where p.isRunning {
            kill(p.processIdentifier, SIGKILL)
            p.waitUntilExit()
        }
        lock.lock(); running.removeAll(); lock.unlock()
        persist()
    }

    /// Kills processes recorded by a previous run that are still running the same executable.
    func killStale() {
        guard let recordFile = recordFile else { return }
        defer { try? FileManager.default.removeItem(at: recordFile) }
        guard let data = try? Data(contentsOf: recordFile),
              let stale = try? JSONDecoder().decode([Record].self, from: data) else { return }
        for r in stale where Self.executablePath(of: r.pid) == r.path {
            kill(r.pid, SIGKILL)
        }
    }

    static func executablePath(of pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buf)).resolvingSymlinksInPath().path
    }

    private func persist() {
        guard let recordFile = recordFile else { return }
        let list = records
        if list.isEmpty { try? FileManager.default.removeItem(at: recordFile); return }
        try? FileManager.default.createDirectory(at: recordFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(list).write(to: recordFile, options: .atomic)
    }
}
