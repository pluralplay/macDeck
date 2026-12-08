import XCTest
@testable import macDeck

final class DeviceModelTests: XCTestCase {
    let m = DeviceModel.streamDock293S

    func testSlotMappingMatchesHardware() {
        XCTAssertEqual(m.slot(for: KeyPosition(row: 0, col: 0)), 13)
        XCTAssertEqual(m.slot(for: KeyPosition(row: 0, col: 4)), 1)
        XCTAssertEqual(m.slot(for: KeyPosition(row: 1, col: 0)), 14)
        XCTAssertEqual(m.slot(for: KeyPosition(row: 2, col: 0)), 15)
        XCTAssertEqual(m.slot(for: KeyPosition(row: 2, col: 4)), 3)
        XCTAssertEqual(m.slot(for: KeyPosition(row: 1, col: 2)), 8)
        XCTAssertEqual(m.screenSlot(0), 16)
        XCTAssertEqual(m.screenSlot(2), 18)
    }

    func testPositionForKeyCode() {
        XCTAssertEqual(m.position(forKeyCode: 13), KeyPosition(row: 0, col: 0))
        XCTAssertEqual(m.position(forKeyCode: 3), KeyPosition(row: 2, col: 4))
        XCTAssertNil(m.position(forKeyCode: 16))
        XCTAssertNil(m.position(forKeyCode: 0))
    }

    func testKeyPositionIndex() {
        XCTAssertEqual(KeyPosition(row: 1, col: 2).index, 7)
        XCTAssertEqual(KeyPosition(index: 14), KeyPosition(row: 2, col: 4))
    }
}
