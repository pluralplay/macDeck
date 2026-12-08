import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var device: DeviceManager!
    private var store: ProfileStore!
    private var deck: DeckController!
    private var statusMenu: StatusMenu!
    private var runner: ActionRunner!
    private(set) var pluginLibrary: PluginLibrary!
    private var pluginServer: PluginServer?
    private var pluginHost: PluginHost?
    private let windows = WindowManager()

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests host the app; keep it inert there.
        if NSClassFromString("XCTestCase") != nil { return }

        let firstLaunch = !FileManager.default.fileExists(atPath: ProfileStore.defaultDirectory.appendingPathComponent("profile.json").path)
        let store = ProfileStore()
        let device = DeviceManager()
        let runner = ActionRunner(pageHandler: { [weak store] in store?.goTo($0) })
        self.store = store
        self.device = device
        self.runner = runner
        deck = DeckController(device: device, store: store, runner: runner)
        startPlugins(store: store, runner: runner)
        statusMenu = StatusMenu(device: device, store: store,
                                openEditor: { [weak self] in self?.showEditor() },
                                openSettings: { [weak self] in self?.showSettings() })
        device.start()
        // Ask for Accessibility once, right away; silent when already granted.
        _ = KeyboardEvents.gate.allow()
        if firstLaunch { showEditor(); store.saveNow() }
        else if UserDefaults.standard.bool(forKey: "openEditor") { showEditor() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pluginHost?.stopAll()
        pluginServer?.stop()
        store?.saveNow()
        device?.shutdown()
    }

    /// Plugin library, WebSocket server and host; plugin key presses go to the host.
    private func startPlugins(store: ProfileStore, runner: ActionRunner) {
        let library = PluginLibrary()
        let server = PluginServer()
        do { try server.start() } catch { NSLog("macDeck: plugin server failed to start: %@", "\(error)") }
        let node = NodeRuntime()
        let host = PluginHost(library: library, store: store, transport: server,
                              makeRunner: { PluginRunnerFactory.make($0, node: node) })
        server.onMessage = { [weak host] in host?.receive($1, from: $0) }
        server.onClose = { [weak host] in host?.connectionClosed($0) }
        runner.pluginHandler = { [weak host] in host?.keyPressed($0) }
        deck.attach(pluginHost: host)
        pluginLibrary = library
        pluginServer = server
        pluginHost = host
        host.start()
    }

    func showEditor() {
        windows.show(id: "editor", title: L("macDeck Editor"), size: NSSize(width: 900, height: 520)) {
            EditorView(store: store, device: device, runAction: { [weak self] in self?.runner.run($0) })
                .environment(\.pluginHost, pluginHost)
        }
    }

    func showSettings() {
        windows.show(id: "settings", title: L("macDeck Settings"), size: NSSize(width: 460, height: 300), resizable: false) {
            SettingsView(store: store, device: device)
        }
    }
}

/// Localized string lookup (keys are the English text).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
