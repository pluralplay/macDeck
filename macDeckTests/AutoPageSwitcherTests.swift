import XCTest
@testable import macDeck

final class AutoPageSwitcherTests: XCTestCase {
    let main = Page(name: "Main")
    let safari = Page(name: "Safari", boundApps: ["com.apple.Safari"])
    let code = Page(name: "Code", boundApps: ["com.microsoft.VSCode", "com.apple.dt.Xcode"])
    var pages: [Page] { [main, safari, code] }

    func makeSwitcher() -> AutoPageSwitcher { AutoPageSwitcher(ownBundleID: "io.github.pluralplay.macdeck") }

    func testBoundAppSwitchesToItsPage() {
        var s = makeSwitcher()
        XCTAssertEqual(s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id), safari.id)
        XCTAssertEqual(s.returnPageID, main.id)
    }

    func testUnboundAppReturnsToRememberedPage() {
        var s = makeSwitcher()
        _ = s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id)
        XCTAssertEqual(s.appActivated("com.apple.Finder", pages: pages, currentPageID: safari.id), main.id)
        XCTAssertNil(s.returnPageID)
    }

    func testUnboundAppWithoutAutoStateDoesNothing() {
        var s = makeSwitcher()
        XCTAssertNil(s.appActivated("com.apple.Finder", pages: pages, currentPageID: code.id))
        XCTAssertNil(s.returnPageID)
    }

    func testSwitchingBetweenBoundAppsKeepsTheOriginalReturnPage() {
        var s = makeSwitcher()
        _ = s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id)
        XCTAssertEqual(s.appActivated("com.apple.dt.Xcode", pages: pages, currentPageID: safari.id), code.id)
        XCTAssertEqual(s.returnPageID, main.id)
        XCTAssertEqual(s.appActivated("com.apple.Finder", pages: pages, currentPageID: code.id), main.id)
    }

    func testManualPageChangeClearsAutoState() {
        var s = makeSwitcher()
        _ = s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id)
        s.userChangedPage()
        XCTAssertNil(s.returnPageID)
        XCTAssertNil(s.appActivated("com.apple.Finder", pages: pages, currentPageID: code.id))
    }

    func testOwnActivationIsIgnored() {
        var s = makeSwitcher()
        _ = s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id)
        XCTAssertNil(s.appActivated("io.github.pluralplay.macdeck", pages: pages, currentPageID: safari.id))
        XCTAssertEqual(s.returnPageID, main.id)
    }

    func testDeletedReturnPageIsNotRestored() {
        var s = makeSwitcher()
        _ = s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id)
        XCTAssertNil(s.appActivated("com.apple.Finder", pages: [safari, code], currentPageID: safari.id))
        XCTAssertNil(s.returnPageID)
    }

    func testFirstBoundPageWins() {
        var s = makeSwitcher()
        let other = Page(name: "Other", boundApps: ["com.apple.Safari"])
        XCTAssertEqual(s.appActivated("com.apple.Safari", pages: [main, safari, other], currentPageID: main.id), safari.id)
    }

    func testBoundAppOnItsOwnPageDoesNotEnterAutoState() {
        var s = makeSwitcher()
        XCTAssertNil(s.appActivated("com.apple.Safari", pages: pages, currentPageID: safari.id))
        XCTAssertNil(s.returnPageID)
    }

    func testMissingBundleIDActsAsUnboundApp() {
        var s = makeSwitcher()
        _ = s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id)
        XCTAssertEqual(s.appActivated(nil, pages: pages, currentPageID: safari.id), main.id)
    }

    func testReturningToCurrentPageIsNoSwitch() {
        var s = makeSwitcher()
        _ = s.appActivated("com.apple.Safari", pages: pages, currentPageID: main.id)
        // The user deleted pages so the app ended up on the remembered page anyway.
        XCTAssertNil(s.appActivated("com.apple.Finder", pages: pages, currentPageID: main.id))
        XCTAssertNil(s.returnPageID)
    }
}

/// The switcher wired to a real store: page changes made by the store's users clear the auto state.
final class AutoPageControllerTests: XCTestCase {
    var dir: URL!
    var store: ProfileStore!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macDeckTests-\(UUID().uuidString)")
        store = ProfileStore(directory: dir)
        store.addPage(); store.addPage()
        store.bindApp("com.apple.Safari", toPage: store.profile.pages[2].id)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testAutoSwitchAndReturn() {
        let c = AutoPageController(store: store, ownBundleID: "own", observeWorkspace: false)
        store.goTo(.index(1))
        c.appActivated("com.apple.Safari")
        XCTAssertEqual(store.currentPageIndex, 2)
        c.appActivated("com.apple.Finder")
        XCTAssertEqual(store.currentPageIndex, 1)
    }

    /// A folder key on page `i`; returns the folder ID.
    func folder(onPage i: Int) -> UUID {
        store.goTo(.index(i))
        let f = store.createFolder(named: "F\(i)")
        store.update(key: KeyPosition(index: 3), KeyConfig(title: "F\(i)", action: .folder(f)))
        return f
    }

    func testOpenFolderStillReturnsToItsPage() {
        let f = folder(onPage: 1)
        let c = AutoPageController(store: store, ownBundleID: "own", observeWorkspace: false)
        store.openFolder(f)
        c.appActivated("com.apple.Safari")
        XCTAssertEqual(store.currentPageIndex, 2)
        c.appActivated("com.apple.Finder")
        XCTAssertEqual(store.currentPageIndex, 1, "returns to the page under the folder")
    }

    func testRevealOnSamePageKeepsReturnPage() {
        let f = folder(onPage: 2)
        store.goTo(.index(1))
        let c = AutoPageController(store: store, ownBundleID: "own", observeWorkspace: false)
        c.appActivated("com.apple.Safari")
        store.reveal(folder: f)
        c.appActivated("com.apple.Finder")
        XCTAssertEqual(store.currentPageIndex, 1, "opening a folder on the same page is not a page change")
    }

    func testBoundAppKeepsFolderOpenOnItsPage() {
        let f = folder(onPage: 2)
        let c = AutoPageController(store: store, ownBundleID: "own", observeWorkspace: false)
        store.openFolder(f)
        c.appActivated("com.apple.Finder")
        c.appActivated("com.apple.Safari")
        XCTAssertEqual(store.folderPath, [f], "already on Safari's page: the folder stays open")
    }

    func testManualChangeWhileAutoSwitchedStays() {
        let c = AutoPageController(store: store, ownBundleID: "own", observeWorkspace: false)
        c.appActivated("com.apple.Safari")
        XCTAssertEqual(store.currentPageIndex, 2)
        store.goTo(.index(1))
        c.appActivated("com.apple.Finder")
        XCTAssertEqual(store.currentPageIndex, 1)
    }
}
