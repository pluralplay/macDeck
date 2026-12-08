import XCTest
@testable import macDeck

final class ProfileStoreHelpersTests: XCTestCase {
    var dir: URL!
    var store: ProfileStore!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macDeckTests-\(UUID().uuidString)")
        store = ProfileStore(directory: dir)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testSetScreen() {
        store.setScreen(1, .text("Hi"))
        XCTAssertEqual(store.profile.screens, [.time, .text("Hi"), .page])
    }

    func testSetScreenPadsShortList() {
        store.setScreen(0, .cpu)
        store.setScreens([.cpu])
        store.setScreen(2, .memory)
        XCTAssertEqual(store.profile.screens, [.cpu, .none, .memory])
    }

    func testSetScreenIgnoresNegativeIndex() {
        store.setScreen(-1, .cpu)
        XCTAssertEqual(store.profile.screens, Profile.defaultScreens)
    }

    func testScreenWidgetRoundTrips() throws {
        let p = Profile(pages: [Page(name: "A", boundApps: ["x.y"])],
                        screens: [.none, .currentApp, .cpu, .memory, .text("привет"), .picture(file: "a.png"), .time, .date, .page])
        XCTAssertEqual(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p)), p)
    }

    func testBindAndUnbindApp() {
        let id = store.currentPage.id
        store.bindApp("com.apple.Safari", toPage: id)
        store.bindApp("com.apple.Safari", toPage: id)
        store.bindApp("com.apple.Notes", toPage: id)
        XCTAssertEqual(store.currentPage.boundApps, ["com.apple.Safari", "com.apple.Notes"])
        store.unbindApp("com.apple.Safari", fromPage: id)
        XCTAssertEqual(store.currentPage.boundApps, ["com.apple.Notes"])
        store.bindApp("x", toPage: UUID())
        XCTAssertEqual(store.currentPage.boundApps, ["com.apple.Notes"])
    }

    func testPageLookupAndGoToByID() {
        store.addPage(); store.addPage()
        let id = store.profile.pages[2].id
        XCTAssertEqual(store.pageIndex(id: id), 2)
        XCTAssertNil(store.pageIndex(id: UUID()))
        store.goTo(pageID: id)
        XCTAssertEqual(store.currentPageIndex, 2)
        store.goTo(pageID: UUID())
        XCTAssertEqual(store.currentPageIndex, 2)
    }
}
