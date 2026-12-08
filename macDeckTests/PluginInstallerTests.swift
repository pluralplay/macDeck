import XCTest
import Darwin
@testable import macDeck

final class PluginInstallerTests: XCTestCase {
    var fx: PluginFixtures!
    var library: PluginLibrary!
    var installer: PluginInstaller!
    var trashed: [URL] = []
    let fm = FileManager.default

    override func setUpWithError() throws {
        fx = PluginFixtures()
        library = PluginLibrary(directory: fx.dir("installed"))
        installer = PluginInstaller(library: library, temporaryDirectory: fx.dir("tmp"))
        trashed = []
        installer.trash = { [unowned self] url in
            self.trashed.append(url)
            try FileManager.default.removeItem(at: url)
        }
    }

    override func tearDown() { fx.cleanUp() }

    var installedDir: URL { library.directory }

    /// Names in the plugins directory, including hidden staging leftovers.
    func installedEntries() throws -> [String] {
        try fm.contentsOfDirectory(atPath: installedDir.path).sorted()
    }

    func assertInstallFails(_ url: URL, file: StaticString = #filePath, line: UInt = #line,
                            _ check: (PluginInstaller.InstallError) -> Bool) {
        XCTAssertThrowsError(try installer.install(from: url), file: file, line: line) { error in
            guard let e = error as? PluginInstaller.InstallError else { return XCTFail("wrong error \(error)", file: file, line: line) }
            XCTAssertTrue(check(e), "unexpected \(e)", file: file, line: line)
            XCTAssertFalse((e.errorDescription ?? "").isEmpty, file: file, line: line)
        }
    }

    // MARK: - Sources

    func testInstallsStreamDeckPluginFile() throws {
        let src = try fx.plugin("com.test.counter", files: ["images/icon.png": "png"])
        let archive = try fx.zip(src, as: "com.test.counter.streamDeckPlugin")
        let manifest = try installer.install(from: archive)
        XCTAssertEqual(manifest.uuid, "com.test.counter")
        XCTAssertEqual(manifest.folder.lastPathComponent, "com.test.counter.sdPlugin")
        XCTAssertTrue(fm.fileExists(atPath: installedDir.appendingPathComponent("com.test.counter.sdPlugin/images/icon.png").path))
        XCTAssertEqual(library.plugins.map(\.uuid), ["com.test.counter"])
        XCTAssertEqual(try installedEntries(), ["com.test.counter.sdPlugin"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: fx.dir("tmp").path), [], "temp files left behind")
    }

    func testInstallsZipFile() throws {
        let src = try fx.plugin("com.test.zip")
        let archive = try fx.zip(src, as: "whatever.zip")
        XCTAssertEqual(try installer.install(from: archive).uuid, "com.test.zip")
    }

    func testInstallsFromFolderByCopying() throws {
        let src = try fx.plugin("com.test.folder")
        try installer.install(from: src)
        XCTAssertTrue(fm.fileExists(atPath: src.appendingPathComponent("manifest.json").path), "source must stay")
        XCTAssertEqual(library.plugins.map(\.uuid), ["com.test.folder"])
    }

    func testInstallsZipWithPluginInsideAWrapperFolder() throws {
        let wrapper = fx.dir("wrapper")
        try fx.plugin("com.test.nested", in: wrapper)
        let archive = try fx.zip(wrapper, as: "nested.zip")
        XCTAssertEqual(try installer.install(from: archive).uuid, "com.test.nested")
    }

    // MARK: - Rejections

