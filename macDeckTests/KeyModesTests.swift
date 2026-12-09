import XCTest
@testable import macDeck

final class KeyModesTests: XCTestCase {
    let ref = PluginActionRef(pluginUUID: "com.test.p", actionUUID: "com.test.p.a", context: "C")

    func testTryingPluginModeAndComingBackLosesNothing() {
        let k = KeyConfig(style: .iconAndText, title: "Finder", action: .openApp(path: "/System/Library/CoreServices/Finder.app"))
        let p = k.switching(to: .plugin)
        XCTAssertEqual(p.style, .plugin)
        XCTAssertEqual(p.action, k.action, "nothing is dropped until a plugin action is picked")
        XCTAssertEqual(p.switching(to: .iconAndText), k)
    }

    func testPluginModeBeforeChoosingDrawsTheKeyAsItWas() {
        let dir = FileManager.default.temporaryDirectory
        let k = KeyConfig(style: .iconAndText, title: "Finder", symbol: "folder.fill", action: .none)
        let a = NSBitmapImageRep(cgImage: KeyRenderer.image(for: k, size: 40, iconsDirectory: dir)).representation(using: .png, properties: [:])
        let b = NSBitmapImageRep(cgImage: KeyRenderer.image(for: k.switching(to: .plugin), size: 40, iconsDirectory: dir)).representation(using: .png, properties: [:])
        XCTAssertEqual(a, b)
    }

    func testPluginModeIsOfferedOnlyWithPluginsInstalled() {
        XCTAssertEqual(KeyAppearanceEditor.modes(pluginsInstalled: false, current: .iconAndText), [.picture, .iconAndText])
        XCTAssertEqual(KeyAppearanceEditor.modes(pluginsInstalled: true, current: .picture), [.picture, .iconAndText, .plugin])
        XCTAssertEqual(KeyAppearanceEditor.modes(pluginsInstalled: false, current: .plugin), [.picture, .iconAndText, .plugin],
                       "a key already in plugin mode keeps its tab")
    }

    func testLeavingPluginDropsPluginActionSoThePluginStops() {
        let k = KeyConfig(style: .plugin, title: "", action: .plugin(ref))
        let t = k.switching(to: .iconAndText)
        XCTAssertEqual(t.style, .iconAndText)
        XCTAssertEqual(t.action, .none)
    }

    func testSwitchingBetweenPictureAndTextKeepsAction() {
        let k = KeyConfig(style: .picture, title: "", action: .media(.playPause))
        XCTAssertEqual(k.switching(to: .iconAndText).action, .media(.playPause))
    }

    func testSavedPluginKeyLoadsInPluginMode() throws {
        let old = KeyConfig(style: .iconAndText, title: "", action: .plugin(ref))
        let loaded = try JSONDecoder().decode(KeyConfig.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(loaded.style, .plugin)
    }

    func testPluginModeWithoutActionDrawsBackground() {
        let dir = FileManager.default.temporaryDirectory
        var k = KeyConfig(style: .plugin, title: "", action: .none)
        k.background = RGBColor(r: 0, g: 0, b: 1)
        let img = KeyRenderer.image(for: k, size: 20, iconsDirectory: dir)
        let rep = NSBitmapImageRep(cgImage: img)
        let c = rep.colorAt(x: 10, y: 10)!.usingColorSpace(.sRGB)!
        XCTAssertGreaterThan(c.blueComponent, 0.9)
        XCTAssertLessThan(c.redComponent, 0.1)
    }
}
