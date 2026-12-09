import XCTest
@testable import macDeck

final class KeyModesTests: XCTestCase {
    let ref = PluginActionRef(pluginUUID: "com.test.p", actionUUID: "com.test.p.a", context: "C")

    func testSwitchingToPluginDropsBuiltInAction() {
        let k = KeyConfig(style: .iconAndText, title: "Finder", action: .openApp(path: "/System/Library/CoreServices/Finder.app"))
        let p = k.switching(to: .plugin)
        XCTAssertEqual(p.style, .plugin)
        XCTAssertEqual(p.action, .none)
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
        var k = KeyConfig(style: .plugin, title: "ignored", action: .none)
        k.background = RGBColor(r: 0, g: 0, b: 1)
        let img = KeyRenderer.image(for: k, size: 20, iconsDirectory: dir)
        let rep = NSBitmapImageRep(cgImage: img)
        let c = rep.colorAt(x: 10, y: 10)!.usingColorSpace(.sRGB)!
        XCTAssertGreaterThan(c.blueComponent, 0.9)
        XCTAssertLessThan(c.redComponent, 0.1)
    }
}
