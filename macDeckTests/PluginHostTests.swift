import XCTest
@testable import macDeck

final class FakeTransport: PluginTransport {
    var port: UInt16 = 4321
    var sent: [(ConnectionID, String)] = []
    var closed: [ConnectionID] = []
    func send(_ text: String, to connection: ConnectionID) { sent.append((connection, text)) }
    func close(_ connection: ConnectionID) { closed.append(connection) }

    func events(to conn: ConnectionID) -> [String] { sent.filter { $0.0 == conn }.compactMap { SDKMessage.decode($0.1)?.event } }
    func messages(to conn: ConnectionID, _ event: String) -> [JSONValue] {
        sent.filter { $0.0 == conn }.map { SDKFixtures.json($0.1) }.filter { $0["event"]?.stringValue == event }
    }
}

final class FakeRunner: PluginRunner {
    var onExit: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var starts: [(port: UInt16, uuid: String, info: String)] = []
    var stops = 0
    func start(port: UInt16, pluginUUID: String, info: String) { starts.append((port, pluginUUID, info)) }
    func stop() { stops += 1 }
}

final class PluginHostTests: XCTestCase {
    var dir: URL!
    var library: PluginLibrary!
    var store: ProfileStore!
    var transport: FakeTransport!
    var runners: [String: FakeRunner] = [:]
    var opened: [URL] = []
    var host: PluginHost!
    let plugin = "com.test.clock"
    let ctx = "CTX-1"

