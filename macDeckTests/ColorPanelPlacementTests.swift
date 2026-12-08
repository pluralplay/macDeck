import XCTest
@testable import macDeck

final class ColorPanelPlacementTests: XCTestCase {
    let screen = NSRect(x: 0, y: 0, width: 1600, height: 1000)
    let panel = NSSize(width: 250, height: 400)

    func testPlacesRightOfWindowAlignedToTop() {
        let window = NSRect(x: 200, y: 300, width: 900, height: 520)
        let f = ColorPanelPlacement.frame(panel: panel, nextTo: window, on: screen)
        XCTAssertEqual(f.minX, 1108)
        XCTAssertEqual(f.maxY, window.maxY)
    }

    func testFallsBackToLeftWhenNoRoomOnRight() {
        let window = NSRect(x: 500, y: 300, width: 1000, height: 520)
        let f = ColorPanelPlacement.frame(panel: panel, nextTo: window, on: screen)
        XCTAssertEqual(f.maxX, 492)
    }

    func testOverlapsWindowWhenNoRoomEitherSide() {
        let window = NSRect(x: 100, y: 300, width: 1450, height: 520)
        let f = ColorPanelPlacement.frame(panel: panel, nextTo: window, on: screen)
        XCTAssertTrue(screen.contains(f))
        XCTAssertTrue(window.intersects(f))
    }

    func testStaysOnScreenVertically() {
        let window = NSRect(x: 200, y: 0, width: 600, height: 200)   // short window at the bottom
        let f = ColorPanelPlacement.frame(panel: panel, nextTo: window, on: screen)
        XCTAssertGreaterThanOrEqual(f.minY, screen.minY)
    }
}
