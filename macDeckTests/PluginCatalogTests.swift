import XCTest
@testable import macDeck

final class PluginCatalogTests: XCTestCase {
    var fx: PluginFixtures!
    var library: PluginLibrary!
    var installer: PluginInstaller!

    override func setUpWithError() throws {
        fx = PluginFixtures()
        library = PluginLibrary(directory: fx.dir("installed"))
        installer = PluginInstaller(library: library, temporaryDirectory: fx.dir("tmp"))
        StubURLProtocol.reset()
    }

    override func tearDown() {
        fx.cleanUp()
        StubURLProtocol.reset()
    }

    // MARK: - Bundled catalog

    func testBundledCatalogIsComplete() throws {
        let catalog = try PluginCatalog.bundled()
        XCTAssertEqual(catalog.repository, "MiraboxSpace/StreamDock-Plugins")
        XCTAssertEqual(catalog.branch, "main")
        XCTAssertGreaterThanOrEqual(catalog.plugins.count, 8)
        XCTAssertEqual(Set(catalog.plugins.map(\.uuid)).count, catalog.plugins.count, "duplicate uuid")
        for e in catalog.plugins {
            XCTAssertFalse(e.name.isEmpty)
            XCTAssertFalse(e.version.isEmpty, e.uuid)
            XCTAssertFalse(e.path.isEmpty, e.uuid)
            XCTAssertFalse(e.path.hasSuffix("/"), e.uuid)
            XCTAssertFalse(e.description(language: "en").isEmpty, e.uuid)
            XCTAssertNotEqual(e.description(language: "ru"), e.description(language: "en"), "\(e.uuid) needs ru")
        }
        XCTAssertNotNil(catalog.plugins.first { $0.uuid == "com.mirabox.counter" && $0.runtime == .html })
        XCTAssertNotNil(catalog.plugins.first { $0.runtime == .native })
        XCTAssertNotNil(catalog.plugins.first { $0.runtime == .node })
    }

    func testVersionComparison() {
        XCTAssertTrue(PluginCatalog.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertTrue(PluginCatalog.isNewer("2.0", than: "1.9.9"))
        XCTAssertFalse(PluginCatalog.isNewer("2.0.2", than: "2.0.260818"))
        XCTAssertFalse(PluginCatalog.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(PluginCatalog.isNewer("1.0.0", than: "1.0"))
        XCTAssertTrue(PluginCatalog.isNewer("1.0.1", than: "1.0"))
    }

    func testStatus() throws {
        let entry = PluginCatalog.Entry(uuid: "com.test.cat", name: "Cat", version: "1.2", path: "P/com.test.cat.sdPlugin",
                                        runtime: .html, descriptions: ["en": "A cat"])
        XCTAssertEqual(PluginCatalog.status(of: entry, installed: nil), .notInstalled)
        let old = try PluginManifest.load(from: try fx.plugin("com.test.cat", version: "1.1"))
        XCTAssertEqual(PluginCatalog.status(of: entry, installed: old), .updateAvailable(installed: "1.1"))
        let same = try PluginManifest.load(from: try fx.plugin("com.test.cat", version: "1.2"))
        XCTAssertEqual(PluginCatalog.status(of: entry, installed: same), .installed)
    }

    // MARK: - Download

    let entry = PluginCatalog.Entry(uuid: "com.test.remote", name: "Remote", version: "1.0",
                                    path: "Plugins/com.test.remote.sdPlugin", runtime: .native,
                                    descriptions: ["en": "Remote"], exclude: ["big"])
    let api = "https://api.github.com/repos/Owner/Repo/git/trees/main?recursive=1"
    let raw = "https://raw.githubusercontent.com/Owner/Repo/main/"

    func stubTree(_ items: [[String: Any]], truncated: Bool = false) throws {
        let body = try JSONSerialization.data(withJSONObject: ["sha": "x", "tree": items, "truncated": truncated])
        StubURLProtocol.set(api, body: body)
    }

    func blob(_ path: String, _ text: String, mode: String = "100644") -> [String: Any] {
        StubURLProtocol.set(raw + path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!, body: Data(text.utf8))
        return ["path": path, "mode": mode, "type": "blob", "size": text.utf8.count]
    }

    func downloader() -> CatalogDownloader {
        CatalogDownloader(repository: "Owner/Repo", branch: "main", session: StubURLProtocol.session(),
                          installer: installer, temporaryDirectory: fx.dir("tmp"))
    }

    func testInstallDownloadsOnlyTheEntryFiles() async throws {
        let manifest = #"{"Name":"Remote","Version":"1.0","CodePathMac":"bin/tool","OS":[{"Platform":"mac"}],"Actions":[]}"#
        try stubTree([
            ["path": "Plugins", "mode": "040000", "type": "tree"],
            blob("Plugins/com.test.remote.sdPlugin/manifest.json", manifest),
            blob("Plugins/com.test.remote.sdPlugin/bin/tool", "#!/bin/sh\n", mode: "100755"),
            blob("Plugins/com.test.remote.sdPlugin/images/my icon.png", "png"),
            blob("Plugins/com.test.remote.sdPlugin/tool.exe", "MZ"),
            blob("Plugins/com.test.remote.sdPlugin/big/huge.bin", "huge"),
            ["path": "Plugins/com.test.remote.sdPlugin/link", "mode": "120000", "type": "blob", "size": 4],
            blob("Plugins/com.test.remote.sdPluginX/other.txt", "no"),
            blob("Plugins/other.sdPlugin/manifest.json", "{}"),
        ])
        var progress: [(Int, Int)] = []
        let installed = try await downloader().install(entry) { done, total in progress.append((done, total)) }

        XCTAssertEqual(installed.uuid, "com.test.remote")
        let folder = library.directory.appendingPathComponent("com.test.remote.sdPlugin")
        let files = Set(FileManager.default.enumerator(atPath: folder.path)!.allObjects.compactMap { $0 as? String })
        XCTAssertEqual(files, ["manifest.json", "bin", "bin/tool", "images", "images/my icon.png"])
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent("bin/tool").path))
        XCTAssertEqual(StubURLProtocol.requested.filter { $0.hasPrefix("https://api.github.com") }, [api])
        XCTAssertEqual(progress.last?.0, 3)
        XCTAssertEqual(progress.last?.1, 3)
        XCTAssertEqual(progress.first?.0, 0)
        XCTAssertEqual(library.plugins.map(\.uuid), ["com.test.remote"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fx.dir("tmp").path), [])
    }

