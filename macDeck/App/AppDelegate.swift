import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var device: DeviceManager!
    private var store: ProfileStore!
    private var deck: DeckController!
    private var statusMenu: StatusMenu!
    private var runner: ActionRunner!
    private var screens: ScreenDataSource!
    private var autoPages: AutoPageController!
    private(set) var pluginLibrary: PluginLibrary!
    private(set) var pluginInstaller: PluginInstaller!
    private var pluginsModel: PluginsModel!
    /// Plugin files opened (e.g. double-clicked) before launch finished.
    private var pendingPluginFiles: [URL] = []
    private var pluginServer: PluginServer?
    private var pluginHost: PluginHost?
    private let windows = WindowManager()
    private var updater: AppUpdater!

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests host the app; keep it inert there.
        if NSClassFromString("XCTestCase") != nil { return }

        updater = AppUpdater(startingUpdater: true)
        let firstLaunch = !FileManager.default.fileExists(atPath: ProfileStore.defaultDirectory.appendingPathComponent("profile.json").path)
        let store = ProfileStore()
        let device = DeviceManager()
        let runner = ActionRunner(pageHandler: { [weak store] in store?.goTo($0) },
                                  folderHandler: { [weak store] in store?.reveal(folder: $0) },
                                  keyLookup: { [weak store] in store?.locate(keyID: $0)?.key })
        self.store = store
        self.device = device
        self.runner = runner
        let screens = ScreenDataSource(store: store, screenCount: device.model.screenCount)
        self.screens = screens
        deck = DeckController(device: device, store: store, runner: runner, screens: screens)
        autoPages = AutoPageController(store: store)
        let library = PluginLibrary()
        let installer = PluginInstaller(library: library)
        pluginLibrary = library
        pluginInstaller = installer
        pluginsModel = PluginsModel(library: library, installer: installer)
        ChildProcesses.shared.killStale()   // left behind if the last run crashed
        startPlugins(store: store, runner: runner)
        installer.onWillUninstall = { [weak self] in self?.pluginHost?.stopPlugin($0) }
        installer.onWillUpdate = { [weak self] in self?.pluginHost?.stopPlugin($0) }
        statusMenu = StatusMenu(device: device, store: store,
                                openEditor: { [weak self] in self?.showEditor() },
                                openSettings: { [weak self] in self?.showSettings() },
                                openPlugins: { [weak self] in self?.showPlugins() },
                                checkForUpdates: { [weak self] in self?.updater.checkNow() })
        device.start()
        // Ask for Accessibility once, right away; silent when already granted.
        _ = KeyboardEvents.gate.allow()
        if firstLaunch { showEditor(); store.saveNow() }
        else if UserDefaults.standard.bool(forKey: "openEditor") { showEditor() }
        if !pendingPluginFiles.isEmpty {
            installPluginFiles(pendingPluginFiles)
            pendingPluginFiles = []
        }
    }

    /// Double-clicked `.streamDeckPlugin` files (and files dropped on the app icon).
    func application(_ application: NSApplication, open urls: [URL]) {
        if NSClassFromString("XCTestCase") != nil { return }
        if pluginsModel == nil { pendingPluginFiles += urls } else { installPluginFiles(urls) }
    }

    private func installPluginFiles(_ urls: [URL]) {
        showPlugins()
        pluginsModel.install(files: urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        pluginHost?.stopAll()
        ChildProcesses.shared.terminateAll()
        pluginServer?.stop()
        store?.saveNow()
        device?.shutdown()
    }

    /// Plugin library, WebSocket server and host; plugin key presses go to the host.
    private func startPlugins(store: ProfileStore, runner: ActionRunner) {
        let library = pluginLibrary!
        let server = PluginServer()
        do { try server.start() } catch { NSLog("macDeck: plugin server failed to start: %@", "\(error)") }
        let node = NodeRuntime()
        let host = PluginHost(library: library, store: store, transport: server,
                              makeRunner: { PluginRunnerFactory.make($0, node: node) })
        server.onMessage = { [weak host] in host?.receive($1, from: $0) }
        server.onClose = { [weak host] in host?.connectionClosed($0) }
        runner.pluginHandler = { [weak host] in host?.keyPressed($0) }
        deck.attach(pluginHost: host)
        pluginServer = server
        pluginHost = host
        host.start()
    }

    func showEditor() {
        windows.show(id: "editor", title: L("macDeck Editor"), size: NSSize(width: 1000, height: 760)) {
            EditorView(store: store, device: device, screens: screens, runAction: { [weak self] in self?.runner.run($0) },
                       openPlugins: { [weak self] in self?.showPlugins() })
                .environment(\.pluginHost, pluginHost)
        }
    }

    func showPlugins() {
        windows.show(id: "plugins", title: L("macDeck Plugins"), size: NSSize(width: 720, height: 520)) {
            PluginsView(model: pluginsModel)
        }
    }

    static let settingsHeight: CGFloat = 680

    func showSettings() {
        windows.show(id: "settings", title: L("macDeck Settings"), size: NSSize(width: 460, height: Self.settingsHeight), resizable: false) {
            SettingsView(store: store, device: device, updater: updater)
        }
    }
}

/// Localized string lookup (keys are the English text).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
