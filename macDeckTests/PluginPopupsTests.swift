import XCTest
import WebKit
@testable import macDeck

final class PluginPopupsTests: XCTestCase {
    var dir: URL!
    var opened: [URL] = []

    override func setUpWithError() throws {
        dir = SDKFixtures.tempDir("popups")
        try Data("""
        <script>document.title = window.opener ? window.opener.shared : "no opener";
        if (location.hash == "#close") setTimeout(function(){ window.close(); }, 50);</script>
        """.utf8).write(to: dir.appendingPathComponent("popup.html"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func page(_ script: String) throws -> URL {
        let url = dir.appendingPathComponent("page-\(UUID().uuidString).html")
        try Data("<script>window.shared = 'hello'; \(script)</script>".utf8).write(to: url)
        return url
    }

    func run(_ script: String, wait: TimeInterval = 3, until: (PluginPopups) -> Bool) throws -> PluginPopups {
        let popups = PluginPopups(folder: dir, openExternal: { [unowned self] in self.opened.append($0) })
        let wv = WKWebView(frame: .zero, configuration: PluginWebView.configuration(logHandler: nil))
        wv.uiDelegate = popups
        wv.loadFileURL(try page(script), allowingReadAccessTo: dir)
        let deadline = Date().addingTimeInterval(wait)
        while !until(popups), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        withExtendedLifetime(wv) {}
        return popups
    }

    func testLocalPopupOpensAsWindowWithOpener() throws {
        let popups = try run(#"window.open("popup.html", "_blank", "width=320,height=240");"#) {
            $0.windows.first?.webView.title == "hello"
        }
        XCTAssertEqual(popups.windows.count, 1)
        XCTAssertEqual(popups.windows.first?.webView.title, "hello", "popup can reach window.opener")
        XCTAssertEqual(popups.windows.first?.window.contentLayoutRect.size, NSSize(width: 320, height: 240))
        popups.closeAll()
        XCTAssertTrue(popups.windows.isEmpty)
    }

    func testPopupClosingItselfRemovesTheWindow() throws {
        var sawOpen = false
        let popups = try run(#"window.open("popup.html#close", "_blank");"#) { p in
            if !p.windows.isEmpty { sawOpen = true }
            return sawOpen && p.windows.isEmpty
        }
        XCTAssertTrue(sawOpen)
        XCTAssertTrue(popups.windows.isEmpty)
    }

    func testWebPopupGoesToTheBrowser() throws {
        let popups = try run(#"window.open("https://example.com/login", "_blank");"#) { _ in !self.opened.isEmpty }
        XCTAssertTrue(popups.windows.isEmpty)
        XCTAssertEqual(opened.map(\.absoluteString), ["https://example.com/login"])
    }

    func testFilesOutsideThePluginAreRefused() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString).html")
        try Data("x".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let popups = try run("window.open('\(outside.absoluteString)', '_blank');", wait: 1) { !$0.windows.isEmpty }
        XCTAssertTrue(popups.windows.isEmpty)
        XCTAssertTrue(opened.isEmpty)
    }
}
