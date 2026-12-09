import XCTest
import CryptoKit
@testable import macDeck

final class UpdaterTests: XCTestCase {
    func testFeedPerArchitecture() {
        XCTAssertEqual(UpdateFeed.url(arch: "arm64").absoluteString,
                       "https://github.com/pluralplay/macDeck/releases/latest/download/appcast-apple-silicon.xml")
        XCTAssertEqual(UpdateFeed.url(arch: "x86_64").absoluteString,
                       "https://github.com/pluralplay/macDeck/releases/latest/download/appcast-intel.xml")
    }

    func testCurrentFeedMatchesBuildArchitecture() {
        #if arch(arm64)
        XCTAssertTrue(UpdateFeed.current.lastPathComponent.contains("apple-silicon"))
        #else
        XCTAssertTrue(UpdateFeed.current.lastPathComponent.contains("intel"))
        #endif
    }

    func testInfoPlistTurnsOnSignedAutomaticUpdates() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let key = try XCTUnwrap(info["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: key)?.count, 32)
        XCTAssertEqual(info["SUEnableAutomaticChecks"] as? Bool, true)
        XCTAssertEqual(info["SUAutomaticallyUpdate"] as? Bool, true)
    }

    func testSparkleIsEmbedded() throws {
        let fw = try XCTUnwrap(Bundle.main.privateFrameworksURL).appendingPathComponent("Sparkle.framework")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fw.path))
    }

    func testIdleUpdaterReportsItsSettingsWithoutGoingOnline() {
        let u = AppUpdater(startingUpdater: false)
        XCTAssertEqual(u.feedURLString(for: u.updater), UpdateFeed.current.absoluteString)
        XCTAssertFalse(u.canCheck)
    }
}

final class AppcastScriptTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    func testAppcastIsSignedAndDescribesTheDMG() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("appcast-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dmg = dir.appendingPathComponent("macDeck-0.3-apple-silicon.dmg")
        let payload = Data((0..<5000).map { UInt8($0 % 251) })
        try payload.write(to: dmg)
        let notes = dir.appendingPathComponent("notes.md")
        try "- Color picker in a popover\n".write(to: notes, atomically: true, encoding: .utf8)
        let key = Curve25519.Signing.PrivateKey()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.repo.appendingPathComponent("Scripts/make-appcast.sh").path,
                       dmg.path, "0.3", "42", "https://example.com/v0.3/macDeck-0.3-apple-silicon.dmg", notes.path]
        p.environment = ["PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin",
                         "SPARKLE_PRIVATE_KEY": key.rawRepresentation.base64EncodedString()]
        let out = Pipe(); p.standardOutput = out
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        let xml = try XMLDocument(data: out.fileHandleForReading.readDataToEndOfFile())

        func one(_ path: String) throws -> XMLNode { try XCTUnwrap(try xml.nodes(forXPath: path).first, path) }
        XCTAssertEqual(try one("//item/*[local-name()='version']").stringValue, "42")
        XCTAssertEqual(try one("//item/*[local-name()='shortVersionString']").stringValue, "0.3")
        XCTAssertEqual(try one("//item/*[local-name()='minimumSystemVersion']").stringValue, "12.0")
        XCTAssertEqual(try one("//item/description/@*[local-name()='format']").stringValue, "markdown")
        XCTAssertTrue(try one("//item/description").stringValue!.contains("Color picker in a popover"))
        XCTAssertEqual(try one("//enclosure/@url").stringValue, "https://example.com/v0.3/macDeck-0.3-apple-silicon.dmg")
        XCTAssertEqual(try one("//enclosure/@length").stringValue, "5000")
        let sig = try XCTUnwrap(Data(base64Encoded: try one("//enclosure/@*[local-name()='edSignature']").stringValue!))
        XCTAssertTrue(key.publicKey.isValidSignature(sig, for: payload))
    }
}
