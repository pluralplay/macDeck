import XCTest
@testable import macDeck

final class ActionRunnerTests: XCTestCase {
    func testPageActionCallsHandler() {
        var got: [PageTarget] = []
        let runner = ActionRunner(pageHandler: { got.append($0) })
        runner.run(.page(.next))
        runner.run(.page(.index(3)))
        XCTAssertEqual(got, [.next, .index(3)])
    }

    func testShellActionRunsCommand() throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("macdeck-\(UUID().uuidString)")
        let runner = ActionRunner(pageHandler: { _ in })
        runner.run(.shell("touch '\(marker.path)'"))
        let deadline = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: marker.path) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        try? FileManager.default.removeItem(at: marker)
    }

    func testMissingAppDoesNotCrash() {
        ActionRunner(pageHandler: { _ in }).run(.openApp(path: "/nope/None.app"))
    }
}
