import XCTest
import ImageIO
@testable import macDeck

final class KeyRendererTests: XCTestCase {
    let icons = FileManager.default.temporaryDirectory

    func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// RGBA of a pixel, y measured from the top.
    func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        var buf = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
        return (Int(buf[0]), Int(buf[1]), Int(buf[2]))
    }

    func testDeviceJPEGHasModelSize() {
        let img = KeyRenderer.image(for: KeyConfig(title: "Hi", action: .none), size: 85, iconsDirectory: icons)
        let out = decode(KeyRenderer.deviceJPEG(img, rotationDegrees: 270))
        XCTAssertEqual(out?.width, 85)
        XCTAssertEqual(out?.height, 85)
    }

    func testEmptyKeyIsBlack() {
        let img = KeyRenderer.image(for: nil, size: 85, iconsDirectory: icons)
        let (r, g, b) = pixel(img, 40, 40)
        XCTAssertLessThan(r + g + b, 10)
    }

    func testMissingIconStillRenders() {
        let cfg = KeyConfig(title: "X", symbol: "no.such.symbol.zzz", iconFile: "missing.png",
                            background: RGBColor(r: 0, g: 0, b: 1), action: .none)
        let img = KeyRenderer.image(for: cfg, size: 85, iconsDirectory: icons)
        let (r, _, b) = pixel(img, 2, 2)
        XCTAssertGreaterThan(b, 200); XCTAssertLessThan(r, 40)
    }

    func testRotation270MovesTopToLeft() {
        // Top half white, bottom half red.
        let ctx = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 10, width: 20, height: 10))
        let out = decode(KeyRenderer.deviceJPEG(ctx.makeImage()!, rotationDegrees: 270))!
        let left = pixel(out, 3, 10), right = pixel(out, 16, 10)
        XCTAssertGreaterThan(left.1, 200, "left should be white: \(left)")
        XCTAssertLessThan(right.1, 60, "right should be red: \(right)")
    }

    func testLongTitleShrinksToFitOneLine() {
        let size = KeyRenderer.titleFontSize("Пауза/Пуск", keySize: 85)
        let w = ("Пауза/Пуск" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width
        XCTAssertLessThanOrEqual(w, 79)
        XCTAssertGreaterThanOrEqual(size, 9)
        XCTAssertEqual(KeyRenderer.titleFontSize("OK", keySize: 85), (85 * 0.17).rounded(.down))
    }

    func testScreenImageSize() {
        let img = KeyRenderer.screenImage(lines: ["12:34"], size: 80)
        XCTAssertEqual(img.width, 80)
    }
}
