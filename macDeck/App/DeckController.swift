import AppKit
import Combine

/// Keeps the device showing the current page and runs actions on key presses.
final class DeckController {
    let device: DeviceManager
    let store: ProfileStore
    let runner: ActionRunner
    private var sentKeys: [KeyPosition: Data] = [:]
    private var sentScreens: [Int: Data] = [:]
    private var bag = Set<AnyCancellable>()
    private var minuteTimer: Timer?

    init(device: DeviceManager, store: ProfileStore, runner: ActionRunner) {
        self.device = device
        self.store = store
        self.runner = runner

        device.onConnect = { [weak self] in self?.deviceConnected() }
        device.onKeyPress = { [weak self] pos in self?.keyPressed(pos) }

        // Coalesce bursts of edits into one redraw.
        store.$profile.combineLatest(store.$currentPageIndex)
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.redrawAll() }
            .store(in: &bag)
        store.$profile.map(\.brightness).removeDuplicates()
            .sink { [weak device] in device?.setBrightness($0) }
            .store(in: &bag)
        scheduleMinuteTimer()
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
        guard let action = store.key(at: pos)?.action else { return }
        runner.run(action)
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

    /// Screen 0: time, 1: date, 2: page n/N.
    static func screenLines(store: ProfileStore, now: Date = Date()) -> [[String]] {
        let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        let time = DateFormatter(); time.locale = locale; time.setLocalizedDateFormatFromTemplate("jjmm")
        let date = DateFormatter(); date.locale = locale; date.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return [
            [time.string(from: now)],
            date.string(from: now).components(separatedBy: ", "),
            ["\(store.currentPageIndex + 1)/\(store.profile.pages.count)"],
        ]
    }

    @discardableResult
    private func redrawScreens() -> Bool {
        let model = device.model
        let lines = Self.screenLines(store: store)
        var changed = false
        for i in 0..<min(model.screenCount, lines.count) {
            let img = KeyRenderer.screenImage(lines: lines[i], size: model.screenImageSize)
            let jpeg = KeyRenderer.deviceJPEG(img, rotationDegrees: model.rotationDegrees)
            if sentScreens[i] != jpeg {
                device.setScreen(i, jpeg: jpeg)
                sentScreens[i] = jpeg
                changed = true
            }
        }
        return changed
    }

    private func scheduleMinuteTimer() {
        let next = ceil(Date().timeIntervalSinceReferenceDate / 60) * 60 + 0.5
        let t = Timer(fire: Date(timeIntervalSinceReferenceDate: next), interval: 60, repeats: true) { [weak self] _ in
            guard let self = self, self.device.isConnected else { return }
            if self.redrawScreens() { self.device.flush() }
        }
        RunLoop.main.add(t, forMode: .common)
        minuteTimer = t
    }
}
