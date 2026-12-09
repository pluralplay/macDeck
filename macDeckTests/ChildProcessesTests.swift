import XCTest
@testable import macDeck

final class ChildProcessesTests: XCTestCase {
    /// A process that ignores SIGTERM.
    func stubborn() throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", "$SIG{TERM}='IGNORE'; sleep 30"]
        try p.run()
        Thread.sleep(forTimeInterval: 0.2)
        return p
    }

    func testTerminateAllKillsProcessesThatIgnoreSIGTERM() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pids-\(UUID().uuidString).json")
        let registry = ChildProcesses(recordFile: file)
        let p = try stubborn()
        registry.add(p)
        registry.terminateAll(timeout: 0.5)
        XCTAssertFalse(p.isRunning)
    }

    func testStaleProcessesFromACrashedRunAreKilledOnNextLaunch() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pids-\(UUID().uuidString).json")
        let p = try stubborn()
        ChildProcesses(recordFile: file).add(p)           // the "crashed" run leaves its record behind
        ChildProcesses(recordFile: file).killStale()      // the next launch
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(p.isRunning)
    }

    func testStaleRecordForAnotherProgramIsLeftAlone() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pids-\(UUID().uuidString).json")
        let p = try stubborn()
        defer { kill(p.processIdentifier, SIGKILL) }
        // Same PID but recorded as a different executable (PID reused by another program).
        try JSONEncoder().encode([ChildProcesses.Record(pid: p.processIdentifier, path: "/usr/bin/true")]).write(to: file)
        ChildProcesses(recordFile: file).killStale()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(p.isRunning)
    }

    func testFinishedProcessesLeaveTheRecord() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pids-\(UUID().uuidString).json")
        let registry = ChildProcesses(recordFile: file)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try p.run(); p.waitUntilExit()
        registry.add(p)
        registry.remove(p)
        XCTAssertEqual(registry.records, [])
    }
}