    func testRejectsZipSlip() throws {
        let evil = try fx.rawZip([
            ("com.evil.sdPlugin/manifest.json", #"{"Name":"Evil","CodePath":"index.html"}"#),
            ("com.evil.sdPlugin/index.html", "x"),
            ("../../escaped.txt", "pwned"),
        ], as: "evil.streamDeckPlugin")
        assertInstallFails(evil) { if case .unsafeEntry = $0 { return true } else { return false } }
        XCTAssertNil(FileManager.default.enumerator(atPath: fx.root.path)?.allObjects
            .compactMap { $0 as? String }.first { $0.hasSuffix("escaped.txt") })
        XCTAssertEqual(try installedEntries(), [])
    }

    func testRejectsAbsoluteEntry() throws {
        let evil = try fx.rawZip([
            ("com.evil.sdPlugin/manifest.json", #"{"Name":"Evil","CodePath":"index.html"}"#),
            ("/tmp/macdeck-absolute.txt", "pwned"),
        ], as: "abs.zip")
        assertInstallFails(evil) { if case .unsafeEntry = $0 { return true } else { return false } }
    }

    func testRejectsSymlinkPointingOutside() throws {
        let src = try fx.plugin("com.test.link")
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("evil").path, withDestinationPath: "/etc/hosts")
        assertInstallFails(src) { if case .unsafeEntry = $0 { return true } else { return false } }
        let archive = try fx.zip(src, as: "link.streamDeckPlugin")
        assertInstallFails(archive) { if case .unsafeEntry = $0 { return true } else { return false } }

        let src2 = try fx.plugin("com.test.link2", files: ["sub/a.txt": "a"])
        try fm.createSymbolicLink(atPath: src2.appendingPathComponent("sub/up").path, withDestinationPath: "../../..")
        assertInstallFails(src2) { if case .unsafeEntry = $0 { return true } else { return false } }
        XCTAssertEqual(try installedEntries(), [])
    }

    func testAllowsSymlinkInsidePlugin() throws {
        let src = try fx.plugin("com.test.innerlink", files: ["lib/real.js": "x"])
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("alias.js").path, withDestinationPath: "lib/real.js")
        let archive = try fx.zip(src, as: "inner.streamDeckPlugin")
        try installer.install(from: archive)
        let link = installedDir.appendingPathComponent("com.test.innerlink.sdPlugin/alias.js")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), "lib/real.js")
    }

    func testRejectsWindowsOnlyPlugin() throws {
        let src = try fx.plugin("com.test.win", platforms: ["windows"])
        assertInstallFails(src) { if case .notForMac = $0 { return true } else { return false } }
    }

    func testRejectsUnsupportedRuntime() throws {
        let src = try fx.plugin("com.test.exe", codePath: "plugin.exe", files: ["plugin.exe": "MZ"])
        assertInstallFails(src) { if case .unsupportedRuntime = $0 { return true } else { return false } }
    }

    func testRejectsMissingCode() throws {
        let src = try fx.plugin("com.test.nocode")
        try fm.removeItem(at: src.appendingPathComponent("index.html"))
        assertInstallFails(src) { if case .missingCode = $0 { return true } else { return false } }
    }

    func testRejectsBrokenManifest() throws {
        let src = try fx.plugin("com.test.broken")
        try Data("{nope".utf8).write(to: src.appendingPathComponent("manifest.json"))
        assertInstallFails(src) { if case .invalidManifest = $0 { return true } else { return false } }
    }

    func testRejectsArchiveWithoutPlugin() throws {
        let d = fx.dir("empty-plugin")
        try Data("hi".utf8).write(to: d.appendingPathComponent("readme.txt"))
        let archive = try fx.zip(d, as: "nothing.zip")
        assertInstallFails(archive) { if case .noPlugin = $0 { return true } else { return false } }
        let garbage = fx.dir("g").appendingPathComponent("garbage.streamDeckPlugin")
        try Data("not a zip".utf8).write(to: garbage)
        assertInstallFails(garbage) { if case .unreadableArchive = $0 { return true } else { return false } }
    }

    func testRejectsArchiveWithSeveralPlugins() throws {
        let d = fx.dir("two")
        try fx.plugin("com.test.one", in: d)
        try fx.plugin("com.test.two", in: d)
        let archive = try fx.zip(d, as: "two.zip")
        assertInstallFails(archive) { if case .multiplePlugins = $0 { return true } else { return false } }
    }

    // MARK: - Updates

    func testUpdateReplacesOnlyAfterValidation() throws {
        var updated: [String] = []
        installer.onWillUpdate = { updated.append($0) }
        try installer.install(from: try fx.plugin("com.test.up", version: "1.0", files: ["old.txt": "old"]))
        XCTAssertEqual(updated, [])

        let bad = try fx.plugin("com.test.up", version: "2.0", platforms: ["windows"])
        XCTAssertThrowsError(try installer.install(from: bad))
        XCTAssertEqual(library.plugin(uuid: "com.test.up")?.version, "1.0")
        XCTAssertTrue(fm.fileExists(atPath: installedDir.appendingPathComponent("com.test.up.sdPlugin/old.txt").path))

        try installer.install(from: try fx.plugin("com.test.up", version: "2.0", files: ["new.txt": "new"]))
        XCTAssertEqual(updated, ["com.test.up"])
        XCTAssertEqual(library.plugin(uuid: "com.test.up")?.version, "2.0")
        XCTAssertFalse(fm.fileExists(atPath: installedDir.appendingPathComponent("com.test.up.sdPlugin/old.txt").path))
        XCTAssertEqual(try installedEntries(), ["com.test.up.sdPlugin"], "no staging or backup leftovers")
    }

    // MARK: - Native plugins

    func testMakesNativeExecutableRunnableAndClearsQuarantine() throws {
        let src = try fx.plugin("com.test.native", codePath: "bin/tool", codeKey: "CodePathMac", files: ["bin/tool": "#!/bin/sh\n"])
        let tool = src.appendingPathComponent("bin/tool")
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tool.path)
        let q = "0081;00000000;macDeckTest;"
        for url in [tool, src.appendingPathComponent("manifest.json")] {
            XCTAssertEqual(setxattr(url.path, "com.apple.quarantine", q, q.utf8.count, 0, 0), 0)
        }
        let manifest = try installer.install(from: src)
        guard case .native(let exe) = manifest.runtime else { return XCTFail("not native") }
        XCTAssertTrue(fm.isExecutableFile(atPath: exe.path))
        for path in [exe.path, manifest.folder.appendingPathComponent("manifest.json").path] {
            XCTAssertEqual(getxattr(path, "com.apple.quarantine", nil, 0, 0, 0), -1, "quarantine left on \(path)")
        }
    }

    // MARK: - Uninstall

    func testUninstallCallsHookThenTrashes() throws {
        try installer.install(from: try fx.plugin("com.test.bye"))
        var events: [String] = []
        installer.onWillUninstall = { uuid in
            events.append("hook \(uuid)")
            XCTAssertTrue(self.trashed.isEmpty, "hook must run before the folder goes away")
        }
        try installer.uninstall(uuid: "com.test.bye")
        XCTAssertEqual(events, ["hook com.test.bye"])
        XCTAssertEqual(trashed.map(\.lastPathComponent), ["com.test.bye.sdPlugin"])
        XCTAssertTrue(library.plugins.isEmpty)
        XCTAssertThrowsError(try installer.uninstall(uuid: "com.test.bye"))
    }
}
