import XCTest
import SwiftUI
@testable import macDeck

final class PageAppsTests: XCTestCase {
    func testQuickAddCandidatesSkipBoundOwnAndDuplicateApps() {
        let running = [
            AppEntry(bundleID: "com.apple.Safari", name: "Safari"),
            AppEntry(bundleID: "own.app", name: "macDeck"),
            AppEntry(bundleID: "com.apple.Notes", name: "notes"),
            AppEntry(bundleID: "com.apple.dt.Xcode", name: "Xcode"),
            AppEntry(bundleID: "com.apple.Notes", name: "notes"),
        ]
        let c = PageApps.quickAddCandidates(running: running, bound: ["com.apple.dt.Xcode"], ownBundleID: "own.app")
        XCTAssertEqual(c.map(\.bundleID), ["com.apple.Notes", "com.apple.Safari"])
    }

    func testBundleIDOfAppBundle() throws {
        XCTAssertEqual(PageApps.bundleID(ofAppAt: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")), "com.apple.finder")
        XCTAssertNil(PageApps.bundleID(ofAppAt: FileManager.default.temporaryDirectory.appendingPathComponent("nope.app")))
    }

    func testEntryForUnknownBundleIDFallsBackToTheID() {
        XCTAssertEqual(PageApps.entry(for: "com.example.not-installed-zzz"), AppEntry(bundleID: "com.example.not-installed-zzz", name: "com.example.not-installed-zzz"))
        XCTAssertEqual(PageApps.entry(for: "com.apple.finder").name, "Finder")
    }
}

final class ScreenInspectorLayoutTests: XCTestCase {
    func testSwitchingWidgetKeepsInspectorHeight() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProfileStore(directory: dir)
        let heights = ScreenWidgetKind.allCases.map { kind -> CGFloat in
            store.setScreen(0, kind == .text ? .text("Hello") : kind.defaultWidget)
            let view = NSHostingView(rootView: ScreenInspectorView(store: store, index: 0).frame(width: 320))
            return view.fittingSize.height
        }
        for h in heights { XCTAssertEqual(h, heights[0], accuracy: 0.5) }
        XCTAssertGreaterThan(heights[0], 100)
    }
}
