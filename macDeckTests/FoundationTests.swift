import XCTest
@testable import macDeck

final class FoundationTests: XCTestCase {
    // MARK: JSONValue

    func testJSONValueRoundTrip() throws {
        let json = #"{"a":1,"b":[true,null,"x"],"c":{"d":2.5}}"#
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        XCTAssertEqual(v["a"], .number(1))
        XCTAssertEqual(v["c"]?["d"], .number(2.5))
        let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(v))
        XCTAssertEqual(again, v)
    }

    func testFoundationConversionKeepsNumbersAndBoolsApart() throws {
        let obj = try JSONSerialization.jsonObject(with: Data(#"{"one":1,"zero":0,"t":true,"f":false,"x":2.5}"#.utf8))
        let v = JSONValue(foundation: obj)
        XCTAssertEqual(v["one"], .number(1))
        XCTAssertEqual(v["zero"], .number(0))
        XCTAssertEqual(v["t"], .bool(true))
        XCTAssertEqual(v["f"], .bool(false))
        XCTAssertEqual(v["x"], .number(2.5))
    }

    // MARK: Profile additions

    func testOldProfileGetsDefaultScreensAndNoBindings() throws {
        let old = #"{"version":1,"brightness":70,"pages":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Main","keys":[null,null,null,null,null,null,null,null,null,null,null,null,null,null,null]}]}"#
        let p = try JSONDecoder().decode(Profile.self, from: Data(old.utf8))
        XCTAssertEqual(p.screens, [.time, .date, .page])
        XCTAssertEqual(p.pages[0].boundApps, [])
        XCTAssertEqual(p.brightness, 70)
    }

    func testScreensAndBindingsRoundTrip() throws {
        var p = Profile.makeDefault()
        p.screens = [.text("Hi"), .picture(file: "a.png"), .cpu]
        p.pages[0].boundApps = ["com.apple.Safari"]
        p.pages[0].keys[0] = KeyConfig(style: .plugin, title: "", action: .plugin(PluginActionRef(
            pluginUUID: "com.x.sdPlugin", actionUUID: "com.x.act", context: "ctx-1", settings: .object(["k": .string("v")]))))
        XCTAssertEqual(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p)), p)
    }

    // MARK: Plugin manifest

    func makePlugin(_ manifest: String, folder: String = "com.test.demo.sdPlugin", files: [String: String] = [:]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plug-\(UUID().uuidString)").appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("manifest.json"))
        for (name, body) in files {
            let url = dir.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: url)
        }
        return dir
    }

    func testManifestHTMLPlugin() throws {
        let dir = try makePlugin(#"""
        {"Name":"Demo","Version":"1.2","Author":"Me","Icon":"images/icon","SDKVersion":2,"CodePath":"plugin/index.html",
         "OS":[{"Platform":"mac","MinimumVersion":"10.11"}],
         "Actions":[{"UUID":"com.test.demo.act","Name":"Act","Icon":"images/act","Tooltip":"t","PropertyInspectorPath":"pi/index.html",
                     "States":[{"Image":"images/s0","TitleAlignment":"bottom"},{"Image":"images/s1"}],"Controllers":["Keypad"]}]}
        """#, files: ["plugin/index.html": "<html></html>", "en.json": #"{"Name":"Demo EN","com.test.demo.act":{"Name":"Action EN","Tooltip":"tip"}}"#,
                       "ru.json": #"{"Name":"Демо","com.test.demo.act":{"Name":"Действие"}}"#])
        let m = try PluginManifest.load(from: dir)
        XCTAssertEqual(m.uuid, "com.test.demo")
        XCTAssertEqual(m.runtime, .html(dir.appendingPathComponent("plugin/index.html")))
        XCTAssertEqual(m.actions.count, 1)
        XCTAssertEqual(m.actions[0].states.count, 2)
        XCTAssertEqual(m.actions[0].propertyInspectorPath, "pi/index.html")
        XCTAssertTrue(m.supportsMac)
        XCTAssertEqual(m.localizedName(language: "ru"), "Демо")
        XCTAssertEqual(m.localizedActionName(m.actions[0], language: "ru"), "Действие")
        XCTAssertEqual(m.localizedActionName(m.actions[0], language: "de"), "Action EN")
        XCTAssertEqual(m.imageURL("images/s0")?.lastPathComponent, nil, "no file on disk → nil")
    }

    func testManifestNodeAndNativeAndBOM() throws {
        let node = try makePlugin("\u{FEFF}" + #"{"Name":"N","Version":"1","CodePathMac":"plugin/index.js","CodePath":"plugin/index.exe","Nodejs":{"Version":"20"},"OS":[{"Platform":"mac"}],"Actions":[]}"#,
                                  files: ["plugin/index.js": "//"])
        XCTAssertEqual(try PluginManifest.load(from: node).runtime, .node(node.appendingPathComponent("plugin/index.js"), version: "20"))

        let native = try makePlugin(#"{"Name":"X","Version":"1","CodePathMac":"bin/tool","OS":[{"Platform":"mac"}],"Actions":[]}"#, files: ["bin/tool": "x"])
        XCTAssertEqual(try PluginManifest.load(from: native).runtime, .native(native.appendingPathComponent("bin/tool")))

        let win = try makePlugin(#"{"Name":"W","Version":"1","CodePath":"a.exe","OS":[{"Platform":"windows"}],"Actions":[]}"#)
        let wm = try PluginManifest.load(from: win)
        XCTAssertFalse(wm.supportsMac)
        XCTAssertEqual(wm.runtime, .unsupported)
    }

    func testManifestImageResolution() throws {
        let dir = try makePlugin(#"{"Name":"I","Version":"1","CodePath":"i.html","OS":[{"Platform":"mac"}],"Actions":[]}"#,
                                 files: ["i.html": "", "images/key@2x.png": "x", "images/only.png": "x", "images/svg.svg": "x"])
        let m = try PluginManifest.load(from: dir)
        XCTAssertEqual(m.imageURL("images/key")?.lastPathComponent, "key@2x.png")
        XCTAssertEqual(m.imageURL("images/only")?.lastPathComponent, "only.png")
        XCTAssertEqual(m.imageURL("images/svg")?.lastPathComponent, "svg.svg")
        XCTAssertEqual(m.imageURL("images/only.png")?.lastPathComponent, "only.png")
    }

    func testBrokenManifestThrows() throws {
        let dir = try makePlugin("{nope")
        XCTAssertThrowsError(try PluginManifest.load(from: dir))
    }
}
