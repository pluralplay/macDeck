import XCTest
@testable import macDeck

final class NodeRuntimeTests: XCTestCase {
    let shasums = """
    1111111111111111111111111111111111111111111111111111111111111111  node-v20.18.1-aix-ppc64.tar.gz
    2222222222222222222222222222222222222222222222222222222222222222  node-v20.18.1-darwin-arm64.tar.gz
    3333333333333333333333333333333333333333333333333333333333333333  node-v20.18.1-darwin-arm64.tar.xz
    4444444444444444444444444444444444444444444444444444444444444444  node-v20.18.1-darwin-x64.tar.gz
    5555555555555555555555555555555555555555555555555555555555555555  node-v20.18.1-linux-x64.tar.gz
    """

    func testArchAndVersionParsing() {
        XCTAssertEqual(NodeRuntime.nodeArch(machine: "arm64"), "arm64")
        XCTAssertEqual(NodeRuntime.nodeArch(machine: "x86_64"), "x64")
        XCTAssertTrue(["arm64", "x64"].contains(NodeRuntime.machineArch()))
        XCTAssertEqual(NodeRuntime.major("20"), "20")
        XCTAssertEqual(NodeRuntime.major("v18.19.0"), "18")
        XCTAssertEqual(NodeRuntime.major("garbage"), "20")
        XCTAssertEqual(NodeRuntime.releaseDirectory(major: "20").absoluteString, "https://nodejs.org/dist/latest-v20.x/")
    }

    func testPicksTarballForArch() {
        XCTAssertEqual(NodeRuntime.pickBuild(shasums: shasums, arch: "arm64")?.file, "node-v20.18.1-darwin-arm64.tar.gz")
        XCTAssertEqual(NodeRuntime.pickBuild(shasums: shasums, arch: "arm64")?.sha256, String(repeating: "2", count: 64))
        XCTAssertEqual(NodeRuntime.pickBuild(shasums: shasums, arch: "x64")?.file, "node-v20.18.1-darwin-x64.tar.gz")
        XCTAssertNil(NodeRuntime.pickBuild(shasums: shasums, arch: "ppc"))
    }

    func testSHA256() {
        XCTAssertEqual(NodeRuntime.sha256Hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// A tarball shaped like nodejs.org's: node-v20.0.0-darwin-<arch>/bin/node.
    func makeTarball(arch: String) throws -> Data {
        let work = PluginFixtures.tempDir("tarsrc")
        let root = work.appendingPathComponent("node-v20.0.0-darwin-\(arch)/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let node = root.appendingPathComponent("node")
        try Data("#!/bin/sh\necho fake-node\n".utf8).write(to: node)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: node.path)
        let tgz = work.appendingPathComponent("n.tar.gz")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = ["-czf", tgz.path, "-C", work.path, "node-v20.0.0-darwin-\(arch)"]
        try p.run(); p.waitUntilExit()
        return try Data(contentsOf: tgz)
    }

    func testDownloadsVerifiesAndInstallsOnce() throws {
        let tarball = try makeTarball(arch: "arm64")
        let sums = "\(NodeRuntime.sha256Hex(tarball))  node-v20.0.0-darwin-arm64.tar.gz\n"
        var fetched: [String] = []
        let dir = PluginFixtures.tempDir("runtimes")
        let rt = NodeRuntime(directory: dir, arch: "arm64") { url in
            fetched.append(url.absoluteString)
            return url.lastPathComponent == "SHASUMS256.txt" ? Data(sums.utf8) : tarball
        }
        var statuses: [String] = []
        let node = try rt.ensure(version: "20") { statuses.append($0) }
        XCTAssertEqual(node.path, dir.appendingPathComponent("node-v20/bin/node").path)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: node.path))
        XCTAssertEqual(fetched, ["https://nodejs.org/dist/latest-v20.x/SHASUMS256.txt",
                                 "https://nodejs.org/dist/latest-v20.x/node-v20.0.0-darwin-arm64.tar.gz"])
        XCTAssertEqual(statuses.count, 1)
        _ = try rt.ensure(version: "v20.1")
        XCTAssertEqual(fetched.count, 2, "already installed")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".tmp") }
        XCTAssertEqual(leftovers, [])
    }

    func testChecksumMismatchInstallsNothing() throws {
        let tarball = try makeTarball(arch: "x64")
        let sums = "\(String(repeating: "0", count: 64))  node-v20.0.0-darwin-x64.tar.gz\n"
        let dir = PluginFixtures.tempDir("runtimes")
        let rt = NodeRuntime(directory: dir, arch: "x64") { $0.lastPathComponent == "SHASUMS256.txt" ? Data(sums.utf8) : tarball }
        XCTAssertThrowsError(try rt.ensure(version: "20")) { error in
            XCTAssertEqual(error as? NodeRuntime.RuntimeError, .checksumMismatch("node-v20.0.0-darwin-x64.tar.gz"))
        }
        XCTAssertNil(rt.installedNode(major: "20"))
    }

    func testMissingBuildAndNetworkErrors() {
        let dir = PluginFixtures.tempDir("runtimes")
        let none = NodeRuntime(directory: dir, arch: "arm64") { _ in Data("nothing here".utf8) }
        XCTAssertThrowsError(try none.ensure(version: "20")) { XCTAssertEqual($0 as? NodeRuntime.RuntimeError, .noBuild("darwin-arm64 v20")) }
        struct Offline: Error {}
        let offline = NodeRuntime(directory: dir, arch: "arm64") { _ in throw Offline() }
        XCTAssertThrowsError(try offline.ensure(version: "20"))
    }

    func testFolderNeedingNpmInstall() throws {
        let dir = PluginFixtures.tempDir("npm")
        let code = dir.appendingPathComponent("plugin/index.js")
        try FileManager.default.createDirectory(at: code.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertNil(NodeRuntime.folderNeedingInstall(code: code, pluginFolder: dir))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("plugin/package.json"))
        XCTAssertEqual(NodeRuntime.folderNeedingInstall(code: code, pluginFolder: dir)?.lastPathComponent, "plugin")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("plugin/node_modules"), withIntermediateDirectories: true)
        XCTAssertNil(NodeRuntime.folderNeedingInstall(code: code, pluginFolder: dir))
    }

    func testEnvironmentPutsRuntimeFirstOnPath() {
        let env = NodeRuntime.environment(node: URL(fileURLWithPath: "/rt/node-v20/bin/node"))
        XCTAssertTrue(env["PATH"]?.hasPrefix("/rt/node-v20/bin:") ?? false)
    }
}

