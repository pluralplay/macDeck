import XCTest
@testable import macDeck

final class SupportLinksTests: XCTestCase {
    func testUSDTWalletsAreExactlyTheProjectAddresses() {
        XCTAssertEqual(SupportLinks.wallets.map(\.network), ["BSC (BEP20)", "TRON (TRC20)"])
        XCTAssertEqual(SupportLinks.wallets.map(\.address),
                       ["0x2058cBA2635a32d97A95CFd608992F078c458c07", "TCAtQugsCKqV3K6QEu6LKQY4vzax5335DV"])
        XCTAssertTrue(SupportLinks.wallets.allSatisfy { $0.currency == "USDT" })
    }

    func testCopyPutsOnlyTheAddressOnThePasteboard() {
        let board = NSPasteboard(name: NSPasteboard.Name("macdeck-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        SupportLinks.copy(SupportLinks.wallets[1], to: board)
        XCTAssertEqual(board.string(forType: .string), "TCAtQugsCKqV3K6QEu6LKQY4vzax5335DV")
    }

    func testRepositoryLinkPointsAtTheGitHubProject() {
        XCTAssertEqual(SupportLinks.repository.absoluteString, "https://github.com/pluralplay/macDeck")
    }
}
