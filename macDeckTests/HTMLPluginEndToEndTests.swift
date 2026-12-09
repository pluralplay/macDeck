import XCTest
@testable import macDeck

/// Runs real HTML plugins in WKWebView against the real server.
final class HTMLPluginEndToEndTests: XCTestCase {
    var dir: URL!
    var server: PluginServer!
    var host: PluginHost!
    var store: ProfileStore!
    var library: PluginLibrary!

    override func setUpWithError() throws {
        dir = SDKFixtures.tempDir("html")
        PluginLogs.directory = dir.appendingPathComponent("Logs")
        library = PluginLibrary(directory: dir.appendingPathComponent("Plugins"))
        store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        server = PluginServer()
        try server.start()
        let node = NodeRuntime(directory: dir.appendingPathComponent("Runtimes")) { _ in throw NodeRuntime.RuntimeError.download("offline") }
        host = PluginHost(library: library, store: store, transport: server,
                          globalSettings: GlobalSettingsStore(directory: dir.appendingPathComponent("PluginSettings")),
                          makeRunner: { PluginRunnerFactory.make($0, node: node) })
        server.onMessage = { [weak host] in host?.receive($1, from: $0) }
        server.onClose = { [weak host] in host?.connectionClosed($0) }
    }

    override func tearDown() {
        host.stopAll()
        server.stop()
        try? FileManager.default.removeItem(at: dir)
    }

