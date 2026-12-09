import XCTest
import SwiftUI
@testable import macDeck

final class InspectorLayoutTests: XCTestCase {
    func makeStore(style: KeyStyle) -> (ProfileStore, KeyPosition) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString)")
        let store = ProfileStore(directory: dir)
        let pos = KeyPosition(row: 0, col: 0)
        store.update(key: pos, store.key(at: pos)!.switching(to: style))
        return (store, pos)
    }

    func height(style: KeyStyle) -> CGFloat {
        let (store, pos) = makeStore(style: style)
        let view = NSHostingView(rootView: KeyInspectorView(store: store, position: pos, runAction: { _ in }).frame(width: 320))
        return view.fittingSize.height
    }

    func appearanceHeight(style: KeyStyle) -> CGFloat {
        let (store, pos) = makeStore(style: style)
        let view = NSHostingView(rootView: KeyAppearanceEditor(store: store, position: pos).frame(width: 320))
        return view.fittingSize.height
    }

    func testSwitchingAppearanceKeepsInspectorHeight() {
        XCTAssertEqual(height(style: .picture), height(style: .iconAndText), accuracy: 0.5)
    }

    func testAppearanceBlockKeepsHeightInAllThreeModes() {
        let p = appearanceHeight(style: .picture)
        XCTAssertGreaterThan(p, 50)
        XCTAssertEqual(p, appearanceHeight(style: .iconAndText), accuracy: 0.5)
        XCTAssertEqual(p, appearanceHeight(style: .plugin), accuracy: 0.5)
    }
}