final class RestartPolicyTests: XCTestCase {
    func testBacksOffThenGivesUp() {
        var p = RestartPolicy(delays: [1, 3, 10], stableAfter: 60)
        XCTAssertEqual(p.nextDelay(afterRunning: 2), 1)
        XCTAssertEqual(p.nextDelay(afterRunning: 2), 3)
        XCTAssertEqual(p.nextDelay(afterRunning: 2), 10)
        XCTAssertNil(p.nextDelay(afterRunning: 2))
    }

    func testLongRunResetsBackoff() {
        var p = RestartPolicy(delays: [1, 3], stableAfter: 60)
        _ = p.nextDelay(afterRunning: 1)
        _ = p.nextDelay(afterRunning: 1)
        XCTAssertEqual(p.nextDelay(afterRunning: 120), 1)
    }

    func testMachOCheck() throws {
        XCTAssertTrue(ProcessPluginRunner.isMachOExecutable(URL(fileURLWithPath: "/bin/ls")))
        let script = PluginFixtures.tempDir("macho").appendingPathComponent("s.sh")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        XCTAssertFalse(ProcessPluginRunner.isMachOExecutable(script))
        XCTAssertFalse(ProcessPluginRunner.isMachOExecutable(URL(fileURLWithPath: "/nope")))
        // A Mach-O that lost its executable bit in an archive gets it back; scripts don't.
        let copy = script.deletingLastPathComponent().appendingPathComponent("tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/ls"), to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path)
        XCTAssertFalse(ProcessPluginRunner.isMachOExecutable(copy))
        XCTAssertTrue(ProcessPluginRunner.prepareNative(copy))
        XCTAssertTrue(ProcessPluginRunner.isMachOExecutable(copy))
        XCTAssertFalse(ProcessPluginRunner.prepareNative(script))
    }

    func testProcessRunnerSpawnsWithArgumentsAndReportsExit() throws {
        let dir = PluginFixtures.tempDir("proc")
        PluginLogs.directory = dir
        let out = dir.appendingPathComponent("args.txt")
        let runner = ProcessPluginRunner(pluginUUID: "com.test.proc") { _ in
            (URL(fileURLWithPath: "/bin/sh"), ["-c", "printf '%s\\n' \"$*\" > '\(out.path)'; exit 3", "sh"], dir, ProcessInfo.processInfo.environment)
        }
        let exited = expectation(description: "exit")
        var reason = ""
        runner.onExit = { reason = $0; exited.fulfill() }
        runner.start(port: 999, pluginUUID: "PU", info: "{\"a\":1}")
        wait(for: [exited], timeout: 10)
        XCTAssertEqual(reason, "exit status 3")
        XCTAssertEqual(try String(contentsOf: out), "-port 999 -pluginUUID PU -registerEvent registerPlugin -info {\"a\":1}\n")
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("com.test.proc.log")).contains("exited with status 3"))
    }

    func testStoppedProcessDoesNotReportExit() throws {
        let dir = PluginFixtures.tempDir("proc")
        PluginLogs.directory = dir
        let runner = ProcessPluginRunner(pluginUUID: "com.test.stop") { _ in
            (URL(fileURLWithPath: "/bin/sh"), ["-c", "sleep 30", "sh"], dir, [:])
        }
        var exits = 0
        runner.onExit = { _ in exits += 1 }
        runner.start(port: 1, pluginUUID: "x", info: "{}")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        runner.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(exits, 0)
    }
}
