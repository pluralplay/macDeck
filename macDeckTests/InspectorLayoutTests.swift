import XCTest
import SwiftUI
@testable import macDeck

final class InspectorLayoutTests: XCTestCase {
    func height(style: KeyStyle) -> CGFloat {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString)")
        let store = ProfileStore(directory: dir)
        let pos = KeyPosition(row: 0, col: 0)
        var k = store.key(at: pos)!
        k.style = style
        store.update(key: pos, k)
        let view = NSHostingView(rootView: KeyInspectorView(store: store, position: pos, runAction: { _ in }).frame(width: 320))
        return view.fittingSize.height
    }

    func testSwitchingAppearanceKeepsInspectorHeight() {
        XCTAssertEqual(height(style: .picture), height(style: .iconAndText), accuracy: 0.5)
    }
}