    func waitUntil(_ timeout: TimeInterval = 15, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    func install(_ uuid: String, html: String, files: [String: String] = [:]) throws {
        var all = files
        all["index.html"] = html
        try SDKFixtures.makePlugin(in: library.directory, uuid: uuid, manifest: """
        {"Name":"E2E","Version":"1","CodePath":"index.html","Actions":[{"UUID":"\(uuid).a","States":[{}]}]}
        """, files: all)
        library.reload()
        store.update(key: KeyPosition(row: 0, col: 0),
                     KeyConfig(title: "", action: .plugin(PluginActionRef(pluginUUID: uuid, actionUUID: "\(uuid).a", context: "E2E-CTX"))))
    }

    func testElgatoStyleHTMLPluginWithWorkerTimer() throws {
        try install("com.test.e2e", html: """
        <!DOCTYPE html><html><body><script>
        var ws, ctx;
        function connectElgatoStreamDeckSocket(port, uuid, event, info) {
          var parsed = JSON.parse(info);
          ws = new WebSocket('ws://127.0.0.1:' + port);
          ws.onopen = function() { ws.send(JSON.stringify({event: event, uuid: uuid})); };
          ws.onmessage = function(e) {
            var m = JSON.parse(e.data);
            if (m.event === 'willAppear') {
              ctx = m.context;
              ws.send(JSON.stringify({event: 'setTitle', context: ctx, payload: {title: 'hello ' + parsed.devices[0].size.columns}}));
              var w = new Worker('worker.js');
              w.onmessage = function() { ws.send(JSON.stringify({event: 'setTitle', context: ctx, payload: {title: 'tick'}})); };
            }
            if (m.event === 'keyUp') {
              ws.send(JSON.stringify({event: 'setImage', context: ctx, payload: {image: 'data:image/svg+xml;charset=utf8,' +
                encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4"><rect width="4" height="4" fill="#00ff00"/></svg>')}}));
            }
          };
        }
        </script></body></html>
        """, files: ["worker.js": "setTimeout(function() { postMessage('t'); }, 300);"])
        host.start()
        waitUntil { self.host.isConnected("com.test.e2e") }
        XCTAssertEqual(host.statuses["com.test.e2e"], .running)
        waitUntil { self.host.appearance.overrides["E2E-CTX"]?.title == "tick" }
        XCTAssertEqual(host.appearance.overrides["E2E-CTX"]?.title, "tick", "a Worker loaded from the plugin folder ran")
        host.keyPressed(store.pluginAction(context: "E2E-CTX")!.ref)
        waitUntil { self.host.appearance.overrides["E2E-CTX"]?.image != nil }
        XCTAssertNotNil(host.appearance.overrides["E2E-CTX"]?.image, "SVG setImage rendered")
    }

    func testStreamDockStyleEntryPointAndModuleScript() throws {
        try install("com.test.dock", html: """
        <!DOCTYPE html><html><body><script type="module">
        window.connectSocket = function() {
          const argv = [arguments[0], arguments[1], arguments[2], JSON.parse(arguments[3])];
          const ws = new WebSocket('ws://127.0.0.1:' + argv[0]);
          ws.onopen = () => ws.send(JSON.stringify({event: argv[2], uuid: argv[1]}));
          ws.onmessage = (e) => {
            const m = JSON.parse(e.data);
            if (m.event === 'willAppear') ws.send(JSON.stringify({event: 'setTitle', context: m.context, payload: {title: argv[3].application.platform}}));
          };
        };
        </script></body></html>
        """)
        host.start()
        waitUntil { self.host.appearance.overrides["E2E-CTX"]?.title == "mac" }
        XCTAssertEqual(host.appearance.overrides["E2E-CTX"]?.title, "mac")
    }

    /// Clock plugins tick from hidden pages; their timers must not be throttled.
    func testHiddenPluginTimersAreNotThrottled() throws {
        try install("com.test.timer", html: """
        <html><body><script>
        function connectElgatoStreamDeckSocket(port, uuid, event) {
          var ws = new WebSocket('ws://127.0.0.1:' + port), n = 0;
          ws.onopen = function() { ws.send(JSON.stringify({event: event, uuid: uuid})); };
          ws.onmessage = function(e) {
            var m = JSON.parse(e.data);
            if (m.event !== 'willAppear') return;
            setInterval(function() { n++; ws.send(JSON.stringify({event: 'setTitle', context: m.context, payload: {title: String(n)}})); }, 100);
          };
        }
        </script></body></html>
        """)
        host.start()
        waitUntil { self.host.appearance.overrides["E2E-CTX"]?.title != nil }
        let start = Int(host.appearance.overrides["E2E-CTX"]?.title ?? "0") ?? 0
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        let ticks = (Int(host.appearance.overrides["E2E-CTX"]?.title ?? "0") ?? 0) - start
        XCTAssertGreaterThan(ticks, 20, "100 ms timer ran \(ticks) times in 3 s")
    }

    func testPageWithoutEntryPointFails() throws {
        try install("com.test.none", html: "<html><body>nothing</body></html>")
        host.makeRestartPolicy = { RestartPolicy(delays: [], stableAfter: 60) }
        host.start()
        waitUntil(20) { if case .failed? = self.host.statuses["com.test.none"] { return true } else { return false } }
        XCTAssertEqual(host.statuses["com.test.none"], .failed("no entry point"))
    }
}

/// The example plugin from docs/plugins must keep working as documented.
extension HTMLPluginEndToEndTests {
    func testCounterExampleCountsPressesAndSavesSettings() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/plugins/example/com.macdeck.example.counter.sdPlugin")
        try FileManager.default.copyItem(at: example, to: library.directory.appendingPathComponent(example.lastPathComponent))
        library.reload()
        let manifest = try XCTUnwrap(library.plugin(uuid: "com.macdeck.example.counter"))
        XCTAssertEqual(PluginActionMenu.pickable([manifest]).first?.1.count, 1, "the action shows in the action list")
        let ref = PluginActionRef(pluginUUID: manifest.uuid, actionUUID: "com.macdeck.example.counter.count", context: "EX-CTX",
                                  settings: .object(["step": .number(2)]))
        store.update(key: KeyPosition(row: 0, col: 0), KeyConfig(style: .plugin, title: "", action: .plugin(ref)))
        host.start()
        waitUntil { self.host.appearance.overrides["EX-CTX"]?.title == "0" }
        XCTAssertEqual(host.appearance.overrides["EX-CTX"]?.title, "0")
        host.keyPressed(store.pluginAction(context: "EX-CTX")!.ref)
        waitUntil { self.host.appearance.overrides["EX-CTX"]?.title == "2" }
        XCTAssertEqual(host.appearance.overrides["EX-CTX"]?.title, "2")
        waitUntil { self.store.pluginAction(context: "EX-CTX")?.ref.settings["count"] == .number(2) }
        XCTAssertEqual(store.pluginAction(context: "EX-CTX")?.ref.settings["count"], .number(2), "setSettings saved in the profile")
    }
}