    func testRateLimitIsReadable() async throws {
        StubURLProtocol.set(api, status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1900000000"],
                            body: Data(#"{"message":"API rate limit exceeded"}"#.utf8))
        do {
            _ = try await downloader().install(entry) { _, _ in }
            XCTFail("expected an error")
        } catch let e as CatalogDownloader.DownloadError {
            guard case .rateLimited(let reset) = e else { return XCTFail("\(e)") }
            XCTAssertEqual(reset, Date(timeIntervalSince1970: 1_900_000_000))
            XCTAssertFalse((e.errorDescription ?? "").isEmpty)
        }
    }

    func testHTTPErrorOnFile() async throws {
        let manifest = #"{"Name":"Remote","CodePath":"index.html","Actions":[]}"#
        try stubTree([
            blob("Plugins/com.test.remote.sdPlugin/manifest.json", manifest),
            ["path": "Plugins/com.test.remote.sdPlugin/index.html", "mode": "100644", "type": "blob", "size": 3],
        ])
        do {
            _ = try await downloader().install(entry) { _, _ in }
            XCTFail("expected an error")
        } catch let e as CatalogDownloader.DownloadError {
            XCTAssertEqual(e, .http(404))
        }
        XCTAssertTrue(library.plugins.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fx.dir("tmp").path), [])
    }

    func testEmptyEntryAndTruncatedTree() async throws {
        try stubTree([blob("Elsewhere/file.txt", "x")])
        do { _ = try await downloader().install(entry) { _, _ in }; XCTFail() } catch let e as CatalogDownloader.DownloadError {
            XCTAssertEqual(e, .notFound)
        }
        try stubTree([], truncated: true)
        do { _ = try await downloader().install(entry) { _, _ in }; XCTFail() } catch let e as CatalogDownloader.DownloadError {
            XCTAssertEqual(e, .truncated)
        }
    }

    func testSizeMismatchIsRejected() async throws {
        var item = blob("Plugins/com.test.remote.sdPlugin/manifest.json", "{}")
        item["size"] = 999
        try stubTree([item])
        do { _ = try await downloader().install(entry) { _, _ in }; XCTFail() } catch let e as CatalogDownloader.DownloadError {
            XCTAssertEqual(e, .corrupted("manifest.json"))
        }
    }

    // MARK: - Stream Dock import

    func testListsVendorPluginsAndImportsByCopying() throws {
        let vendor = fx.dir("vendor")
        try fx.plugin("com.v.b", in: vendor, name: "Beta", version: "2.0")
        try fx.plugin("com.v.a", in: vendor, name: "Alpha")
        try fx.plugin("com.v.win", in: vendor, name: "Win", platforms: ["windows"])
        try fx.plugin("com.v.exe", in: vendor, name: "Exe", codePath: "x.exe", files: ["x.exe": "MZ"])
        let broken = vendor.appendingPathComponent("broken.sdPlugin")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)

        let found = StreamDockImport.candidates(in: vendor)
        XCTAssertEqual(found.map(\.manifest.name), ["Alpha", "Beta", "Exe", "Win"])
        XCTAssertEqual(found.filter(\.isCompatible).map(\.manifest.uuid), ["com.v.a", "com.v.b"])

        let results = StreamDockImport.importPlugins(found.filter(\.isCompatible), using: installer)
        XCTAssertTrue(results.allSatisfy { if case .success = $0.1 { return true } else { return false } })
        XCTAssertEqual(library.plugins.map(\.uuid), ["com.v.a", "com.v.b"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: vendor.appendingPathComponent("com.v.a.sdPlugin/manifest.json").path))
        XCTAssertTrue(StreamDockImport.candidates(in: fx.dir("missing-vendor")).isEmpty)
    }
}
