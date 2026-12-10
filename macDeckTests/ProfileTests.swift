import XCTest
@testable import macDeck

final class ProfileTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macDeckTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func key(_ a: ActionConfig) -> KeyConfig { KeyConfig(title: "t", action: a) }

    func testCodableRoundTrip() throws {
        var p = Profile.makeDefault()
        let actions: [ActionConfig] = [.none, .openApp(path: "/Applications/Safari.app"), .openURL("https://x.y"),
                                       .shell("echo hi"), .hotkey(Hotkey(keyCode: 0, modifiers: NSEvent.ModifierFlags.command.rawValue)),
                                       .text("привет"), .media(.playPause), .page(.next), .page(.index(2))]
        for (i, a) in actions.enumerated() { p.pages[0].keys[i] = key(a) }
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Profile.self, from: data), p)
    }

    func testOldProfileGetsStableKeyIDs() throws {
        let json = #"{"version":1,"pages":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Main","keys":[{"title":"A","background":{"r":0,"g":0,"b":0},"titleColor":{"r":1,"g":1,"b":1},"action":{"none":{}}},null,null,null,null,null,null,null,null,null,null,null,null,null,null]}]}"#
        let p = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(p.folders, [])
        let id = try XCTUnwrap(p.pages[0].keys[0]?.id)
        let again = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(again.pages[0].keys[0]?.id, id)
    }

    func testFolderAndMultiRoundTrip() throws {
        var p = Profile.makeDefault()
        var f = Folder(name: "OBS")
        f.keys[1] = key(.text("inside"))
        p.folders = [f]
        p.pages[0].keys[5] = key(.folder(f.id))
        p.pages[0].keys[6] = key(.multi([.key(UUID()), .pause(milliseconds: 300), .action(.text("hi"))]))
        let back = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
    }

    func testPauseClamp() {
        XCTAssertEqual(MacroStep.clampedPause(10), 50)
        XCTAssertEqual(MacroStep.clampedPause(20_000), 10_000)
        XCTAssertEqual(MacroStep.clampedPause(700), 700)
        XCTAssertEqual(MacroStep.defaultPause, 500)
    }

    func testInlineStepFilter() {
        XCTAssertTrue(ActionConfig.text("a").isAllowedInlineStep)
        XCTAssertTrue(ActionConfig.page(.next).isAllowedInlineStep)
        let plugin = ActionConfig.plugin(PluginActionRef(pluginUUID: "p", actionUUID: "a", context: "c"))
        for a in [plugin, .multi([]), .folder(UUID()), .none] { XCTAssertFalse(a.isAllowedInlineStep, "\(a)") }
    }

    func decodeKey(_ json: String) throws -> KeyConfig {
        try JSONDecoder().decode(KeyConfig.self, from: Data(json.utf8))
    }

    func testLegacyPictureWithoutTitleBecomesPictureMode() throws {
        let k = try decodeKey(#"{"title":"","iconFile":"a.png","background":{"r":0,"g":0,"b":0},"titleColor":{"r":1,"g":1,"b":1},"action":{"none":{}}}"#)
        XCTAssertEqual(k.style, .picture)
        XCTAssertEqual(k.pictureFile, "a.png")
        XCTAssertNil(k.iconFile)
    }

    func testLegacyKeyWithTitleStaysIconAndText() throws {
        let k = try decodeKey(#"{"title":"Hi","iconFile":"a.png","symbol":"star.fill","background":{"r":0,"g":0,"b":0},"titleColor":{"r":1,"g":1,"b":1},"action":{"none":{}}}"#)
        XCTAssertEqual(k.style, .iconAndText)
        XCTAssertEqual(k.iconFile, "a.png")
        XCTAssertNil(k.pictureFile)
    }

    func testStyleRoundTrips() throws {
        let k = KeyConfig(style: .picture, title: "t", pictureFile: "p.png", action: .none)
        XCTAssertEqual(try JSONDecoder().decode(KeyConfig.self, from: JSONEncoder().encode(k)), k)
    }

    func testDefaultProfile() {
        let p = Profile.makeDefault()
        XCTAssertEqual(p.pages.count, 1)
        XCTAssertEqual(p.pages[0].keys.count, 15)
        XCTAssertEqual(p.brightness, 80)
        XCTAssertEqual(p.version, 1)
    }

    func testPageNavigationWraps() {
        let s = ProfileStore(directory: dir)
        s.addPage(); s.addPage()
        XCTAssertEqual(s.profile.pages.count, 3)
        s.currentPageIndex = 2
        s.goTo(.next); XCTAssertEqual(s.currentPageIndex, 0)
        s.goTo(.previous); XCTAssertEqual(s.currentPageIndex, 2)
        s.goTo(.index(9)); XCTAssertEqual(s.currentPageIndex, 2)
        s.goTo(.index(1)); XCTAssertEqual(s.currentPageIndex, 1)
    }

    func testCorruptFileFallsBack() throws {
        try Data("{garbage".utf8).write(to: dir.appendingPathComponent("profile.json"))
        let s = ProfileStore(directory: dir)
        XCTAssertEqual(s.profile.pages.count, 1)
        // Key IDs are fresh in every default profile; compare everything else.
        func withoutIDs(_ keys: [KeyConfig?]) -> [KeyConfig?] { keys.map { $0.map { var k = $0; k.id = UUID(uuid: UUID_NULL); return k } } }
        XCTAssertEqual(withoutIDs(s.profile.pages[0].keys), withoutIDs(Profile.makeDefault().pages[0].keys))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("profile.json.bak-") }, "\(files)")
    }

    func testSaveAndReload() {
        let s = ProfileStore(directory: dir)
        s.update(key: KeyPosition(row: 1, col: 1), key(.openURL("https://a.b")))
        s.saveNow()
        let s2 = ProfileStore(directory: dir)
        XCTAssertEqual(s2.profile.pages[0].keys[6]?.action, .openURL("https://a.b"))
    }

    func testRemoveLastPageKeepsOne() {
        let s = ProfileStore(directory: dir)
        s.removePage(at: 0)
        XCTAssertEqual(s.profile.pages.count, 1)
        s.addPage(); s.currentPageIndex = 1
        s.removePage(at: 1)
        XCTAssertEqual(s.profile.pages.count, 1)
        XCTAssertEqual(s.currentPageIndex, 0)
    }

    func testSwapKeys() {
        let s = ProfileStore(directory: dir)
        let a = KeyPosition(row: 0, col: 0), b = KeyPosition(row: 2, col: 3)
        let ka = s.key(at: a)
        s.update(key: b, key(.shell("x")))
        s.swapKeys(a, b)
        XCTAssertEqual(s.key(at: a)?.action, .shell("x"))
        XCTAssertEqual(s.key(at: b), ka)
        s.swapKeys(a, a)
        XCTAssertEqual(s.key(at: a)?.action, .shell("x"))
    }

    func testSwapKeysIgnoresOutOfRange() {
        let s = ProfileStore(directory: dir)
        let before = s.profile
        s.swapKeys(KeyPosition(index: 42), KeyPosition(index: 0))
        s.swapKeys(KeyPosition(index: 0), KeyPosition(index: -1))
        XCTAssertEqual(s.profile, before)
    }

    func testHotkeyDisplayString() {
        let flags: NSEvent.ModifierFlags = [.command, .shift]
        XCTAssertEqual(Hotkey(keyCode: 0, modifiers: flags.rawValue).displayString, "⇧⌘A")
        XCTAssertEqual(Hotkey(keyCode: 49, modifiers: NSEvent.ModifierFlags.control.rawValue).displayString, "⌃Space")
    }
}
