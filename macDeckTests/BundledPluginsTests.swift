import XCTest
@testable import macDeck

final class BundledPluginsTests: XCTestCase {
    func testEveryBundledCatalogEntryShipsInTheAppWithMatchingManifest() throws {
        let catalog = try PluginCatalog.bundled()
        let bundled = catalog.plugins.filter { $0.bundled != nil }
        XCTAssertEqual(bundled.count, 7, "Speed Test and Switch Audio are download-only")
        for entry in bundled {
            let folder = try XCTUnwrap(PluginCatalog.bundledFolder(for: entry), entry.uuid)
            let m = try PluginManifest.load(from: folder)
            XCTAssertEqual(m.uuid, entry.uuid)
            XCTAssertEqual(m.version, entry.version, entry.uuid)
        }
    }

    func testAppCarriesOnlyTheBundledPlugins() throws {
        let catalog = try PluginCatalog.bundled()
        let dir = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("Plugins")
        let shipped = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".sdPlugin") }
        XCTAssertEqual(Set(shipped), Set(catalog.plugins.compactMap(\.bundled)), "download-only plugins must stay out of the app")
    }

    func testRemoteEntriesHaveNoBundledFolder() throws {
        let entry = PluginCatalog.Entry(uuid: "x.y", name: "X", version: "1", path: "Plugins/x", runtime: .html, descriptions: [:])
        XCTAssertNil(PluginCatalog.bundledFolder(for: entry))
    }

    func testInstallingABundledPluginNeedsNoNetwork() throws {
        let dir = SDKFixtures.tempDir("bundled-install")
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = PluginLibrary(directory: dir.appendingPathComponent("Plugins"))
        let installer = PluginInstaller(library: library)
        let catalog = try PluginCatalog.bundled()
        let counter = try XCTUnwrap(catalog.plugins.first { $0.uuid == "com.mirabox.counter" })
        let model = PluginsModel(library: library, installer: installer, catalog: catalog)
        model.install(counter)
        let deadline = Date().addingTimeInterval(5)
        while library.plugin(uuid: "com.mirabox.counter") == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNotNil(library.plugin(uuid: "com.mirabox.counter"))
    }
}
