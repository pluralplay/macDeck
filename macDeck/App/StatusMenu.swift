import AppKit
import Combine

/// The menu-bar item and its menu.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let device: DeviceManager
    private let store: ProfileStore
    private let openEditor: () -> Void
    private let openSettings: () -> Void
    private let openPlugins: () -> Void
    private let checkForUpdates: () -> Void
    private var bag = Set<AnyCancellable>()

    init(device: DeviceManager, store: ProfileStore, openEditor: @escaping () -> Void, openSettings: @escaping () -> Void,
         openPlugins: @escaping () -> Void = {}, checkForUpdates: @escaping () -> Void = {}) {
        self.device = device
        self.store = store
        self.openEditor = openEditor
        self.openSettings = openSettings
        self.openPlugins = openPlugins
        self.checkForUpdates = checkForUpdates
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        device.$state.sink { [weak self] state in self?.updateIcon(state) }.store(in: &bag)
    }

    private func updateIcon(_ state: DeviceManager.State) {
        let connected: Bool
        if case .connected = state { connected = true } else { connected = false }
        let img = NSImage(systemSymbolName: connected ? "square.grid.3x3.fill" : "square.grid.3x3",
                          accessibilityDescription: "macDeck")
        img?.isTemplate = true
        item.button?.image = img
        item.button?.appearsDisabled = !connected
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status: String
        switch device.state {
        case .connected(let name): status = String(format: L("Connected: %@"), name)
        case .disconnected: status = L("Device not connected")
        case .blockedByVendorApp: status = L("Stream Dock app is using the device")
        }
        menu.addItem(withTitle: status, action: nil, keyEquivalent: "").isEnabled = false
        if device.state == .blockedByVendorApp {
            menu.addItem(item(L("Quit Stream Dock"), #selector(quitVendor)))
        }
        if !KeyboardEvents.ensureAccessibility(prompt: false) {
            menu.addItem(item(L("⚠ Accessibility access needed…"), #selector(settings)))
        }
        menu.addItem(.separator())
        menu.addItem(item(L("Open Editor…"), #selector(editor), key: "e"))
        menu.addItem(item(L("Plugins…"), #selector(plugins)))

        let pages = NSMenuItem(title: L("Pages"), action: nil, keyEquivalent: "")
        let pagesMenu = NSMenu()
        for (i, page) in store.profile.pages.enumerated() {
            let it = item(page.name, #selector(goToPage(_:)))
            it.tag = i
            it.state = i == store.currentPageIndex ? .on : .off
            pagesMenu.addItem(it)
        }
        pages.submenu = pagesMenu
        menu.addItem(pages)

        let bright = NSMenuItem(title: L("Brightness"), action: nil, keyEquivalent: "")
        let brightMenu = NSMenu()
        for v in [10, 25, 50, 75, 100] {
            let it = item("\(v)%", #selector(setBrightness(_:)))
            it.tag = v
            it.state = v == store.profile.brightness ? .on : .off
            brightMenu.addItem(it)
        }
        bright.submenu = brightMenu
        menu.addItem(bright)

        menu.addItem(.separator())
        menu.addItem(item(L("Settings…"), #selector(settings), key: ","))
        menu.addItem(item(L("Check for Updates…"), #selector(updates)))
        menu.addItem(.separator())
        menu.addItem(item(L("Quit macDeck"), #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = self
        return it
    }

    @objc private func quitVendor() { DeviceManager.quitVendorApp() }
    @objc private func editor() { openEditor() }
    @objc private func settings() { openSettings() }
    @objc private func plugins() { openPlugins() }
    @objc private func updates() { checkForUpdates() }
    @objc private func goToPage(_ sender: NSMenuItem) { store.goTo(.index(sender.tag)) }
    @objc private func setBrightness(_ sender: NSMenuItem) { store.setBrightness(sender.tag) }
    @objc private func quit() { NSApp.terminate(nil) }
}
