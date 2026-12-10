import AppKit
import Combine

/// Keeps the device showing the current page and runs actions on key presses.
final class DeckController {
    let device: DeviceManager
    let store: ProfileStore
    let runner: ActionRunner
    let screens: ScreenDataSource
    private var sentKeys: [KeyPosition: Data] = [:]
    private var sentScreens: [Int: Data] = [:]
    private var bag = Set<AnyCancellable>()

    init(device: DeviceManager, store: ProfileStore, runner: ActionRunner, screens: ScreenDataSource) {
        self.device = device
        self.store = store
        self.runner = runner
        self.screens = screens

        device.onConnect = { [weak self] in self?.deviceConnected() }
        device.onKeyPress = { [weak self] pos in self?.keyPressed(pos) }

        // Coalesce bursts of edits into one redraw.
        store.viewChanges
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.redrawAll() }
            .store(in: &bag)
        store.$profile.map(\.brightness).removeDuplicates()
            .sink { [weak device] in device?.setBrightness($0) }
            .store(in: &bag)
        // Clock, stats and frontmost app only touch the screens.
        screens.objectWillChange
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, self.device.isConnected else { return }
                if self.redrawScreens() { self.device.flush() }
            }
            .store(in: &bag)
    }

    /// Redraws plugin keys when plugins change their look and tells plugins about the device.
    func attach(pluginHost host: PluginHost) {
        KeyRenderer.pluginAppearance = { [weak host] in host?.keyAppearance(for: $0) }
        host.onAppearanceChanged = { [weak self] in
            guard let self = self else { return }
            self.redrawAll()
            // The editor's key previews observe the store.
            self.store.objectWillChange.send()
        }
        device.$state.map { if case .connected = $0 { return true } else { return false } }
            .removeDuplicates()
            .sink { [weak host] in host?.setDeviceConnected($0) }
            .store(in: &bag)
    }

    private func deviceConnected() {
        sentKeys.removeAll()
        sentScreens.removeAll()
        device.setBrightness(store.profile.brightness)
        device.clearAll()
        redrawAll()
    }

    private func keyPressed(_ pos: KeyPosition) {
        if store.isBackSlot(pos) { return store.closeFolder() }
        guard let key = store.key(at: pos) else { return }
        runner.run(key.action, fromKey: key.id)
    }

    func redrawAll() {
        guard device.isConnected else { return }
        let model = device.model
        var changed = false
        for pos in KeyPosition.all {
            let img = KeyRenderer.image(for: store.key(at: pos), size: model.keyImageSize, iconsDirectory: store.iconsDirectory)
            let jpeg = KeyRenderer.deviceJPEG(img, rotationDegrees: model.rotationDegrees)
            if sentKeys[pos] != jpeg {
                device.setKey(pos, jpeg: jpeg)
                sentKeys[pos] = jpeg
                changed = true
            }
        }
        changed = redrawScreens() || changed
        if changed { device.flush() }
    }

    @discardableResult
    private func redrawScreens() -> Bool {
        let model = device.model
        var changed = false
        for (i, content) in screens.contents(screenCount: model.screenCount).enumerated() {
            let img = KeyRenderer.screenImage(content, size: model.screenImageSize)
            let jpeg = KeyRenderer.deviceJPEG(img, rotationDegrees: model.rotationDegrees)
            if sentScreens[i] != jpeg {
                device.setScreen(i, jpeg: jpeg)
                sentScreens[i] = jpeg
                changed = true
            }
        }
        return changed
    }
}
