import XCTest
@testable import macDeck

/// Shared fixtures for plugin tests.
enum SDKFixtures {
    static func tempDir(_ name: String) -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @discardableResult
    static func makePlugin(in dir: URL, uuid: String, manifest: String, files: [String: String] = [:]) throws -> URL {
        let folder = dir.appendingPathComponent("\(uuid).sdPlugin", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("manifest.json"))
        for (path, content) in files {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url)
        }
        return folder
    }

    static func json(_ text: String) -> JSONValue {
        JSONValue(foundation: try! JSONSerialization.jsonObject(with: Data(text.utf8)))
    }

    /// A 2×2 solid PNG as a data URL.
    static func pngDataURL(red: CGFloat, green: CGFloat, blue: CGFloat) -> String {
        let ctx = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        return "data:image/png;base64," + rep.representation(using: .png, properties: [:])!.base64EncodedString()
    }
}

final class PluginProtocolTests: XCTestCase {
    func testDecodesRegistrationAndEvents() {
        let reg = SDKMessage.decode(#"{"event":"registerPlugin","uuid":"ABC"}"#)
        XCTAssertEqual(reg?.event, "registerPlugin")
        XCTAssertEqual(reg?.uuid, "ABC")
        let t = SDKMessage.decode(#"{"event":"setTitle","context":"ctx","payload":{"title":"Hi","target":0,"state":1}}"#)
        XCTAssertEqual(t?.context, "ctx")
        XCTAssertEqual(t?.payload?["title"]?.stringValue, "Hi")
        XCTAssertEqual(t?.payload?["state"]?.intValue, 1)
        XCTAssertNil(SDKMessage.decode("nope"))
        XCTAssertNil(SDKMessage.decode(#"{"context":"x"}"#), "event is required")
    }

    func testKeyEventPayload() throws {
        let text = SDKOutgoing.actionEvent("keyDown", action: "a.b", context: "ctx", device: "dev",
                                           settings: .object(["k": .string("v")]), coordinates: SDKCoordinates(column: 3, row: 2), state: 1)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(obj["event"] as? String, "keyDown")
        XCTAssertEqual(obj["action"] as? String, "a.b")
        XCTAssertEqual(obj["context"] as? String, "ctx")
        XCTAssertEqual(obj["device"] as? String, "dev")
        let p = try XCTUnwrap(obj["payload"] as? [String: Any])
        XCTAssertEqual((p["settings"] as? [String: String])?["k"], "v")
        XCTAssertEqual((p["coordinates"] as? [String: Int])?["column"], 3)
        XCTAssertEqual((p["coordinates"] as? [String: Int])?["row"], 2)
        XCTAssertEqual(p["state"] as? Int, 1)
        XCTAssertEqual(p["isInMultiAction"] as? Bool, false)
        XCTAssertEqual(p["controller"] as? String, "Keypad")
        XCTAssertTrue(text.contains(#""column":3"#), "coordinates are integers: \(text)")
    }

    func testOtherOutgoingEvents() {
        let g = SDKMessage.decode(SDKOutgoing.didReceiveGlobalSettings(.object(["a": .number(1)])))
        XCTAssertEqual(g?.event, "didReceiveGlobalSettings")
        XCTAssertEqual(g?.payload?["settings"]?["a"], .number(1))
        let d = SDKFixtures.json(SDKOutgoing.deviceDidConnect(.streamDock293S))
        XCTAssertEqual(d["deviceInfo"]?["size"]?["columns"], .number(6))
        XCTAssertEqual(d["deviceInfo"]?["size"]?["rows"], .number(3))
        XCTAssertEqual(d["deviceInfo"]?["type"], .number(0))
        XCTAssertEqual(SDKFixtures.json(SDKOutgoing.applicationEvent("applicationDidLaunch", bundleID: "com.x"))["payload"]?["application"], .string("com.x"))
        let tp = SDKFixtures.json(SDKOutgoing.titleParametersDidChange(action: "a", context: "c", device: "d", settings: .null,
                                                                          coordinates: .init(column: 0, row: 0), state: 0, title: "T",
                                                                          showTitle: true, titleAlignment: "top"))
        XCTAssertEqual(tp["payload"]?["title"], .string("T"))
        XCTAssertEqual(tp["payload"]?["titleParameters"]?["titleAlignment"], .string("top"))
        XCTAssertEqual(tp["payload"]?["settings"], .object([:]))
    }

    func manifest(_ json: String) throws -> PluginManifest {
        let dir = SDKFixtures.tempDir("proto")
        return try PluginManifest.load(from: SDKFixtures.makePlugin(in: dir, uuid: "com.test.p", manifest: json, files: ["bin/plugin.js": "", "index.js": ""]))
    }

    func testRegistrationInfoLooksLikeTheVendorApp() throws {
        let m = try manifest(#"{"Name":"P","Version":"1.4","CodePath":"index.js","Software":{"MinimumVersion":"3.10"},"Actions":[]}"#)
        let info = RegistrationInfo.make(manifest: m, language: "ru", device: .streamDock293S)
        XCTAssertEqual(info["application"]?["platform"], .string("mac"))
        XCTAssertEqual(info["application"]?["language"], .string("ru"))
        XCTAssertEqual(info["application"]?["version"], .string(RegistrationInfo.appVersion))
        XCTAssertEqual(info["plugin"]?["uuid"], .string("com.test.p"))
        XCTAssertEqual(info["plugin"]?["version"], .string("1.4"))
        XCTAssertEqual(info["devicePixelRatio"], .number(1))
        guard case .array(let devices)? = info["devices"] else { return XCTFail("devices") }
        XCTAssertEqual(devices.first?["name"], .string("StreamDock[293S]"))
        XCTAssertEqual(devices.first?["size"]?["columns"], .number(6))
        XCTAssertEqual(devices.first?["type"], .number(0))
        XCTAssertNotNil(devices.first?["id"]?.stringValue)
        XCTAssertNotNil(info["colors"]?["highlightColor"])
    }

    func testElgatoPluginsSeeTheirMinimumAppVersion() throws {
        let elgato = try manifest(#"{"Name":"E","Version":"1","CodePath":"bin/plugin.js","Software":{"MinimumVersion":"6.4"},"Actions":[]}"#)
        XCTAssertTrue(elgato.isElgatoStyle)
        XCTAssertEqual(RegistrationInfo.applicationVersion(for: elgato), "6.4")
        let dock = try manifest(#"{"Name":"D","Version":"1","CodePath":"index.js","Software":{"MinimumVersion":"2.9"},"Actions":[]}"#)
        XCTAssertFalse(dock.isElgatoStyle)
        XCTAssertEqual(RegistrationInfo.applicationVersion(for: dock), RegistrationInfo.appVersion)
        XCTAssertEqual(RegistrationInfo.compare("3.10.2", "3.9"), .orderedDescending)
        XCTAssertEqual(RegistrationInfo.compare("6", "6.0.0"), .orderedSame)
    }

    func testLaunchArgumentsMatchSDKArgvPositions() {
        // Stream Dock's Node SDK reads process.argv[3], [5], [7], [9].
        let argv = ["node", "index.js"] + PluginLaunch.arguments(port: 18618, pluginUUID: "U1", info: "{}")
        XCTAssertEqual(argv[2], "-port"); XCTAssertEqual(argv[3], "18618")
        XCTAssertEqual(argv[4], "-pluginUUID"); XCTAssertEqual(argv[5], "U1")
        XCTAssertEqual(argv[6], "-registerEvent"); XCTAssertEqual(argv[7], "registerPlugin")
        XCTAssertEqual(argv[8], "-info"); XCTAssertEqual(argv[9], "{}")
    }

    func testWorkingDirectory() throws {
        let dock = try manifest(#"{"Name":"D","Version":"1","CodePathMac":"plugin/index.js","Actions":[]}"#)
        let script = dock.folder.appendingPathComponent("plugin/index.js")
        let cwd = PluginLaunch.workingDirectory(manifest: dock, code: script)
        XCTAssertEqual(cwd.standardizedFileURL.path, dock.folder.appendingPathComponent("plugin").standardizedFileURL.path)
        XCTAssertEqual(PluginLaunch.relativePath(script, to: cwd), "index.js")

        let elgato = try manifest(#"{"Name":"E","Version":"1","CodePath":"bin/plugin.js","Software":{"MinimumVersion":"6.5"},"Actions":[]}"#)
        let es = elgato.folder.appendingPathComponent("bin/plugin.js")
        XCTAssertEqual(PluginLaunch.workingDirectory(manifest: elgato, code: es), elgato.folder)
        XCTAssertEqual(PluginLaunch.relativePath(es, to: elgato.folder), "bin/plugin.js")
    }

    func testEntryCallEscapesArguments() {
        let js = PluginLaunch.entryCall(port: 1234, uuid: "u\"1", event: "registerPlugin", info: "{\"a\":\"line\nbreak\u{2028}\"}", actionInfo: nil)
        XCTAssertTrue(js.contains("f(1234, \"u\\\"1\", \"registerPlugin\", "), js)
        XCTAssertFalse(js.contains("\u{2028}"))
        XCTAssertTrue(js.contains("connectElgatoStreamDeckSocket"))
        XCTAssertTrue(js.contains("connectSocket"))
        XCTAssertTrue(js.contains("connectSDSocket"))
        let pi = PluginLaunch.entryCall(port: 1, uuid: "ctx", event: "registerPropertyInspector", info: "{}", actionInfo: "{\"context\":\"ctx\"}")
        XCTAssertTrue(pi.contains("\"registerPropertyInspector\", \"{}\", \"{\\\"context\\\":\\\"ctx\\\"}\")"), pi)
    }

    func testPluginLanguage() {
        XCTAssertEqual(PluginLanguage.code(for: "ru-RU"), "ru")
        XCTAssertEqual(PluginLanguage.code(for: "en"), "en")
        XCTAssertEqual(PluginLanguage.code(for: "zh-Hans-CN"), "zh_CN")
        XCTAssertEqual(PluginLanguage.code(for: "zh-Hant-TW"), "zh_HK")
        XCTAssertEqual(PluginLanguage.code(for: "pt-BR"), "pt")
    }

    func testManifestExtras() throws {
        let m = try manifest(#"""
        {"Name":"P","Version":"1","CodePath":"index.js","PropertyInspectorPath":"pi.html",
         "ApplicationsToMonitor":{"mac":["com.spotify.client"],"windows":["spotify.exe"]},
         "Actions":[{"UUID":"a1","Settings":{"x":1},"DisableAutomaticStates":true,"Controllers":["Keypad"],
                     "States":[{"Image":"i0"},{"Image":"i1"}]},
                    {"UUID":"a2","PropertyInspectorPath":"missing.html"}]}
        """#)
        let a1 = try XCTUnwrap(m.action(uuid: "a1"))
        XCTAssertEqual(a1.defaultSettings, .object(["x": .number(1)]))
        XCTAssertTrue(a1.disableAutomaticStates)
        XCTAssertEqual(a1.controllers, ["Keypad"])
        XCTAssertEqual(m.applicationsToMonitor, ["com.spotify.client"])
        XCTAssertEqual(m.action(uuid: "a2")?.defaultSettings, .object([:]))
        XCTAssertEqual(m.state(5, of: a1)?.image, "i1", "clamped")
        XCTAssertNil(m.propertyInspectorURL(for: a1), "pi.html doesn't exist")
        try Data().write(to: m.folder.appendingPathComponent("pi.html"))
        XCTAssertEqual(m.propertyInspectorURL(for: a1)?.lastPathComponent, "pi.html", "falls back to the plugin's inspector")
        XCTAssertNil(m.propertyInspectorURL(for: m.action(uuid: "a2")!))
    }
}

final class HostileNumberTests: XCTestCase {
    func testHugeOrNonFiniteNumbersDoNotTrap() {
        XCTAssertNil(JSONValue.number(1e30).intValue)
        XCTAssertNil(JSONValue.number(.infinity).intValue)
        XCTAssertNil(JSONValue.number(.nan).intValue)
        XCTAssertEqual(JSONValue.number(2).intValue, 2)
        XCTAssertEqual(JSONValue.number(1.6).intValue, 1)
    }

    func testHugeTitleNumberIsShownNotCrashing() {
        XCTAssertEqual(JSONValue.number(42).titleText, "42")
        XCTAssertNotNil(JSONValue.number(1e30).titleText)
    }

    func testManifestWithHugeNodeVersionLoads() throws {
        let dir = SDKFixtures.tempDir("hostile")
        let folder = try SDKFixtures.makePlugin(in: dir, uuid: "com.test.big", manifest: #"""
        {"Name":"Big","Version":"1","CodePath":"index.js","Nodejs":{"Version":1e20},"Actions":[{"UUID":"a"}]}
        """#, files: ["index.js": ""])
        XCTAssertNoThrow(try PluginManifest.load(from: folder))
    }
}
