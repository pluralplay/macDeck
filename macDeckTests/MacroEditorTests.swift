import XCTest
@testable import macDeck

final class MacroEditorTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macro-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testDescribeKeyStepShowsLocation() {
        let s = ProfileStore(directory: dir)
        s.renamePage(at: 0, to: "Main")
        let f = s.createFolder(named: "OBS")
        s.update(key: KeyPosition(index: 3), ActionPalette.folderKey(id: f, title: "OBS"))
        s.openFolder(f)
        s.update(key: KeyPosition(index: 6), KeyConfig(title: "Mic", action: .text("m")))
        let id = s.key(at: KeyPosition(index: 6))!.id
        s.closeFolder()
        let d = MacroStepSummary.describe(.key(id), store: s)
        XCTAssertEqual(d.title, "Mic")
        XCTAssertEqual(d.detail, "Main › OBS")
        XCTAssertFalse(d.missing)
    }

    func testDescribeUntitledKeyUsesActionTitle() {
        let s = ProfileStore(directory: dir)
        s.update(key: KeyPosition(index: 2), KeyConfig(title: "", action: .text("x")))
        let id = s.key(at: KeyPosition(index: 2))!.id
        XCTAssertEqual(MacroStepSummary.describe(.key(id), store: s).title, ActionKind.text.title)
    }

    func testDescribeMissingKey() {
        let d = MacroStepSummary.describe(.key(UUID()), store: ProfileStore(directory: dir))
        XCTAssertTrue(d.missing)
        XCTAssertEqual(d.title, L("Key deleted"))
    }

    func testDescribePauseAndAction() {
        let s = ProfileStore(directory: dir)
        XCTAssertEqual(MacroStepSummary.describe(.pause(milliseconds: 250), store: s).title, String(format: L("Pause %d ms"), 250))
        XCTAssertEqual(MacroStepSummary.describe(.action(.text("hi")), store: s).title, ActionKind.text.title)
    }

    func testPickableExcludesMultiAndSelf() {
        let me = UUID()
        XCTAssertTrue(MacroStepSummary.pickable(KeyConfig(title: "", action: .text("a")), editingKeyID: me))
        XCTAssertTrue(MacroStepSummary.pickable(KeyConfig(title: "", action: .folder(UUID())), editingKeyID: me))
        XCTAssertFalse(MacroStepSummary.pickable(KeyConfig(title: "", action: .multi([])), editingKeyID: me))
        XCTAssertFalse(MacroStepSummary.pickable(KeyConfig(id: me, title: "", action: .text("a")), editingKeyID: me))
        XCTAssertFalse(MacroStepSummary.pickable(KeyConfig.back, editingKeyID: me))
    }

    func testNextPreviousPageKeysNotPickableInFolder() {
        let next = KeyConfig(title: "Next", action: .page(.next))
        let go = KeyConfig(title: "Go", action: .page(.index(1)))
        XCTAssertTrue(MacroStepSummary.pickable(next, editingKeyID: UUID()))
        XCTAssertFalse(MacroStepSummary.pickable(next, editingKeyID: UUID(), inFolder: true))
        XCTAssertTrue(MacroStepSummary.pickable(go, editingKeyID: UUID(), inFolder: true))
        XCTAssertEqual(ActionKind.page.defaultAction(inFolder: true), .page(.index(0)))
        XCTAssertEqual(ActionKind.page.defaultAction(inFolder: false), .page(.next))
    }
}
