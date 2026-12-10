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
    /// Holds pauses until `flush()`; records their durations.
    final class HeldScheduler: MacroScheduler {
        var delays: [Int] = []
        var pending: [() -> Void] = []
        func after(milliseconds: Int, _ work: @escaping () -> Void) { delays.append(milliseconds); pending.append(work) }
        func flush() { while !pending.isEmpty { pending.removeFirst()() } }
    }

    func key(_ a: ActionConfig, id: UUID = UUID()) -> KeyConfig { KeyConfig(id: id, title: "", action: a) }

    func testMacroRunsStepsInOrderWithPauses() {
        var got: [PageTarget] = []
        let k1 = key(.page(.index(1)))
        let sched = HeldScheduler()
        let runner = ActionRunner(pageHandler: { got.append($0) }, keyLookup: { $0 == k1.id ? k1 : nil }, scheduler: sched)
        runner.run(.multi([.key(k1.id), .pause(milliseconds: 300), .action(.page(.index(2)))]), fromKey: UUID())
        XCTAssertEqual(got, [.index(1)])
        XCTAssertEqual(sched.delays, [300])
        sched.flush()
        XCTAssertEqual(got, [.index(1), .index(2)])
    }

    func testMacroSkipsMissingMultiAndSelf() {
        var got: [PageTarget] = []
        let me = UUID()
        let other = key(.multi([.action(.page(.index(9)))]))
        let selfKey = key(.multi([]), id: me)
        let lookup: (UUID) -> KeyConfig? = { id in [other.id: other, me: selfKey][id] }
        let runner = ActionRunner(pageHandler: { got.append($0) }, keyLookup: lookup, scheduler: HeldScheduler())
        runner.run(.multi([.key(UUID()), .key(other.id), .key(me), .action(.page(.index(4)))]), fromKey: me)
        XCTAssertEqual(got, [.index(4)])
    }

    func testMacroIgnoredWhileRunning() {
        var got: [PageTarget] = []
        let sched = HeldScheduler()
        let runner = ActionRunner(pageHandler: { got.append($0) }, scheduler: sched)
        let macroKey = UUID()
        let macro = ActionConfig.multi([.pause(milliseconds: 100), .action(.page(.next))])
        runner.run(macro, fromKey: macroKey)
        runner.run(macro, fromKey: macroKey)
        XCTAssertEqual(sched.pending.count, 1)
        sched.flush()
        XCTAssertEqual(got, [.next])
        runner.run(macro, fromKey: macroKey)
        sched.flush()
        XCTAssertEqual(got, [.next, .next])
    }

    func testFolderActionCallsHandler() {
        var opened: [UUID] = []
        let f = UUID()
        let runner = ActionRunner(pageHandler: { _ in }, folderHandler: { opened.append($0) })
        runner.run(.folder(f))
        XCTAssertEqual(opened, [f])
    }
}
