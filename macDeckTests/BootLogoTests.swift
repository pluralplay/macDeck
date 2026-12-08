import XCTest
@testable import macDeck

final class BootLogoTests: XCTestCase {
    func testBootLogoReports() {
        let bgr = Data((0..<1100).map { UInt8(truncatingIfNeeded: $0 | 1) })
        let r = MiraboxProtocol.bootLogoReports(bgr: bgr)
        XCTAssertEqual(r.count, 4)
        XCTAssertTrue(r.allSatisfy { $0.count == 512 })
        // CRT\0\0LOG + size (big-endian) + 0x01
        let expected: [UInt8] = [0x43, 0x52, 0x54, 0, 0, 0x4c, 0x4f, 0x47, 0, 0, 0x04, 0x4c, 0x01]
        XCTAssertEqual(Array(r[0][0..<13]), expected)
        XCTAssertEqual(r[1][0], bgr[0])
        XCTAssertEqual(r[3][1100 - 1024 - 1], bgr[1099])
    }

    func testBitmapSizeAndOrientation() throws {
        // 854×480 canvas: left half red, right half blue.
        let w = 854, h = 480
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
        let model = DeviceModel.streamDock293S
        let bgr = BootLogo.bitmap(from: ctx.makeImage()!, model: model)
        XCTAssertEqual(bgr.count, w * h * 3)
        // After rotating 270° clockwise the output is 480 wide × 854 tall and the image's
        // left edge becomes the bottom: first rows (top) come from the right half (blue).
        let outW = h
        func px(_ x: Int, _ y: Int) -> (b: UInt8, g: UInt8, r: UInt8) {
            let i = (y * outW + x) * 3
            return (bgr[i], bgr[i + 1], bgr[i + 2])
        }
        XCTAssertGreaterThan(px(10, 10).b, 200); XCTAssertLessThan(px(10, 10).r, 50)       // top → blue
        XCTAssertGreaterThan(px(10, 840).r, 200); XCTAssertLessThan(px(10, 840).b, 50)     // bottom → red
    }

    func testCanvasAspectFillsAnySourceImage() throws {
        let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let canvas = BootLogo.canvas(from: ctx.makeImage()!, model: .streamDock293S)
        XCTAssertEqual(canvas.width, 854)
        XCTAssertEqual(canvas.height, 480)
    }
}
