import XCTest
@testable import macDeck

final class PluginAppearanceTests: XCTestCase {
    var manifest: PluginManifest!
    var svgRequests: [(String, (CGImage?) -> Void)] = []
    var store: PluginAppearanceStore!
    let ref = PluginActionRef(pluginUUID: "com.test.look", actionUUID: "com.test.look.a", context: "C1")

    static func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: Int = 4) -> CGImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return ctx.makeImage()!
    }

    static func pngData(_ img: CGImage) -> Data { NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])! }

    override func setUpWithError() throws {
        let dir = PluginFixtures.tempDir("look")
        let folder = try PluginFixtures.makePlugin(in: dir, uuid: "com.test.look", manifest: #"""
        {"Name":"Look","Version":"1","CodePath":"i.html",
         "Actions":[{"UUID":"com.test.look.a","States":[{"Image":"img/s0","Title":"Zero"},{"Image":"img/s1","Title":"One","ShowTitle":false}]},
                    {"UUID":"com.test.look.svg","States":[{"Image":"img/vector"}]}]}
        """#, files: ["img/vector.svg": #"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10" fill="red"/></svg>"#])
        try Self.pngData(Self.solid(0, 0, 1)).write(to: folder.appendingPathComponent("img/s0.png"))
        try Self.pngData(Self.solid(0, 1, 0)).write(to: folder.appendingPathComponent("img/s1.png"))
        manifest = try PluginManifest.load(from: folder)
        store = PluginAppearanceStore(rasterizeSVG: { [unowned self] svg, _, done in self.svgRequests.append((svg, done)) })
    }

    func color(_ img: CGImage?) -> String {
        guard let img = img else { return "nil" }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return px[0] > 128 ? "red" : px[1] > 128 ? "green" : px[2] > 128 ? "blue" : "dark"
    }

    func testManifestDefaults() {
        let a = store.resolve(ref: ref, manifest: manifest, userTitle: "")
        XCTAssertEqual(color(a?.image), "blue")
        XCTAssertEqual(a?.title, "Zero")
        var s1 = ref; s1.state = 1
        let b = store.resolve(ref: s1, manifest: manifest, userTitle: "")
        XCTAssertEqual(color(b?.image), "green")
        XCTAssertNil(b?.title, "ShowTitle false hides the manifest title")
        XCTAssertNil(store.resolve(ref: ref, manifest: nil, userTitle: ""), "uninstalled plugin → regular key")
    }

    func testPriorityUserTitleThenSetTitleThenManifest() {
        store.setTitle("Plugin", state: nil, context: "C1")
        XCTAssertEqual(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.title, "Plugin")
        XCTAssertEqual(store.resolve(ref: ref, manifest: manifest, userTitle: "Mine")?.title, "Mine")
        store.setTitle("State0", state: 0, context: "C1")
        XCTAssertEqual(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.title, "State0")
        store.setTitle(nil, state: nil, context: "C1")
        XCTAssertEqual(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.title, "Zero", "null resets to the manifest")
        store.setTitle("", state: nil, context: "C1")
        XCTAssertNil(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.title, "empty string hides the title")
    }

    func testSetImagePerStateAndReset() {
        store.setImage(Self.solid(1, 0, 0), state: nil, context: "C1")
        XCTAssertEqual(color(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.image), "red")
        var s1 = ref; s1.state = 1
        XCTAssertEqual(color(store.resolve(ref: s1, manifest: manifest, userTitle: "")?.image), "red", "all states")
        store.setImage(Self.solid(0, 1, 0), state: 0, context: "C1")
        XCTAssertEqual(color(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.image), "green")
        XCTAssertEqual(color(store.resolve(ref: s1, manifest: manifest, userTitle: "")?.image), "red")
        store.setImage(string: "", folder: nil, state: nil, context: "C1")
        XCTAssertEqual(color(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.image), "blue", "reset to manifest")
    }

    func testDataURLsAndPaths() {
        let png = "data:image/png;base64," + Self.pngData(Self.solid(1, 0, 0)).base64EncodedString()
        guard case .bitmap = PluginImageDecoder.decode(png, folder: nil) else { return XCTFail("png") }
        let jpeg = NSBitmapImageRep(cgImage: Self.solid(1, 0, 0)).representation(using: .jpeg, properties: [:])!
        guard case .bitmap = PluginImageDecoder.decode("data:image/jpeg;base64," + jpeg.base64EncodedString(), folder: nil) else { return XCTFail("jpeg") }
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg"><circle r="4"/></svg>"#
        guard case .svg(let a) = PluginImageDecoder.decode("data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString(), folder: nil), a == svg
        else { return XCTFail("svg base64") }
        guard case .svg(let b) = PluginImageDecoder.decode("data:image/svg+xml;charset=utf8," + svg.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, folder: nil), b == svg
        else { return XCTFail("svg percent") }
        guard case .svg = PluginImageDecoder.decode(svg, folder: nil) else { return XCTFail("raw svg") }
        guard case .bitmap = PluginImageDecoder.decode("img/s0.png", folder: manifest.folder) else { return XCTFail("relative path") }
        guard case .none = PluginImageDecoder.decode("data:image/png;base64,!!!", folder: nil) else { return XCTFail("garbage") }
    }

    func testSVGIsRasterizedAsyncAndLaterImagesWin() {
        var changes = 0
        store.onChange = { changes += 1 }
        store.setImage(string: "<svg xmlns='http://www.w3.org/2000/svg'/>", folder: nil, state: nil, context: "C1")
        XCTAssertEqual(svgRequests.count, 1)
        // A bitmap arrives before the SVG finished rendering; the stale SVG must not overwrite it.
        store.setImage(Self.solid(0, 1, 0), state: nil, context: "C1")
        svgRequests[0].1(Self.solid(1, 0, 0))
        XCTAssertEqual(color(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.image), "green")

        store.setImage(string: "<svg xmlns='http://www.w3.org/2000/svg'/>", folder: nil, state: nil, context: "C1")
        svgRequests[1].1(Self.solid(1, 0, 0))
        XCTAssertEqual(color(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.image), "red")
        XCTAssertEqual(changes, 2, "pending SVGs change nothing; the stale one is dropped")
    }

    func testManifestSVGImageAppearsWhenRendered() {
        let svgRef = PluginActionRef(pluginUUID: "com.test.look", actionUUID: "com.test.look.svg", context: "C2")
        XCTAssertNil(store.resolve(ref: svgRef, manifest: manifest, userTitle: "")?.image)
        XCTAssertEqual(svgRequests.count, 1)
        _ = store.resolve(ref: svgRef, manifest: manifest, userTitle: "")
        XCTAssertEqual(svgRequests.count, 1, "one render per file")
        svgRequests[0].1(Self.solid(1, 0, 0))
        XCTAssertEqual(color(store.resolve(ref: svgRef, manifest: manifest, userTitle: "")?.image), "red")
    }

    func testOverlayExpires() {
        store.showOverlay(.alert, context: "C1", duration: 0.05)
        XCTAssertEqual(store.resolve(ref: ref, manifest: manifest, userTitle: "")?.overlay, .alert)
        XCTAssertNil(store.resolve(ref: ref, manifest: manifest, userTitle: "", now: Date().addingTimeInterval(1))?.overlay)
    }

    func testRetainDropsDeletedContexts() {
        store.setTitle("x", state: nil, context: "C1")
        store.setTitle("y", state: nil, context: "GONE")
        store.retain(contexts: ["C1"])
        XCTAssertEqual(Array(store.overrides.keys), ["C1"])
    }

    func testRealSVGRasterizer() {
        let done = expectation(description: "svg")
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10" fill="#ff0000"/></svg>"##
        var result: CGImage?
        SVGRasterizer.shared.render(svg, size: 40) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(color(result), "red")
    }

    func testRendererDrawsPluginImageWithTitle() {
        let key = KeyConfig(title: "", action: .plugin(ref))
        KeyRenderer.pluginAppearance = { _ in PluginKeyAppearance(image: Self.solid(1, 0, 0), title: "Hi", titleAlignment: "top") }
        defer { KeyRenderer.pluginAppearance = nil }
        let img = KeyRenderer.image(for: key, size: 85, iconsDirectory: FileManager.default.temporaryDirectory)
        XCTAssertEqual(color(img.cropping(to: CGRect(x: 40, y: 70, width: 4, height: 4))), "red", "image fills the key")
        XCTAssertEqual(img.width, 85)
        // "center" (Stream Dock) and "middle" (Elgato) put the title in the middle, over a black key.
        let mid = KeyRenderer.pluginImage(key, PluginKeyAppearance(image: nil, title: "████", titleAlignment: "center"), size: 85)
        let top = KeyRenderer.pluginImage(key, PluginKeyAppearance(image: nil, title: "████", titleAlignment: "top"), size: 85)
        func bright(_ img: CGImage, _ y: Int) -> Bool {
            var px = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(img.cropping(to: CGRect(x: 42, y: y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return px[0] > 128
        }
        XCTAssertTrue(bright(mid, 42)); XCTAssertFalse(bright(mid, 10))
        XCTAssertTrue(bright(top, 10)); XCTAssertFalse(bright(top, 42))
        let ok = KeyRenderer.pluginImage(key, PluginKeyAppearance(image: nil, title: nil, overlay: .ok), size: 85)
        let greens = stride(from: 20, to: 65, by: 3).flatMap { x in stride(from: 20, to: 65, by: 3).map { (x, $0) } }
            .filter { color(ok.cropping(to: CGRect(x: $0.0, y: $0.1, width: 1, height: 1))) == "green" }
        XCTAssertGreaterThan(greens.count, 20, "OK badge")
    }
}
