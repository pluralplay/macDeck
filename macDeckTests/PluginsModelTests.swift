import XCTest
@testable import macDeck

final class PluginsModelTests: XCTestCase {
    func testAcceptedFileTypes() {
        XCTAssertTrue(PluginsModel.isAccepted(URL(fileURLWithPath: "/x/com.a.streamDeckPlugin")))
        XCTAssertTrue(PluginsModel.isAccepted(URL(fileURLWithPath: "/x/a.ZIP")))
        XCTAssertTrue(PluginsModel.isAccepted(URL(fileURLWithPath: "/x/com.a.sdPlugin")))
        XCTAssertFalse(PluginsModel.isAccepted(URL(fileURLWithPath: "/x/a.dmg")))
    }

    func testSummary() throws {
        let fx = PluginFixtures()
        defer { fx.cleanUp() }
        let m = try PluginManifest.load(from: try fx.plugin("com.test.sum", name: "Sum", version: "1.2"))
        let err = PluginInstaller.InstallError.noPlugin

        let one = PluginsModel.summary([("a.zip", .success(m))])
        XCTAssertFalse(one.isError)
        XCTAssertTrue(one.text.contains("Sum") && one.text.contains("1.2"), one.text)

        XCTAssertFalse(PluginsModel.summary([("a", .success(m)), ("b", .success(m))]).isError)

        let failed = PluginsModel.summary([("bad.zip", .failure(err))])
        XCTAssertTrue(failed.isError)
        XCTAssertTrue(failed.text.contains("bad.zip") && failed.text.contains(err.localizedDescription), failed.text)

        let mixed = PluginsModel.summary([("a", .success(m)), ("bad.zip", .failure(err))])
        XCTAssertTrue(mixed.isError)
        XCTAssertTrue(mixed.text.contains("bad.zip"), mixed.text)
    }

    func testInstallAllInBackgroundReportsEachSource() throws {
        let fx = PluginFixtures()
        defer { fx.cleanUp() }
        let library = PluginLibrary(directory: fx.dir("installed"))
        let installer = PluginInstaller(library: library, temporaryDirectory: fx.dir("tmp"))
        let good = try fx.plugin("com.test.bg")
        let done = expectation(description: "installed")
        var results: [Result<PluginManifest, Error>] = []
        var onMain = false
        installer.installAllInBackground(from: [good, fx.dir("nothing")]) {
            results = $0
            onMain = Thread.isMainThread
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertTrue(onMain)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual((try? results[0].get())?.uuid, "com.test.bg")
        XCTAssertThrowsError(try results[1].get())
        XCTAssertEqual(library.plugins.map(\.uuid), ["com.test.bg"])
    }
}
