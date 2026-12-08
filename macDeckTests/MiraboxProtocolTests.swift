import XCTest
@testable import macDeck

final class MiraboxProtocolTests: XCTestCase {
    func hex(_ b: ArraySlice<UInt8>) -> String { b.map { String(format: "%02x", $0) }.joined(separator: " ") }

    func testBrightnessPacket() {
        let p = MiraboxProtocol.brightness(80)
        XCTAssertEqual(p.count, 512)
        XCTAssertEqual(hex(p[0..<11]), "43 52 54 00 00 4c 49 47 00 00 50")
        XCTAssertEqual(MiraboxProtocol.brightness(150)[10], 0x64)
        XCTAssertEqual(MiraboxProtocol.brightness(-5)[10], 0)
    }

    func testClearAll() {
        let p = MiraboxProtocol.clear(slot: nil)
        XCTAssertEqual(Array(p[5..<12]), Array("CLE".utf8) + [0, 0, 0, 0xff])
        XCTAssertEqual(MiraboxProtocol.clear(slot: 7)[11], 7)
    }

    func testDisconnect() {
        XCTAssertEqual(Array(MiraboxProtocol.disconnect()[0..<12]), Array("CRT".utf8) + [0, 0] + Array("CLE".utf8) + [0, 0] + Array("DC".utf8))
    }

    func testImageReports() {
        let jpeg = Data((0..<1100).map { UInt8(truncatingIfNeeded: $0 | 1) })
        let reports = MiraboxProtocol.imageReports(slot: 5, jpeg: jpeg)
        XCTAssertEqual(reports.count, 4)
        XCTAssertTrue(reports.allSatisfy { $0.count == 512 })
        XCTAssertEqual(hex(reports[0][0..<13]), "43 52 54 00 00 42 41 54 00 00 04 4c 05")
        XCTAssertEqual(reports[1][0], jpeg[0])
        XCTAssertEqual(reports[3][1100 - 1024 - 1], jpeg[1099])
        XCTAssertEqual(reports[3][1100 - 1024], 0)
        XCTAssertEqual(reports[3][511], 0)
    }

    func testParseKeyCode() {
        var r = [UInt8](repeating: 0, count: 512)
        r.replaceSubrange(0..<9, with: Array("ACK".utf8) + [0, 0] + Array("OK".utf8) + [0, 0])
        r[9] = 0x0d
        XCTAssertEqual(MiraboxProtocol.parseKeyCode(r), 13)
        var bad = r; bad[0] = 0x58
        XCTAssertNil(MiraboxProtocol.parseKeyCode(bad))
        XCTAssertNil(MiraboxProtocol.parseKeyCode([0x41, 0x43]))
    }
}
