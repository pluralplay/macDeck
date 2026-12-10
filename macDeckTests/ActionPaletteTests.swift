import XCTest
@testable import macDeck

final class ActionPaletteTests: XCTestCase {
    var dir: URL!
    var library: PluginLibrary!
    var icons: URL!

    override func setUpWithError() throws {
        dir = SDKFixtures.tempDir("palette")
        icons = dir.appendingPathComponent("icons")
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        let plugins = dir.appendingPathComponent("Plugins")
        try SDKFixtures.makePlugin(in: plugins, uuid: "com.test.weather", manifest: #"""
        {"Name":"Weather","Version":"1","CodePath":"index.html","OS":[{"Platform":"mac"}],
         "Actions":[{"UUID":"com.test.weather.now","Name":"Now","States":[{}]},
                    {"UUID":"com.test.weather.hidden","Name":"Hidden","VisibleInActionsList":false,"States":[{}]},
                    {"UUID":"com.test.weather.knob","Name":"Knob","Controllers":["Encoder"],"States":[{}]}]}
        """#, files: ["index.html": "<html></html>"])
        library = PluginLibrary(directory: plugins)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testBuiltInGroupsWithoutPlugins() {
        let groups = ActionPalette.groups(plugins: [])
        XCTAssertEqual(groups.map(\.id), ["builtin.system", "builtin.media", "builtin.pages"])
        XCTAssertEqual(groups[1].entries.count, MediaKey.allCases.count)
        XCTAssertTrue(groups.allSatisfy { !$0.entries.isEmpty })
    }

    func testInstalledPluginBecomesAGroupWithKeyActionsOnly() {
        let groups = ActionPalette.groups(plugins: library.plugins)
        let weather = groups.first { $0.id == "plugin.com.test.weather" }
        XCTAssertEqual(weather?.title, "Weather")
        XCTAssertEqual(weather?.isPlugin, true)
        XCTAssertTrue(groups.filter { $0.id.hasPrefix("builtin.") }.allSatisfy { !$0.isPlugin })
        XCTAssertEqual(weather?.entries.map(\.item), [.plugin(pluginUUID: "com.test.weather", actionUUID: "com.test.weather.now")])
    }

    func testDragIDsRoundTripAndKeyIndexesAreNotActions() {
        for item in [PaletteItem.builtIn(.openApp), .media(.mute), .page(.next), .plugin(pluginUUID: "a.b", actionUUID: "a.b.c")] {
            XCTAssertEqual(PaletteItem(dragID: item.dragID), item)
        }
        XCTAssertNil(PaletteItem(dragID: "3"))
    }

    func testNoNextPreviousPageInFolder() {
        let pages = ActionPalette.groups(plugins: [], inFolder: true).first { $0.id == "builtin.pages" }!.entries.map(\.item)
        XCTAssertFalse(pages.contains(.page(.next)))
        XCTAssertFalse(pages.contains(.page(.previous)))
        XCTAssertTrue(pages.contains(.builtIn(.folder)))
        XCTAssertTrue(ActionPalette.groups(plugins: []).first { $0.id == "builtin.pages" }!.entries.map(\.item).contains(.page(.next)))
    }

    func testFolderAndMultiPaletteItems() throws {
        for item in [PaletteItem.builtIn(.folder), .builtIn(.multi)] { XCTAssertEqual(PaletteItem(dragID: item.dragID), item) }
        let groups = ActionPalette.groups(plugins: [])
        XCTAssertTrue(groups.first { $0.id == "builtin.pages" }!.entries.map(\.item).contains(.builtIn(.folder)))
        XCTAssertTrue(groups.first { $0.id == "builtin.system" }!.entries.map(\.item).contains(.builtIn(.multi)))
        let fid = UUID()
        let folder = try XCTUnwrap(ActionPalette.keyConfig(for: .builtIn(.folder), library: library, iconsDirectory: icons, newFolder: { fid }))
        XCTAssertEqual(folder.action, .folder(fid))
        XCTAssertEqual(folder.symbol, "folder.fill")
        XCTAssertEqual(folder.title, L("Folder"))
        let multi = try XCTUnwrap(ActionPalette.keyConfig(for: .builtIn(.multi), library: library, iconsDirectory: icons))
        XCTAssertEqual(multi.action, .multi([]))
        XCTAssertEqual(ActionKind(.folder(fid)), .folder)
        XCTAssertEqual(ActionKind(.multi([])), .multi)
        XCTAssertTrue(ActionKind.keyKinds.contains(.folder))
        XCTAssertTrue(ActionKind.keyKinds.contains(.multi))
    }

    func testSearchMatchesActionsAndPluginNames() {
        let groups = ActionPalette.groups(plugins: library.plugins)
        let byAction = ActionPalette.filter(groups, query: "now")
        XCTAssertEqual(byAction.flatMap(\.entries).map(\.item), [.plugin(pluginUUID: "com.test.weather", actionUUID: "com.test.weather.now")])
        let byPlugin = ActionPalette.filter(groups, query: "WEATH")
        XCTAssertEqual(byPlugin.map(\.id), ["plugin.com.test.weather"])
        XCTAssertEqual(ActionPalette.filter(groups, query: "  ").count, groups.count)
    }

    func testDroppingABuiltInActionMakesATextAndIconKey() throws {
        let k = try XCTUnwrap(ActionPalette.keyConfig(for: .media(.playPause), library: library, iconsDirectory: icons))
        XCTAssertEqual(k.style, .iconAndText)
        XCTAssertEqual(k.action, .media(.playPause))
        XCTAssertEqual(k.title, MediaKey.playPause.title)
        XCTAssertNotNil(k.symbol)
        let app = try XCTUnwrap(ActionPalette.keyConfig(for: .builtIn(.openApp), library: library, iconsDirectory: icons))
        XCTAssertEqual(app.action, .openApp(path: ""))
    }

    func testDroppingAPluginActionMakesAPluginKey() throws {
        let k = try XCTUnwrap(ActionPalette.keyConfig(for: .plugin(pluginUUID: "com.test.weather", actionUUID: "com.test.weather.now"),
                                                      library: library, iconsDirectory: icons))
        XCTAssertEqual(k.style, .plugin)
        guard case .plugin(let ref) = k.action else { return XCTFail("plugin action") }
        XCTAssertEqual(ref.actionUUID, "com.test.weather.now")
        XCTAssertNil(ActionPalette.keyConfig(for: .plugin(pluginUUID: "missing", actionUUID: "x"), library: library, iconsDirectory: icons))
    }

    func testPluginStyleWithoutPluginActionLoadsAsTextAndIcon() throws {
        let k = KeyConfig(style: .plugin, title: "Finder", action: .openApp(path: "/x.app"))
        let loaded = try JSONDecoder().decode(KeyConfig.self, from: JSONEncoder().encode(k))
        XCTAssertEqual(loaded.style, .iconAndText)
    }
}
