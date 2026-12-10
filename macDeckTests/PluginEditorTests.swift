import XCTest
import SwiftUI
@testable import macDeck

final class PluginEditorTests: XCTestCase {
    var dir: URL!
    var library: PluginLibrary!

    override func setUpWithError() throws {
        dir = SDKFixtures.tempDir("editor")
        PluginLogs.directory = dir.appendingPathComponent("Logs")
        let plugins = dir.appendingPathComponent("Plugins")
        let folder = try SDKFixtures.makePlugin(in: plugins, uuid: "com.test.pick", manifest: #"""
        {"Name":"Pick","Version":"1","CodePath":"i.html","PropertyInspectorPath":"pi.html",
         "Actions":[{"UUID":"com.test.pick.shown","Name":"Shown","Settings":{"mode":"a"},"States":[{"Image":"img/key"}]},
                    {"UUID":"com.test.pick.hidden","VisibleInActionsList":false},
                    {"UUID":"com.test.pick.knob","Controllers":["Knob"]},
                    {"UUID":"com.test.pick.both","Controllers":["Keypad","Information"]}]}
        """#, files: ["i.html": "", "en.json": #"{"com.test.pick.shown":{"Name":"Shown EN"}}"#])
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("img"), withIntermediateDirectories: true)
        try PluginAppearanceTests.pngData(PluginAppearanceTests.solid(1, 0, 0)).write(to: folder.appendingPathComponent("img/key.png"))
        try SDKFixtures.makePlugin(in: plugins, uuid: "com.test.windows", manifest: #"""
        {"Name":"Win","Version":"1","CodePath":"a.exe","Actions":[{"UUID":"w.a"}]}
        """#)
        library = PluginLibrary(directory: plugins)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testPickableHidesInvisibleActionsAndUnrunnablePlugins() {
        let groups = PluginActionMenu.pickable(library.plugins)
        XCTAssertEqual(groups.map(\.0.uuid), ["com.test.pick"])
        XCTAssertEqual(groups.first?.1.map(\.uuid), ["com.test.pick.shown", "com.test.pick.both"], "knob-only and hidden actions don't fit a key")
    }

    func testPickingAnActionCreatesAFreshInstance() throws {
        let store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        let plugin = try XCTUnwrap(library.plugin(uuid: "com.test.pick"))
        let action = try XCTUnwrap(plugin.action(uuid: "com.test.pick.shown"))
        let old = KeyConfig(title: "Old", symbol: "star", action: .none)
        let a = PluginActionMenu.keyConfig(from: old, plugin: plugin, action: action, iconsDirectory: store.iconsDirectory)
        let b = PluginActionMenu.keyConfig(from: old, plugin: plugin, action: action, iconsDirectory: store.iconsDirectory)
        guard case .plugin(let ra) = a.action, case .plugin(let rb) = b.action else { return XCTFail("plugin action") }
        XCTAssertEqual(ra.pluginUUID, "com.test.pick")
        XCTAssertEqual(ra.actionUUID, "com.test.pick.shown")
        XCTAssertEqual(ra.settings, .object(["mode": .string("a")]))
        XCTAssertNotEqual(ra.context, rb.context)
        XCTAssertEqual(a.style, .plugin)
        XCTAssertEqual(a.title, "", "plugin titles show through")
        XCTAssertNil(a.symbol)
        let icon = try XCTUnwrap(a.iconFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.iconsDirectory.appendingPathComponent(icon).path), "fallback icon copied")
    }

    func testProfileStoreFindsAndUpdatesPluginActionsOnAnyPage() {
        let store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        store.addPage()
        store.goTo(.index(1))
        let ref = PluginActionRef(pluginUUID: "p", actionUUID: "a", context: "C")
        store.update(key: KeyPosition(row: 1, col: 1), KeyConfig(title: "", action: .plugin(ref)))
        store.goTo(.index(0))
        XCTAssertEqual(store.pluginAction(context: "C")?.container, .page(1))
        XCTAssertEqual(store.pluginAction(context: "C")?.position, KeyPosition(row: 1, col: 1))
        XCTAssertEqual(store.pluginActions.map(\.context), ["C"])
        XCTAssertTrue(store.updatePluginAction(context: "C") { $0.settings = .object(["x": .bool(true)]); $0.state = 1 })
        XCTAssertEqual(store.pluginAction(context: "C")?.ref.settings, .object(["x": .bool(true)]))
        XCTAssertEqual(store.pluginAction(context: "C")?.ref.state, 1)
        XCTAssertFalse(store.updatePluginAction(context: "nope") { $0.state = 2 })
    }

    func testInspectorPanelRendersWithoutHost() {
        // The inspector works without a plugin host (tests, previews).
        let store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        store.update(key: KeyPosition(row: 0, col: 0),
                     KeyConfig(title: "", action: .plugin(PluginActionRef(pluginUUID: "p", actionUUID: "a", context: "C"))))
        let view = NSHostingView(rootView: KeyInspectorView(store: store, position: KeyPosition(row: 0, col: 0), runAction: { _ in }).frame(width: 320))
        XCTAssertGreaterThan(view.fittingSize.height, 100)
    }

    /// A real inspector page in a WKWebView, connected through the real server.
    func testPropertyInspectorPageRoundTrip() throws {
        let plugins = library.directory
        try SDKFixtures.makePlugin(in: plugins, uuid: "com.test.pi", manifest: #"""
        {"Name":"PI","Version":"1","CodePath":"i.html","Actions":[{"UUID":"com.test.pi.a","PropertyInspectorPath":"pi.html"}]}
        """#, files: ["i.html": "", "pi.html": """
        <html><body><script>
        function connectElgatoStreamDeckSocket(port, uuid, event, info, actionInfo) {
          var a = JSON.parse(actionInfo);
          var ws = new WebSocket('ws://127.0.0.1:' + port);
          ws.onopen = function() { ws.send(JSON.stringify({event: event, uuid: uuid})); };
          ws.onmessage = function(e) {
            var m = JSON.parse(e.data);
            if (m.event === 'didReceiveSettings' && !m.payload.settings.saved) {
              ws.send(JSON.stringify({event: 'setSettings', context: uuid,
                payload: {saved: true, action: a.action, column: a.payload.coordinates.column}}));
            }
          };
        }
        </script></body></html>
        """])
        library.reload()
        let store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        store.update(key: KeyPosition(row: 0, col: 3),
                     KeyConfig(title: "", action: .plugin(PluginActionRef(pluginUUID: "com.test.pi", actionUUID: "com.test.pi.a", context: "PI-CTX"))))
        let server = PluginServer()
        try server.start()
        defer { server.stop() }
        let host = PluginHost(library: library, store: store, transport: server,
                              globalSettings: GlobalSettingsStore(directory: dir.appendingPathComponent("PS")),
                              makeRunner: { _ in FakeRunner() })
        server.onMessage = { [weak host] in host?.receive($1, from: $0) }
        server.onClose = { [weak host] in host?.connectionClosed($0) }
        host.start()
        defer { host.stopAll() }

        let plugin = try XCTUnwrap(library.plugin(uuid: "com.test.pi"))
        let page = try XCTUnwrap(plugin.propertyInspectorURL(for: plugin.actions[0]))
        let controller = PropertyInspectorController(host: host, context: "PI-CTX", page: page, folder: plugin.folder)
        var heights: [CGFloat] = []
        controller.onHeight = { heights.append($0) }
        let webView = controller.load()
        PluginWebView.hostWindow.contentView?.addSubview(webView)
        defer { controller.close(); webView.removeFromSuperview() }

        let deadline = Date().addingTimeInterval(15)
        while store.pluginAction(context: "PI-CTX")?.ref.settings["saved"] == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let settings = store.pluginAction(context: "PI-CTX")?.ref.settings
        XCTAssertEqual(settings?["saved"], .bool(true))
        XCTAssertEqual(settings?["action"], .string("com.test.pi.a"))
        XCTAssertEqual(settings?["column"], .number(3))
        XCTAssertFalse(heights.isEmpty, "content height reported")
    }
}
