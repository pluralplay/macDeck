import XCTest
@testable import macDeck

/// Manual end-to-end check with real Stream Dock / Stream Deck plugins (skipped unless configured):
///   TEST_RUNNER_MACDECK_REAL_PLUGINS="/path/a.sdPlugin:/path/b.sdPlugin"
///   TEST_RUNNER_MACDECK_REPORT_DIR=/some/dir     (rendered keys + report.txt)
///   TEST_RUNNER_MACDECK_RUNTIMES=/some/dir       (Node.js download cache; downloads from nodejs.org)
/// Plugins are copied to a temp folder first; the originals are never touched.
final class RealPluginsTests: XCTestCase {
    func testRunRealPlugins() throws {
        let env = ProcessInfo.processInfo.environment
        guard let list = env["MACDECK_REAL_PLUGINS"], !list.isEmpty else { throw XCTSkip("MACDECK_REAL_PLUGINS not set") }
        let report = URL(fileURLWithPath: env["MACDECK_REPORT_DIR"] ?? NSTemporaryDirectory()).appendingPathComponent("real-plugins", isDirectory: true)
        try? FileManager.default.removeItem(at: report)
        try FileManager.default.createDirectory(at: report, withIntermediateDirectories: true)
        let dir = PluginFixtures.tempDir("real")
        PluginLogs.directory = report.appendingPathComponent("Logs")
        let pluginsDir = dir.appendingPathComponent("Plugins")
        try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
        for path in list.split(separator: ":") {
            let src = URL(fileURLWithPath: String(path))
            try FileManager.default.copyItem(at: src, to: pluginsDir.appendingPathComponent(src.lastPathComponent))
        }
        let library = PluginLibrary(directory: pluginsDir)
        let store = ProfileStore(directory: dir.appendingPathComponent("Profile"))
        // Up to two visible actions per plugin, filling the 15 keys.
        var placed: [(PluginManifest, PluginActionRef)] = []
        for m in library.plugins {
            for a in m.actions.filter(\.visibleInActionsList).prefix(2) where placed.count < KeyPosition.count {
                let ref = PluginActionRef(pluginUUID: m.uuid, actionUUID: a.uuid, context: UUID().uuidString, settings: a.defaultSettings)
                store.update(key: KeyPosition(index: placed.count), KeyConfig(title: "", action: .plugin(ref)))
                placed.append((m, ref))
            }
        }
        let server = PluginServer()
        try server.start()
        let node = NodeRuntime(directory: URL(fileURLWithPath: env["MACDECK_RUNTIMES"] ?? dir.appendingPathComponent("Runtimes").path))
        let host = PluginHost(library: library, store: store, transport: server,
                              globalSettings: GlobalSettingsStore(directory: dir.appendingPathComponent("PluginSettings")),
                              makeRunner: { PluginRunnerFactory.make($0, node: node) })
        host.openURL = { NSLog("real-plugins: openUrl %@", $0.absoluteString) }
        server.onMessage = { [weak host] in host?.receive($1, from: $0) }
        server.onClose = { [weak host] in host?.connectionClosed($0) }
        host.setDeviceConnected(true)
        host.start()
        defer { host.stopAll(); server.stop() }

        let uuids = Set(placed.map(\.0.uuid))
        let deadline = Date().addingTimeInterval(180)
        func settled(_ u: String) -> Bool {
            if host.isConnected(u) { return true }
            if case .failed? = host.statuses[u] { return true }
            return false
        }
        while Date() < deadline && !uuids.allSatisfy(settled) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        func snapshot(_ suffix: String) {
            for (i, (_, ref)) in placed.enumerated() {
                let key = store.pluginAction(context: ref.context)!.key
                let img = KeyRenderer.pluginImage(key, host.keyAppearance(for: key) ?? PluginKeyAppearance(), size: 144)
                let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
                try? png.write(to: report.appendingPathComponent("key\(i)-\(suffix).png"))
            }
        }
        snapshot("appear")
        if env["MACDECK_PRESS"] != "0" { for (_, ref) in placed { host.keyPressed(store.pluginAction(context: ref.context)!.ref) } }
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        snapshot("pressed")

        // Property inspectors: open each one in a web view, let it connect, snapshot it.
        var piConnected: [String: Bool] = [:]
        if env["MACDECK_INSPECTORS"] == "1" {
            for (i, (m, ref)) in placed.enumerated() {
                guard let action = m.action(uuid: ref.actionUUID), let page = m.propertyInspectorURL(for: action) else { continue }
                let c = PropertyInspectorController(host: host, context: ref.context, page: page, folder: m.folder)
                let wv = c.load()
                wv.frame = NSRect(x: 0, y: 0, width: 320, height: 480)
                PluginWebView.hostWindow.contentView?.addSubview(wv)
                let until = Date().addingTimeInterval(8)
                while !host.isInspectorConnected(ref.context) && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
                RunLoop.main.run(until: Date().addingTimeInterval(2))
                piConnected[ref.context] = host.isInspectorConnected(ref.context)
                let shot = expectation(description: "pi snapshot")
                wv.takeSnapshot(with: nil) { image, _ in
                    if let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                            .write(to: report.appendingPathComponent("pi\(i).png"))
                    }
                    shot.fulfill()
                }
                wait(for: [shot], timeout: 10)
                c.close()
                wv.removeFromSuperview()
            }
        }

        var lines: [String] = []
        for (i, (m, ref)) in placed.enumerated() {
            let o = host.appearance.overrides[ref.context]
            lines.append("key\(i) \(m.uuid) \(ref.actionUUID) runtime=\(m.runtime) status=\(String(describing: host.statuses[m.uuid])) "
                         + "connected=\(host.isConnected(m.uuid)) pi=\(piConnected[ref.context].map(String.init) ?? "-") title=\(o?.title ?? "-") image=\(o?.image.map { "\($0.width)x\($0.height)" } ?? "-") "
                         + "state=\(store.pluginAction(context: ref.context)!.ref.state) settings=\(store.pluginAction(context: ref.context)!.ref.settings.jsonString.prefix(120))")
        }
        try lines.joined(separator: "\n").write(to: report.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))
    }
}
