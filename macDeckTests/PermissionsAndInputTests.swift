import XCTest
@testable import macDeck

final class PermissionsAndInputTests: XCTestCase {
    func testAccessibilityPromptsOnlyOnce() {
        var prompts: [Bool] = []
        let gate = AccessibilityGate(check: { prompt in prompts.append(prompt); return false })
        XCTAssertFalse(gate.allow())
        XCTAssertFalse(gate.allow())
        XCTAssertFalse(gate.allow())
        XCTAssertEqual(prompts.filter { $0 }.count, 1, "system dialog must be shown exactly once: \(prompts)")
    }

    func testAccessibilityTrustedNeverPrompts() {
        var prompts: [Bool] = []
        let gate = AccessibilityGate(check: { prompt in prompts.append(prompt); return true })
        XCTAssertTrue(gate.allow())
        XCTAssertEqual(prompts, [false])
    }

    func testResetAccessibilityCommand() {
        let cmd = KeyboardEvents.resetAccessibilityCommand(bundleID: "io.github.pluralplay.macdeck")
        XCTAssertEqual(cmd.executable.path, "/usr/bin/tccutil")
        XCTAssertEqual(cmd.arguments, ["reset", "Accessibility", "io.github.pluralplay.macdeck"])
    }

    func testTypingKeepsGraphemesTogether() {
        XCTAssertEqual(KeyboardEvents.typingChunks("a👍🏽б"), [[97], [0xD83D, 0xDC4D, 0xD83C, 0xDFFD], [0x431]])
    }

    func testSymbolCatalogResolvesOnThisOS() {
        let all = SymbolCatalog.available
        XCTAssertGreaterThan(all.count, 80)
        for name in all { XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name) }
        let found = SymbolCatalog.search("speaker")
        XCTAssertFalse(found.isEmpty)
        XCTAssertTrue(found.allSatisfy { $0.contains("speaker") })
        XCTAssertEqual(SymbolCatalog.search("").count, all.count)
    }

    func testAppIconExport() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let name = try XCTUnwrap(AppIconExporter.export(appPath: "/System/Library/CoreServices/Finder.app", to: dir))
        XCTAssertNotNil(NSImage(contentsOf: dir.appendingPathComponent(name)))
        XCTAssertNil(AppIconExporter.export(appPath: "/nope/None.app", to: dir))
    }
}
