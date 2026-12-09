import XCTest
@testable import macDeck

/// The catalog lives in our repository: every entry is a folder under `Plugins/`, and the app refreshes the list from GitHub.
final class RepoCatalogTests: XCTestCase {
    var fx: PluginFixtures!
    var library: PluginLibrary!
    var installer: PluginInstaller!
    let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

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

    func testCatalogPointsAtOurRepositoryAndEveryEntryIsInIt() throws {
        let catalog = try PluginCatalog.bundled()
        XCTAssertEqual(catalog.repository, "pluralplay/macDeck")
        XCTAssertEqual(catalog.branch, "main")
        XCTAssertEqual(catalog.plugins.count, 9)
        for e in catalog.plugins {
            XCTAssertTrue(e.path.hasPrefix("Plugins/") && e.path.hasSuffix(".sdPlugin"), e.path)
            let m = try PluginManifest.load(from: repoRoot.appendingPathComponent(e.path))
            XCTAssertEqual(m.uuid, e.uuid)
            XCTAssertEqual(m.version, e.version, e.uuid)
            XCTAssertNotEqual(m.runtime, .unsupported, e.uuid)
        }
    }

    func testRepoCopiesCarryNoWindowsBinaries() throws {
        let files = FileManager.default.enumerator(at: repoRoot.appendingPathComponent("Plugins"), includingPropertiesForKeys: nil)!
        let windows = files.compactMap { $0 as? URL }.filter { ["exe", "dll"].contains($0.pathExtension.lowercased()) || $0.path.contains("win32-x64") }
        XCTAssertEqual(windows.map(\.lastPathComponent), [])
    }

    func catalogJSON(repository: String = "pluralplay/macDeck", version: String = "9.9") -> Data {
        Data("""
        {"repository":"\(repository)","branch":"main","plugins":[
          {"uuid":"com.mirabox.counter","name":"Counter","version":"\(version)","path":"Plugins/com.mirabox.counter.sdPlugin",
           "runtime":"html","description":{"en":"Counts","ru":"Считает"},"bundled":"com.mirabox.counter.sdPlugin"}]}
        """.utf8)
    }

    func testLatestCatalogIsFetchedFromOurRepository() async throws {
        StubURLProtocol.set(PluginCatalog.remoteURL.absoluteString, body: catalogJSON())
        let latest = try await PluginCatalog.fetchLatest(session: StubURLProtocol.session())
        XCTAssertEqual(PluginCatalog.remoteURL.absoluteString,
                       "https://raw.githubusercontent.com/pluralplay/macDeck/main/macDeck/Resources/PluginCatalog.json")
        XCTAssertEqual(latest.plugins.map(\.version), ["9.9"])
    }

    func testCatalogFromAnotherRepositoryIsRejected() async throws {
        StubURLProtocol.set(PluginCatalog.remoteURL.absoluteString, body: catalogJSON(repository: "evil/repo"))
        do {
            _ = try await PluginCatalog.fetchLatest(session: StubURLProtocol.session())
            XCTFail("accepted a foreign repository")
        } catch {}
    }

    func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testModelSwitchesToTheFetchedCatalogAndKeepsTheBundledOneOnFailure() throws {
        let model = PluginsModel(library: library, installer: installer, session: StubURLProtocol.session())
        model.refreshCatalog()
        waitUntil { StubURLProtocol.requested.contains(PluginCatalog.remoteURL.absoluteString) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(model.catalog?.plugins.count, 9, "a 404 keeps the bundled catalog")

        StubURLProtocol.set(PluginCatalog.remoteURL.absoluteString, body: catalogJSON())
        model.refreshCatalog()
        waitUntil { model.catalog?.plugins.count == 1 }
        XCTAssertEqual(model.catalog?.plugins.first?.version, "9.9")
    }

    func testNewerVersionInTheRepositoryIsDownloadedInsteadOfTheBundledCopy() throws {
        let latest = try JSONDecoder().decode(PluginCatalog.self, from: catalogJSON())
        let manifest = #"{"UUID":"com.mirabox.counter","Name":"Counter","Version":"9.9","CodePath":"index.html","Actions":[{"UUID":"com.mirabox.counter.a","States":[{}]}]}"#
        let raw = "https://raw.githubusercontent.com/pluralplay/macDeck/main/Plugins/com.mirabox.counter.sdPlugin/"
        StubURLProtocol.set(raw + "manifest.json", body: Data(manifest.utf8))
        StubURLProtocol.set(raw + "index.html", body: Data("<html></html>".utf8))
        let tree: [String: Any] = ["sha": "x", "truncated": false, "tree": [
            ["path": "Plugins/com.mirabox.counter.sdPlugin/manifest.json", "mode": "100644", "type": "blob", "size": manifest.utf8.count],
            ["path": "Plugins/com.mirabox.counter.sdPlugin/index.html", "mode": "100644", "type": "blob", "size": 13]]]
        StubURLProtocol.set("https://api.github.com/repos/pluralplay/macDeck/git/trees/main?recursive=1",
                            body: try JSONSerialization.data(withJSONObject: tree))
        let model = PluginsModel(library: library, installer: installer, catalog: latest, session: StubURLProtocol.session())
        model.install(latest.plugins[0])
        waitUntil { library.plugin(uuid: "com.mirabox.counter") != nil }
        XCTAssertEqual(library.plugin(uuid: "com.mirabox.counter")?.version, "9.9")
    }

    func testSameVersionInstallsFromTheAppWithoutNetwork() throws {
        let bundled = try PluginCatalog.bundled()
        let counter = try XCTUnwrap(bundled.plugins.first { $0.uuid == "com.mirabox.counter" })
        let model = PluginsModel(library: library, installer: installer, catalog: bundled, session: StubURLProtocol.session())
        model.install(counter)
        waitUntil { library.plugin(uuid: "com.mirabox.counter") != nil }
        XCTAssertNotNil(library.plugin(uuid: "com.mirabox.counter"))
        XCTAssertEqual(StubURLProtocol.requested, [])
    }
}
