import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var device: DeviceManager!
    private var store: ProfileStore!
    private var deck: DeckController!
    private var statusMenu: StatusMenu!

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests host the app; keep it inert there.
        if NSClassFromString("XCTestCase") != nil { return }

        let store = ProfileStore()
        let device = DeviceManager()
        let runner = ActionRunner(pageHandler: { [weak store] in store?.goTo($0) })
        self.store = store
        self.device = device
        deck = DeckController(device: device, store: store, runner: runner)
        statusMenu = StatusMenu(device: device, store: store,
                                openEditor: { [weak self] in self?.showEditor() },
                                openSettings: { [weak self] in self?.showSettings() })
        device.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.saveNow()
        device?.shutdown()
    }

    func showEditor() {}
    func showSettings() {}
}

/// Localized string lookup (keys are the English text).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
