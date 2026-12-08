import XCTest
@testable import macDeck

final class ScreenDataSourceTests: XCTestCase {
    var dir: URL!
    var store: ProfileStore!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macDeckTests-\(UUID().uuidString)")
        store = ProfileStore(directory: dir)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testSamplesStatsOnlyWhileAScreenShowsThem() {
        let source = ScreenDataSource(store: store, observeWorkspace: false)
        XCTAssertFalse(source.isSamplingStats)
        XCTAssertNil(source.memory)
        store.setScreen(2, .memory)
        XCTAssertTrue(source.isSamplingStats)
        XCTAssertNotNil(source.memory, "memory is known right away")
        store.setScreen(2, .page)
        XCTAssertFalse(source.isSamplingStats)
        XCTAssertNil(source.memory)
        XCTAssertNil(source.cpu)
    }

    func testContentsFollowProfileAndPage() {
        let source = ScreenDataSource(store: store, observeWorkspace: false)
        store.addPage()
        store.renamePage(at: 1, to: "Two")
        store.goTo(.index(1))
        store.setScreens([.page, .text("Hi")])
        XCTAssertEqual(source.contents(screenCount: 3), [.page(counter: "2/2", name: "Two"), .text("Hi"), .blank])
    }

    func testFrontmostAppUpdates() {
        let source = ScreenDataSource(store: store, observeWorkspace: false)
        source.frontmostAppChanged(path: "/Applications/Safari.app")
        store.setScreens([.currentApp])
        XCTAssertEqual(source.contents(screenCount: 1), [.appIcon(path: "/Applications/Safari.app")])
    }
}
