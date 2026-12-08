import XCTest
@testable import macDeck

/// Real WebSocket server + host, driven by URLSessionWebSocketTask clients (no runners, no network beyond loopback).
final class PluginServerIntegrationTests: XCTestCase {
    var dir: URL!
    var server: PluginServer!
    var host: PluginHost!
    var store: ProfileStore!
    let plugin = "com.test.ws"
    let ctx = "WS-CTX"

    override func setUpWithError() throws {
        dir = PluginFixtures.tempDir("ws")
        PluginLogs.directory = dir.appendingPathComponent("Logs")
        let plugins = dir.appendingPathComponent("Plugins")
        try PluginFixtures.makePlugin(in: plugins, uuid: plugin, manifest: #"""
        {"Name":"WS","Version":"1","CodePath":"index.html","Actions":[{"UUID":"com.test.ws.a","States":[{}]}]}
        """#, files: ["index.html": ""])
        store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        store.update(key: KeyPosition(row: 2, col: 4),
                     KeyConfig(title: "", action: .plugin(PluginActionRef(pluginUUID: plugin, actionUUID: "com.test.ws.a", context: ctx))))
        server = PluginServer()
        try server.start()
        host = PluginHost(library: PluginLibrary(directory: plugins), store: store, transport: server,
                          globalSettings: GlobalSettingsStore(directory: dir.appendingPathComponent("PluginSettings")),
                          appearance: PluginAppearanceStore(rasterizeSVG: { _, _, done in done(nil) }),
                          makeRunner: { _ in FakeRunner() })
        server.onMessage = { [weak host] in host?.receive($1, from: $0) }
        server.onClose = { [weak host] in host?.connectionClosed($0) }
        host.start()
    }

    override func tearDown() {
        host.stopAll()
        server.stop()
        try? FileManager.default.removeItem(at: dir)
    }

    func connect(origin: String? = nil) -> URLSessionWebSocketTask {
        var req = URLRequest(url: URL(string: "ws://127.0.0.1:\(server.port)")!)
        if let o = origin { req.setValue(o, forHTTPHeaderField: "Origin") }
        let task = URLSession.shared.webSocketTask(with: req)
        task.resume()
        return task
    }

    func send(_ task: URLSessionWebSocketTask, _ text: String) {
        let sent = expectation(description: "sent")
        task.send(.string(text)) { error in XCTAssertNil(error); sent.fulfill() }
        wait(for: [sent], timeout: 5)
    }

    /// Next message whose event matches.
    func receive(_ task: URLSessionWebSocketTask, event: String) -> JSONValue? {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let got = expectation(description: "recv")
            var msg: JSONValue?
            task.receive { result in
                if case .success(.string(let s)) = result { msg = PluginFixtures.json(s) }
                got.fulfill()
            }
            wait(for: [got], timeout: 5)
            if msg?["event"]?.stringValue == event { return msg }
            if msg == nil { return nil }
        }
        return nil
    }

    func waitUntil(_ condition: @autoclosure () -> Bool, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testPluginRegistersUpdatesKeyAndReceivesKeyPresses() throws {
        XCTAssertGreaterThan(server.port, 0)
        let ws = connect()
        let uuid = try XCTUnwrap(host.instanceUUID(for: plugin))
        send(ws, #"{"event":"registerPlugin","uuid":"\#(uuid)"}"#)
        let appear = receive(ws, event: "willAppear")
        XCTAssertEqual(appear?["context"], .string(ctx))
        XCTAssertEqual(appear?["payload"]?["coordinates"]?["column"], .number(4))

        send(ws, #"{"event":"setTitle","context":"\#(ctx)","payload":{"title":"Live","target":0}}"#)
        send(ws, #"{"event":"setSettings","context":"\#(ctx)","payload":{"n":42}}"#)
        waitUntil(self.store.pluginAction(context: self.ctx)?.ref.settings == .object(["n": .number(42)]))
        XCTAssertEqual(store.pluginAction(context: ctx)?.ref.settings, .object(["n": .number(42)]))
        XCTAssertEqual(host.appearance.overrides[ctx]?.title, "Live")

        host.keyPressed(store.pluginAction(context: ctx)!.ref)
        let down = receive(ws, event: "keyDown")
        XCTAssertEqual(down?["payload"]?["settings"]?["n"], .number(42))
        XCTAssertNotNil(receive(ws, event: "keyUp"))
        ws.cancel(with: .goingAway, reason: nil)
        waitUntil(!self.host.isConnected(self.plugin))
        XCTAssertFalse(host.isConnected(plugin))
    }

    func testPropertyInspectorConnectsAndGetsSettings() {
        let pi = connect(origin: "null")
        send(pi, #"{"event":"registerPropertyInspector","uuid":"\#(ctx)"}"#)
        let s = receive(pi, event: "didReceiveSettings")
        XCTAssertEqual(s?["context"], .string(ctx))
        pi.cancel(with: .goingAway, reason: nil)
    }

    func testUnregisteredConnectionsCanDoNothing() {
        let evil = connect(origin: "https://evil.example")
        send(evil, #"{"event":"setSettings","context":"\#(ctx)","payload":{"evil":true}}"#)
        send(evil, #"{"event":"registerPropertyInspector","uuid":"guess"}"#)
        let closed = expectation(description: "closed")
        evil.receive { result in
            if case .failure = result { closed.fulfill() }
        }
        wait(for: [closed], timeout: 5)
        XCTAssertEqual(store.pluginAction(context: ctx)?.ref.settings, .object([:]))
    }
}
