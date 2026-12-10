import XCTest
@testable import macDeck

final class FolderStoreTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("folders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    let back = KeyPosition(row: 0, col: 0)
    func pos(_ i: Int) -> KeyPosition { KeyPosition(index: i) }

    /// A store with a folder key at index 3 of page 0; returns the folder ID.
    func storeWithFolder(name: String = "OBS") -> (ProfileStore, UUID) {
        let s = ProfileStore(directory: dir)
        let f = s.createFolder(named: name)
        s.update(key: pos(3), KeyConfig(title: name, action: .folder(f)))
        return (s, f)
    }

    func testOpenCloseAndBackSlot() {
        let (s, f) = storeWithFolder()
        XCTAssertFalse(s.isInFolder)
        XCTAssertFalse(s.isBackSlot(back))
        s.openFolder(f)
        XCTAssertTrue(s.isInFolder)
        XCTAssertEqual(s.currentPage.name, "OBS")
        XCTAssertEqual(s.key(at: back), KeyConfig.back)
        XCTAssertTrue(s.isBackSlot(back))
        s.update(key: back, KeyConfig(title: "x", action: .text("x")))
        XCTAssertEqual(s.key(at: back), KeyConfig.back)
        s.closeFolder()
        XCTAssertFalse(s.isInFolder)
        XCTAssertEqual(s.key(at: pos(3))?.action, .folder(f))
    }

    func testWritesGoIntoOpenFolder() {
        let (s, f) = storeWithFolder()
        s.openFolder(f)
        s.update(key: pos(4), KeyConfig(title: "in", action: .text("in")))
        XCTAssertEqual(s.profile.folders.first?.keys[4]?.title, "in")
        XCTAssertNil(s.profile.folders.first?.keys[0])
        XCTAssertNil(s.profile.pages[0].keys[4].flatMap { $0.title == "in" ? $0 : nil })
    }

    func testGoToLeavesFolder() {
        let (s, f) = storeWithFolder()
        s.addPage()
        s.openFolder(f)
        s.goTo(.next)
        XCTAssertEqual(s.folderPath, [])
        XCTAssertEqual(s.currentPageIndex, 1)
    }

    func testNestedBreadcrumbAndReveal() {
        let s = ProfileStore(directory: dir)
        s.addPage()
        s.renamePage(at: 1, to: "Games")
        s.goTo(.index(1))
        let a = s.createFolder(named: "A")
        s.update(key: pos(2), KeyConfig(title: "A", action: .folder(a)))
        s.openFolder(a)
        let b = s.createFolder(named: "B")
        s.update(key: pos(5), KeyConfig(title: "B", action: .folder(b)))
        s.goTo(.index(0))
        XCTAssertEqual(s.folderPath, [])

        s.reveal(folder: b)
        XCTAssertEqual(s.currentPageIndex, 1)
        XCTAssertEqual(s.folderPath, [a, b])
        XCTAssertEqual(s.breadcrumb.map(\.name), ["Games", "A", "B"])
        XCTAssertEqual(s.breadcrumb.map(\.id), [nil, a, b])
    }

    func testReplacingFolderKeyDeletesSubtreeAndTrimsPath() {
        let (s, a) = storeWithFolder(name: "A")
        s.openFolder(a)
        let b = s.createFolder(named: "B")
        s.update(key: pos(5), KeyConfig(title: "B", action: .folder(b)))
        s.openFolder(b)
        XCTAssertEqual(s.folderPath, [a, b])
        s.closeFolder()
        s.update(key: pos(5), nil)          // removes B while inside A
        XCTAssertEqual(s.profile.folders.map(\.id), [a])
        s.openFolder(b)                     // unknown folder: ignored
        XCTAssertEqual(s.folderPath, [a])
        s.closeFolder()
        s.update(key: pos(3), KeyConfig(title: "x", action: .text("x")))
        XCTAssertEqual(s.profile.folders, [])
    }

    func testUpdateKeepsKeyID() {
        let s = ProfileStore(directory: dir)
        s.update(key: pos(7), KeyConfig(title: "a", action: .text("a")))
        let id = s.key(at: pos(7))!.id
        s.update(key: pos(7), KeyConfig(title: "b", action: .text("b")))
        XCTAssertEqual(s.key(at: pos(7))?.id, id)
        XCTAssertEqual(s.key(at: pos(7))?.title, "b")
        s.update(key: pos(7), nil)
        s.update(key: pos(7), KeyConfig(title: "c", action: .text("c")))
        XCTAssertNotEqual(s.key(at: pos(7))?.id, id)
    }

    func testLocateKeyInFolder() {
        let (s, f) = storeWithFolder()
        s.openFolder(f)
        s.update(key: pos(6), KeyConfig(title: "deep", action: .text("d")))
        let id = s.key(at: pos(6))!.id
        s.closeFolder()
        let loc = s.locate(keyID: id)
        XCTAssertEqual(loc?.container, .folder(f))
        XCTAssertEqual(loc?.position, pos(6))
        XCTAssertEqual(loc?.key.title, "deep")
        XCTAssertEqual(s.parent(ofFolder: f)?.container, .page(0))
        XCTAssertEqual(s.parent(ofFolder: f)?.position, pos(3))
    }

    func testPluginActionInsideFolderIsFound() {
        let (s, f) = storeWithFolder()
        s.openFolder(f)
        let ref = PluginActionRef(pluginUUID: "com.x", actionUUID: "com.x.a", context: "ctx-1")
        s.update(key: pos(8), KeyConfig(style: .plugin, title: "", action: .plugin(ref)))
        s.closeFolder()
        XCTAssertTrue(s.pluginActions.contains(ref))
        XCTAssertEqual(s.pluginAction(context: "ctx-1")?.container, .folder(f))
        XCTAssertTrue(s.updatePluginAction(context: "ctx-1") { $0.state = 1 })
        XCTAssertEqual(s.pluginAction(context: "ctx-1")?.ref.state, 1)
    }

    func testUnreachableFoldersDroppedOnLoad() {
        let (s, f) = storeWithFolder()
        _ = s.createFolder(named: "orphan")
        s.saveNow()
        let again = ProfileStore(directory: dir)
        XCTAssertEqual(again.profile.folders.map(\.id), [f])
    }

    func testFolderDeletionCount() {
        let (s, a) = storeWithFolder(name: "A")
        XCTAssertNil(s.folderDeletionCount(at: pos(3)))
        XCTAssertNil(s.folderDeletionCount(at: pos(4)))
        s.openFolder(a)
        s.update(key: pos(1), KeyConfig(title: "1", action: .text("1")))
        let b = s.createFolder(named: "B")
        s.update(key: pos(2), KeyConfig(title: "B", action: .folder(b)))
        s.openFolder(b)
        s.update(key: pos(1), KeyConfig(title: "2", action: .text("2")))
        s.goTo(.index(0))
        XCTAssertEqual(s.folderDeletionCount(at: pos(3)), 3)
    }

    func testViewChangesFiresOnFolderNavigation() {
        let (s, f) = storeWithFolder()
        var fired = 0
        let c = s.viewChanges.sink { fired += 1 }
        let before = fired
        s.openFolder(f)
        XCTAssertGreaterThan(fired, before)
        c.cancel()
    }
    // MARK: - Moving keys

    func testMoveIntoFolderKeepsIdentity() {
        let (s, f) = storeWithFolder()
        let ref = PluginActionRef(pluginUUID: "com.x", actionUUID: "com.x.a", context: "ctx-m")
        s.update(key: pos(9), KeyConfig(style: .plugin, title: "", action: .plugin(ref)))
        let id = s.key(at: pos(9))!.id
        XCTAssertEqual(s.moveKey(from: pos(9), into: f), .moved(pos(1)))
        XCTAssertNil(s.key(at: pos(9)))
        let loc = s.locate(keyID: id)
        XCTAssertEqual(loc?.container, .folder(f))
        XCTAssertEqual(loc?.position, pos(1))
        XCTAssertEqual(s.pluginAction(context: "ctx-m")?.container, .folder(f))
    }

    func testMoveUpToPage() {
        let (s, f) = storeWithFolder()
        s.openFolder(f)
        s.update(key: pos(2), KeyConfig(title: "up", action: .text("u")))
        let id = s.key(at: pos(2))!.id
        XCTAssertEqual(s.moveKey(from: pos(2), toLevel: 0), .moved(pos(2)))   // first free slot of the default page
        XCTAssertNil(s.key(at: pos(2)))
        XCTAssertEqual(s.locate(keyID: id)?.container, .page(0))
    }

    func testMoveIntoFullFolder() {
        let (s, f) = storeWithFolder()
        s.openFolder(f)
        for i in 1..<KeyPosition.count { s.update(key: pos(i), KeyConfig(title: "\(i)", action: .text("x"))) }
        s.closeFolder()
        s.update(key: pos(9), KeyConfig(title: "extra", action: .text("e")))
        XCTAssertEqual(s.moveKey(from: pos(9), into: f), .noFreeSlot)
        XCTAssertEqual(s.key(at: pos(9))?.title, "extra")
    }

    func testMoveFolderIntoItselfOrDescendant() {
        let (s, a) = storeWithFolder(name: "A")
        XCTAssertEqual(s.moveKey(from: pos(3), into: a), .notAllowed)
        s.openFolder(a)
        let b = s.createFolder(named: "B")
        s.update(key: pos(5), KeyConfig(title: "B", action: .folder(b)))
        s.closeFolder()
        XCTAssertEqual(s.moveKey(from: pos(3), into: b), .notAllowed)
        XCTAssertEqual(s.key(at: pos(3))?.action, .folder(a))
    }

    func testMoveBackSlotNotAllowed() {
        let (s, f) = storeWithFolder()
        s.openFolder(f)
        XCTAssertEqual(s.moveKey(from: back, toLevel: 0), .notAllowed)
        XCTAssertEqual(s.moveKey(from: pos(4), toLevel: 0), .notAllowed)   // empty slot
        XCTAssertEqual(s.moveKey(from: pos(4), toLevel: 1), .notAllowed)   // same level
    }
    func testRevealFromMacroJumpsToRealLocation() {
        let s = ProfileStore(directory: dir)
        s.addPage()
        s.goTo(.index(1))
        let f = s.createFolder(named: "F")
        s.update(key: pos(4), KeyConfig(title: "F", action: .folder(f)))
        s.goTo(.index(0))
        s.reveal(folder: f)
        XCTAssertEqual(s.currentPageIndex, 1)
        XCTAssertEqual(s.folderPath, [f])
    }
    func testFolderNameFollowsKeyTitle() {
        let (s, f) = storeWithFolder(name: "OBS")
        var k = s.key(at: pos(3))!
        k.title = "Stream"
        s.update(key: pos(3), k)
        XCTAssertEqual(s.folder(f)?.name, "Stream")
        k.title = ""
        s.update(key: pos(3), k)
        XCTAssertEqual(s.folder(f)?.name, "Stream")
    }

    func testRevealMissingFolderDoesNothing() {
        let s = ProfileStore(directory: dir)
        let gone = UUID()
        s.update(key: pos(4), KeyConfig(title: "Gone", action: .folder(gone)))
        s.reveal(folder: gone)
        XCTAssertFalse(s.isInFolder)
        XCTAssertFalse(s.isBackSlot(back))
    }

    func testUnchangedGuardSkipsWhenViewOrKeyChanged() {
        let (s, _) = storeWithFolder()
        s.addPage()
        s.goTo(.index(0))
        var runs = 0
        let run = s.onlyIfUnchanged(at: pos(3)) { runs += 1 }
        s.goTo(.index(1))
        run()
        XCTAssertEqual(runs, 0, "another page is showing")
        s.goTo(.index(0))
        run()
        XCTAssertEqual(runs, 1)
        let other = s.onlyIfUnchanged(at: pos(3)) { runs += 1 }
        s.update(key: pos(3), nil)
        other()
        XCTAssertEqual(runs, 1, "the key is gone")
    }

    func testNextPreviousPageNotAllowedInFolder() {
        let (s, f) = storeWithFolder()
        s.openFolder(f)
        s.update(key: pos(5), KeyConfig(title: "Next", action: .page(.next)))
        s.update(key: pos(6), KeyConfig(title: "Prev", action: .page(.previous)))
        XCTAssertNil(s.key(at: pos(5)))
        XCTAssertNil(s.key(at: pos(6)))
        s.update(key: pos(7), KeyConfig(title: "Page 2", action: .page(.index(1))))
        XCTAssertNotNil(s.key(at: pos(7)), "going to a given page is fine")
        XCTAssertFalse(ProfileStore.allows(.page(.next), in: .folder(f)))
        XCTAssertTrue(ProfileStore.allows(.page(.next), in: .page(0)))
        XCTAssertFalse(ProfileStore.allows(.multi([.pause(milliseconds: 100), .action(.page(.previous))]), in: .folder(f)))
        XCTAssertTrue(ProfileStore.allows(.multi([.action(.page(.index(0)))]), in: .folder(f)))
        XCTAssertTrue(ProfileStore.allows(.multi([.action(.page(.next))]), in: .page(0)))
    }

    func testNextPageKeyCannotMoveIntoFolder() {
        let (s, f) = storeWithFolder()
        s.update(key: pos(8), KeyConfig(title: "Next", action: .page(.next)))
        XCTAssertEqual(s.moveKey(from: pos(8), into: f), .notAllowed)
        XCTAssertNotNil(s.key(at: pos(8)))
    }
}
