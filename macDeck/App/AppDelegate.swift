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
        let screens = ScreenDataSource(store: store, screenCount: device.model.screenCount)
        self.screens = screens
        deck = DeckController(device: device, store: store, runner: runner, screens: screens)
        autoPages = AutoPageController(store: store)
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
        store?.saveNow()
        device?.shutdown()
    }

    func showEditor() {
        windows.show(id: "editor", title: L("macDeck Editor"), size: NSSize(width: 900, height: 520)) {
            EditorView(store: store, device: device, screens: screens, runAction: { [weak self] in self?.runner.run($0) })
        }
    }

    func showSettings() {
        windows.show(id: "settings", title: L("macDeck Settings"), size: NSSize(width: 460, height: 520), resizable: false) {
            SettingsView(store: store, device: device)
        }
    }
}

/// Localized string lookup (keys are the English text).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