    override func setUpWithError() throws {
        dir = SDKFixtures.tempDir("host")
        PluginLogs.directory = dir.appendingPathComponent("Logs")
        let plugins = dir.appendingPathComponent("Plugins")
        try SDKFixtures.makePlugin(in: plugins, uuid: plugin, manifest: #"""
        {"Name":"Clock","Version":"1.0","CodePath":"index.html","PropertyInspectorPath":"pi.html",
         "ApplicationsToMonitor":{"mac":["com.test.none"]},
         "Actions":[{"UUID":"com.test.clock.time","Name":"Time","States":[{"Image":"img/a","Title":"Default"}]},
                    {"UUID":"com.test.clock.toggle","Name":"Toggle","States":[{"Image":"img/a"},{"Image":"img/b"}]},
                    {"UUID":"com.test.clock.manual","Name":"Manual","DisableAutomaticStates":true,"States":[{},{}]}]}
        """#, files: ["index.html": "<html></html>", "pi.html": "<html></html>"])
        library = PluginLibrary(directory: plugins)
        store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        place(ctx, action: "com.test.clock.time", at: KeyPosition(row: 1, col: 2), title: "")
        transport = FakeTransport()
        host = PluginHost(library: library, store: store, transport: transport,
                          globalSettings: GlobalSettingsStore(directory: dir.appendingPathComponent("PluginSettings")),
                          appearance: PluginAppearanceStore(rasterizeSVG: { _, _, done in done(nil) }),
                          makeRunner: { [unowned self] m in let r = FakeRunner(); self.runners[m.uuid] = r; return r })
        host.openURL = { [unowned self] in self.opened.append($0) }
        host.makeRestartPolicy = { RestartPolicy(delays: [0.01, 0.01], stableAfter: 60) }
    }

    override func tearDown() {
        host.stopAll()
        try? FileManager.default.removeItem(at: dir)
    }

    func place(_ context: String, action: String, at pos: KeyPosition, title: String = "", settings: JSONValue = .object([:]), plugin: String? = nil) {
        let ref = PluginActionRef(pluginUUID: plugin ?? self.plugin, actionUUID: action, context: context, settings: settings)
        store.update(key: pos, KeyConfig(title: title, action: .plugin(ref)))
    }

    /// Starts the host and registers the plugin on connection 1.
    func register(conn: ConnectionID = 1) throws {
        host.start()
        let uuid = try XCTUnwrap(host.instanceUUID(for: plugin))
        host.receive(#"{"event":"registerPlugin","uuid":"\#(uuid)"}"#, from: conn)
    }

    func spin(_ seconds: TimeInterval = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    // MARK: - Lifecycle

    func testStopPluginStopsRunnerAndRelaunchesAfterLibraryReload() throws {
        host.start()
        let first = try XCTUnwrap(runners[plugin])
        host.stopPlugin(plugin)
        XCTAssertEqual(first.stops, 1)
        XCTAssertNil(host.instanceUUID(for: plugin))
        library.reload()
        spin()
        XCTAssertNotNil(host.instanceUUID(for: plugin))
        XCTAssertFalse(runners[plugin] === first)
    }

    func testStartsOnlyPluginsInUseWithRegistrationInfo() throws {
        try SDKFixtures.makePlugin(in: library.directory, uuid: "com.test.unused", manifest: #"{"Name":"U","Version":"1","CodePath":"i.html","Actions":[{"UUID":"u.a"}]}"#)
        library.reload()
        host.start()
        XCTAssertEqual(Set(runners.keys), [plugin])
        let start = try XCTUnwrap(runners[plugin]?.starts.first)
        XCTAssertEqual(start.port, 4321)
        XCTAssertEqual(start.uuid, host.instanceUUID(for: plugin))
        let info = SDKFixtures.json(start.info)
        XCTAssertEqual(info["plugin"]?["uuid"], .string(plugin))
    }

    func testRegistrationSendsAppearForVisibleActions() throws {
        host.setDeviceConnected(true)
        try register()
        XCTAssertEqual(transport.events(to: 1), ["deviceDidConnect", "willAppear", "titleParametersDidChange"])
        let appear = transport.messages(to: 1, "willAppear")[0]
        XCTAssertEqual(appear["context"], .string(ctx))
        XCTAssertEqual(appear["action"], .string("com.test.clock.time"))
        XCTAssertEqual(appear["payload"]?["coordinates"]?["column"], .number(2))
        XCTAssertEqual(appear["payload"]?["coordinates"]?["row"], .number(1))
        XCTAssertTrue(host.isConnected(plugin))
        XCTAssertEqual(host.statuses[plugin], .running)
    }

    func testAppearCarriesLatestSettings() throws {
        host.start()
        store.updatePluginAction(context: ctx) { $0.settings = .object(["fresh": .bool(true)]) }
        let uuid = try XCTUnwrap(host.instanceUUID(for: plugin))
        host.receive(#"{"event":"registerPlugin","uuid":"\#(uuid)"}"#, from: 1)
        XCTAssertEqual(transport.messages(to: 1, "willAppear").first?["payload"]?["settings"]?["fresh"], .bool(true))
    }

    func testUnknownRegistrationIsClosed() {
        host.start()
        host.receive(#"{"event":"registerPlugin","uuid":"bogus"}"#, from: 7)
        XCTAssertEqual(transport.closed, [7])
        host.receive(#"{"event":"setTitle","context":"CTX-1","payload":{"title":"x"}}"#, from: 7)
        XCTAssertNil(host.appearance.overrides[ctx])
    }

    func testCrashRestartsWithBackoffThenGivesUp() throws {
        host.start()
        let r = try XCTUnwrap(runners[plugin])
        r.onExit?("boom")
        XCTAssertEqual(host.statuses[plugin], .starting(L("Restarting…")))
        spin(0.1)
        XCTAssertEqual(r.starts.count, 1, "a fresh runner is made for the restart")
        let r2 = try XCTUnwrap(runners[plugin])
        XCTAssertFalse(r === r2)
        XCTAssertEqual(r2.starts.count, 1)
        r2.onExit?("boom")
        spin(0.1)
        let r3 = try XCTUnwrap(runners[plugin])
        r3.onExit?("boom again")
        spin(0.1)
        XCTAssertEqual(host.statuses[plugin], .failed("boom again"))
        XCTAssertTrue(runners[plugin] === r3, "no further restarts")
    }

    func testStopsPluginWhenItsLastActionIsRemovedAndStartsAfterInstall() throws {
        host.start()
        let r = try XCTUnwrap(runners[plugin])
        store.update(key: KeyPosition(row: 1, col: 2), nil)
        host.refresh()
        XCTAssertEqual(r.stops, 1)
        XCTAssertNil(host.instanceUUID(for: plugin))

        // An action for a plugin that isn't installed yet starts it once the library reloads.
        place("CTX-2", action: "com.test.late.a", at: KeyPosition(row: 0, col: 0), plugin: "com.test.late")
        host.refresh()
        XCTAssertNil(runners["com.test.late"])
        try SDKFixtures.makePlugin(in: library.directory, uuid: "com.test.late", manifest: #"{"Name":"L","Version":"1","CodePath":"i.html","Actions":[{"UUID":"com.test.late.a"}]}"#)
        library.reload()
        spin()
        XCTAssertNotNil(runners["com.test.late"]?.starts.first)
    }

    // MARK: - Events from plugins

    func testSetTitleImageStateAndOverlay() throws {
        try register()
        host.receive(#"{"event":"setTitle","context":"\#(ctx)","payload":{"title":"12:00","target":0}}"#, from: 1)
        XCTAssertEqual(host.keyAppearance(for: store.key(at: KeyPosition(row: 1, col: 2))!)?.title, "12:00")
        host.receive(#"{"event":"setImage","context":"\#(ctx)","payload":{"image":"\#(SDKFixtures.pngDataURL(red: 1, green: 0, blue: 0))"}}"#, from: 1)
        XCTAssertNotNil(host.appearance.overrides[ctx]?.image)
        host.receive(#"{"event":"setState","context":"\#(ctx)","payload":{"state":1}}"#, from: 1)
        XCTAssertEqual(store.pluginAction(context: ctx)?.ref.state, 1)
        host.receive(#"{"event":"showOk","context":"\#(ctx)"}"#, from: 1)
        XCTAssertEqual(host.keyAppearance(for: store.key(at: KeyPosition(row: 1, col: 2))!)?.overlay, .ok)
        host.receive(#"{"event":"setTitle","context":"OTHER","payload":{"title":"x"}}"#, from: 1)
        XCTAssertNil(host.appearance.overrides["OTHER"])
        // Plugins can't touch actions of other plugins.
        place("CTX-X", action: "other.a", at: KeyPosition(row: 0, col: 4), plugin: "com.other")
        host.receive(#"{"event":"setSettings","context":"CTX-X","payload":{"evil":true}}"#, from: 1)
        XCTAssertEqual(store.pluginAction(context: "CTX-X")?.ref.settings, .object([:]))
    }

    func testStreamDockFastImageEventAndIgnoredExtensions() throws {
        try register()
        host.receive(#"{"event":"setAcImgTop","context":"\#(ctx)","payload":{"image":"\#(SDKFixtures.pngDataURL(red: 0, green: 0, blue: 1))"}}"#, from: 1)
        XCTAssertNotNil(host.appearance.overrides[ctx]?.image)
        host.receive(#"{"event":"exitFullScreen","context":"\#(ctx)"}"#, from: 1)
        let log = try String(contentsOf: PluginLogs.directory.appendingPathComponent("\(plugin).log"))
        XCTAssertFalse(log.contains("unsupported event"))
    }

    func testSettingsRoundTripBetweenPluginAndInspector() throws {
        try register()
        host.receive(#"{"event":"registerPropertyInspector","uuid":"\#(ctx)"}"#, from: 2)
        XCTAssertEqual(transport.events(to: 2), ["didReceiveSettings"])

        host.receive(#"{"event":"setSettings","context":"\#(ctx)","payload":{"city":"Riga"}}"#, from: 2)
        XCTAssertEqual(store.pluginAction(context: ctx)?.ref.settings, .object(["city": .string("Riga")]))
        let toPlugin = transport.messages(to: 1, "didReceiveSettings")
        XCTAssertEqual(toPlugin.last?["payload"]?["settings"]?["city"], .string("Riga"))

        host.receive(#"{"event":"setSettings","context":"\#(ctx)","payload":{"city":"Oslo"}}"#, from: 1)
        XCTAssertEqual(transport.messages(to: 2, "didReceiveSettings").last?["payload"]?["settings"]?["city"], .string("Oslo"))

        host.receive(#"{"event":"getSettings","context":"\#(ctx)"}"#, from: 1)
        XCTAssertEqual(transport.messages(to: 1, "didReceiveSettings").last?["payload"]?["settings"]?["city"], .string("Oslo"))
    }

    func testGlobalSettingsPersistAndNotifyTheOtherSide() throws {
        try register()
        host.receive(#"{"event":"registerPropertyInspector","uuid":"\#(ctx)"}"#, from: 2)
        host.receive(#"{"event":"setGlobalSettings","context":"x","payload":{"token":"t1"}}"#, from: 1)
        XCTAssertEqual(transport.messages(to: 2, "didReceiveGlobalSettings").last?["payload"]?["settings"]?["token"], .string("t1"))
        XCTAssertTrue(transport.messages(to: 1, "didReceiveGlobalSettings").isEmpty, "not echoed to the sender")
        host.receive(#"{"event":"getGlobalSettings","context":"x"}"#, from: 2)
        XCTAssertEqual(transport.messages(to: 2, "didReceiveGlobalSettings").last?["payload"]?["settings"]?["token"], .string("t1"))
        let reloaded = GlobalSettingsStore(directory: dir.appendingPathComponent("PluginSettings"))
        XCTAssertEqual(reloaded.settings(for: plugin), .object(["token": .string("t1")]))
    }

    func testMessagesBetweenPluginAndInspector() throws {
        try register()
        host.propertyInspectorDidAppear(context: ctx)
        XCTAssertEqual(transport.messages(to: 1, "propertyInspectorDidAppear").first?["context"], .string(ctx))
        host.receive(#"{"event":"registerPropertyInspector","uuid":"\#(ctx)"}"#, from: 2)
        host.receive(#"{"event":"sendToPlugin","action":"com.test.clock.time","context":"\#(ctx)","payload":{"q":1}}"#, from: 2)
        XCTAssertEqual(transport.messages(to: 1, "sendToPlugin").first?["payload"]?["q"], .number(1))
        host.receive(#"{"event":"sendToPropertyInspector","context":"\#(ctx)","payload":{"list":[1,2]}}"#, from: 1)
        let toPI = transport.messages(to: 2, "sendToPropertyInspector").first
        XCTAssertEqual(toPI?["payload"]?["list"], .array([.number(1), .number(2)]))
        XCTAssertEqual(toPI?["action"], .string("com.test.clock.time"))
        // Inspectors may update the key directly (Stream Dock inspectors do).
        host.receive(#"{"event":"setTitle","context":"\#(ctx)","payload":{"title":"from PI"}}"#, from: 2)
        XCTAssertEqual(host.appearance.overrides[ctx]?.title, "from PI")
        host.propertyInspectorDidDisappear(context: ctx)
        XCTAssertEqual(transport.messages(to: 1, "propertyInspectorDidDisappear").count, 1)
        XCTAssertTrue(transport.closed.contains(2))
    }

    func testOpenUrlAndIgnoredEvents() throws {
        try register()
        host.receive(#"{"event":"openUrl","payload":{"url":"https://example.com/a"}}"#, from: 1)
        host.receive(#"{"event":"openUrl","payload":{"url":"file:///etc/passwd"}}"#, from: 1)
        host.receive(#"{"event":"setBackground","device":"d","payload":{"image":"x"}}"#, from: 1)
        host.receive(#"{"event":"whatIsThis"}"#, from: 1)
        host.receive(#"{"event":"logMessage","payload":{"message":"hello log"}}"#, from: 1)
        XCTAssertEqual(opened, [URL(string: "https://example.com/a")!])
        let log = try String(contentsOf: PluginLogs.directory.appendingPathComponent("\(plugin).log"))
        XCTAssertTrue(log.contains("hello log"))
        XCTAssertTrue(log.contains("unsupported event: whatIsThis"))
    }

    // MARK: - Events to plugins

    func testKeyPressSendsDownThenUpAndAdvancesStates() throws {
        place("CTX-T", action: "com.test.clock.toggle", at: KeyPosition(row: 0, col: 0))
        place("CTX-M", action: "com.test.clock.manual", at: KeyPosition(row: 0, col: 1))
        try register()
        let before = transport.sent.count
        host.keyPressed(store.pluginAction(context: "CTX-T")!.ref)
        let events = transport.sent[before...].map { SDKFixtures.json($0.1) }
        XCTAssertEqual(events.map { $0["event"]?.stringValue }, ["keyDown", "keyUp"])
        XCTAssertEqual(events.map { $0["payload"]?["state"] }, [.number(0), .number(0)])
        XCTAssertEqual(store.pluginAction(context: "CTX-T")?.ref.state, 1)
        host.keyPressed(store.pluginAction(context: "CTX-T")!.ref)
        XCTAssertEqual(store.pluginAction(context: "CTX-T")?.ref.state, 0, "wraps around")
        host.keyPressed(store.pluginAction(context: "CTX-M")!.ref)
        XCTAssertEqual(store.pluginAction(context: "CTX-M")?.ref.state, 0, "DisableAutomaticStates")
    }

    func testMacroPressesPluginKeyInClosedFolder() throws {
        let f = store.createFolder(named: "OBS")
        store.update(key: KeyPosition(index: 3), KeyConfig(title: "OBS", action: .folder(f)))
        store.openFolder(f)
        place("CTX-F", action: "com.test.clock.time", at: KeyPosition(index: 6))
        let keyID = store.key(at: KeyPosition(index: 6))!.id
        store.closeFolder()
        try register()
        let runner = ActionRunner(pageHandler: { _ in }, keyLookup: { [unowned self] in self.store.locate(keyID: $0)?.key })
        runner.pluginHandler = { [unowned self] in self.host.keyPressed($0) }
        let before = transport.sent.count
        runner.run(.multi([.key(keyID)]), fromKey: UUID())
        let events = transport.sent[before...].map { SDKFixtures.json($0.1) }
        // Off screen the plugin never got willAppear: send the settings first (common Mirabox plugins read them from there).
        XCTAssertEqual(events.map { $0["event"]?.stringValue }, ["didReceiveSettings", "keyDown", "keyUp"])
        XCTAssertEqual(events.map { $0["context"]?.stringValue }, ["CTX-F", "CTX-F", "CTX-F"])
        XCTAssertTrue(store.pluginActions.map(\.context).contains("CTX-F"), "a plugin placed only in a folder stays in use")
    }

    func testKeyPressWithoutRunningPluginShowsAlert() {
        host.start()
        host.keyPressed(store.pluginAction(context: ctx)!.ref)
        XCTAssertEqual(host.keyAppearance(for: store.key(at: KeyPosition(row: 1, col: 2))!)?.overlay, .alert)
    }

    func testPageChangesMovesAndTitlesUpdateVisibility() throws {
        try register()
        transport.sent.removeAll()
        store.addPage()
        store.goTo(.index(1))
        host.refresh()
        XCTAssertEqual(transport.events(to: 1), ["willDisappear"])
        transport.sent.removeAll()
        store.goTo(.index(0))
        host.refresh()
        XCTAssertEqual(transport.events(to: 1), ["willAppear", "titleParametersDidChange"])
        transport.sent.removeAll()
        store.swapKeys(KeyPosition(row: 1, col: 2), KeyPosition(row: 0, col: 0))
        host.refresh()
        XCTAssertEqual(transport.events(to: 1), ["willDisappear", "willAppear", "titleParametersDidChange"])
        XCTAssertEqual(transport.messages(to: 1, "willAppear").last?["payload"]?["coordinates"]?["row"], .number(0))
        transport.sent.removeAll()
        var key = store.key(at: KeyPosition(row: 0, col: 0))!
        key.title = "Mine"
        store.update(key: KeyPosition(row: 0, col: 0), key)
        host.refresh()
        XCTAssertEqual(transport.events(to: 1), ["titleParametersDidChange"])
        XCTAssertEqual(transport.messages(to: 1, "titleParametersDidChange").last?["payload"]?["title"], .string("Mine"))
    }

    func testMonitoredApplicationsAndWake() throws {
        let me = try XCTUnwrap(Bundle.main.bundleIdentifier)
        try SDKFixtures.makePlugin(in: library.directory, uuid: "com.test.mon", manifest: """
        {"Name":"Mon","Version":"1","CodePath":"i.html","ApplicationsToMonitor":{"mac":["\(me)"]},"Actions":[{"UUID":"com.test.mon.a"}]}
        """)
        library.reload()
        place("CTX-MON", action: "com.test.mon.a", at: KeyPosition(row: 2, col: 0), plugin: "com.test.mon")
        try register(conn: 1)
        let uuid = try XCTUnwrap(host.instanceUUID(for: "com.test.mon"))
        host.receive(#"{"event":"registerPlugin","uuid":"\#(uuid)"}"#, from: 3)
        XCTAssertEqual(transport.messages(to: 3, "applicationDidLaunch").first?["payload"]?["application"], .string(me), "already running")
        XCTAssertTrue(transport.messages(to: 1, "applicationDidLaunch").isEmpty, "only plugins that monitor the app")

        let nc = NSWorkspace.shared.notificationCenter
        nc.post(name: NSWorkspace.didTerminateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        XCTAssertEqual(transport.messages(to: 3, "applicationDidTerminate").count, 1)
        nc.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        XCTAssertEqual(transport.events(to: 1).filter { $0 == "systemDidWakeUp" }.count, 1)
        XCTAssertEqual(transport.events(to: 3).filter { $0 == "systemDidWakeUp" }.count, 1)
    }

    func testDeviceConnectBroadcast() throws {
        try register()
        transport.sent.removeAll()
        host.setDeviceConnected(true)
        host.setDeviceConnected(true)
        host.setDeviceConnected(false)
        XCTAssertEqual(transport.events(to: 1), ["deviceDidConnect", "deviceDidDisconnect"])
    }

    func testInspectorEntryCall() throws {
        host.start()
        let js = try XCTUnwrap(host.inspectorEntryCall(context: ctx))
        XCTAssertTrue(js.contains("f(4321, \"\(ctx)\", \"registerPropertyInspector\""), js)
        XCTAssertTrue(js.contains("com.test.clock.time"))
        XCTAssertNil(host.inspectorEntryCall(context: "nope"))
    }

    func testVisibleDiff() {
        let a = VisibleAction(ref: PluginActionRef(pluginUUID: "p", actionUUID: "x", context: "a"), position: KeyPosition(index: 0), userTitle: "")
        var moved = a; moved.position = KeyPosition(index: 3)
        var retitled = a; retitled.userTitle = "T"
        let b = VisibleAction(ref: PluginActionRef(pluginUUID: "p", actionUUID: "x", context: "b"), position: KeyPosition(index: 1), userTitle: "")
        XCTAssertEqual(VisibleAction.diff(old: ["a": a], new: ["a": a]), .init())
        XCTAssertEqual(VisibleAction.diff(old: ["a": a], new: ["a": moved]), .init(disappeared: [a], appeared: [moved]))
        XCTAssertEqual(VisibleAction.diff(old: ["a": a], new: ["a": retitled]), .init(retitled: [retitled]))
        XCTAssertEqual(VisibleAction.diff(old: ["a": a], new: ["b": b]), .init(disappeared: [a], appeared: [b]))
    }
}
