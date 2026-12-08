import XCTest
import AppKit
@testable import macDeck

final class ScreenRendererTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("screens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func pixels(_ img: CGImage) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &buf, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return buf
    }

    /// RGB at x, y (from the top).
    func rgb(_ img: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        let p = pixels(img), i = (y * img.width + x) * 4
        return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2]))
    }

    func brightCount(_ img: CGImage, where include: (Int, Int) -> Bool = { _, _ in true }) -> Int {
        let p = pixels(img)
        var n = 0
        for y in 0..<img.height { for x in 0..<img.width where include(x, y) {
            let i = (y * img.width + x) * 4
            if Int(p[i]) + Int(p[i + 1]) + Int(p[i + 2]) > 200 { n += 1 }
        } }
        return n
    }

    func render(_ c: ScreenContent) -> CGImage { KeyRenderer.screenImage(c, size: 80) }

    func testBlankIsBlack() {
        let img = render(.blank)
        XCTAssertEqual(img.width, 80)
        XCTAssertEqual(brightCount(img), 0)
    }

    func testTextContentsDrawSomethingAndStayInside() {
        let edge: (Int, Int) -> Bool = { x, y in x == 0 || y == 0 || x == 79 || y == 79 }
        let all: [ScreenContent] = [
            .lines(["23:59"]), .lines(["Wed", "Dec 30"]),
            .page(counter: "12/12", name: "A very long page name indeed"),
            .gauge(label: "CPU", value: "100%", fraction: 1), .gauge(label: "RAM", value: "—", fraction: nil),
            .text("Supercalifragilisticexpialidocious and a few more words to wrap"),
        ]
        for c in all {
            let img = render(c)
            XCTAssertGreaterThan(brightCount(img), 20, "\(c)")
            XCTAssertEqual(brightCount(img, where: edge), 0, "\(c)")
        }
    }

    func testGaugeBarFollowsFraction() {
        let empty = brightCount(render(.gauge(label: "CPU", value: "5%", fraction: 0)))
        let full = brightCount(render(.gauge(label: "CPU", value: "5%", fraction: 1)))
        XCTAssertGreaterThan(full, empty + 100)
    }

    func testPictureFillsTheScreen() throws {
        // A wide red image: aspect-fill must still cover the square's corners.
        let cg = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cg.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let url = dir.appendingPathComponent("red.png")
        try NSBitmapImageRep(cgImage: cg.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
        let img = render(.picture(url))
        for (x, y) in [(1, 1), (78, 1), (1, 78), (78, 78)] {
            let (r, g, b) = rgb(img, x, y)
            XCTAssertGreaterThan(r, 200); XCTAssertLessThan(g + b, 60)
        }
    }

    func testMissingPictureIsBlack() {
        XCTAssertEqual(brightCount(render(.picture(dir.appendingPathComponent("nope.png")))), 0)
    }

    func testAppIconIsDrawn() {
        let img = render(.appIcon(path: "/System/Library/CoreServices/Finder.app"))
        XCTAssertGreaterThan(brightCount(img), 1000)
    }
}
