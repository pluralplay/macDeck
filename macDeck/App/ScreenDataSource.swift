import AppKit
import Combine

/// Live inputs for the secondary screens: clock, CPU/memory usage and the frontmost app.
/// Shared by the device (DeckController) and the editor's preview.
final class ScreenDataSource: ObservableObject {
    /// Updated at every minute boundary (and on wake).
    @Published private(set) var now = Date()
    @Published private(set) var cpu: Double?
    @Published private(set) var memory: Double?
    @Published private(set) var frontmostAppPath: String?
    /// Whether the 2 s CPU/memory timer runs; only while some screen shows them.
    private(set) var isSamplingStats = false

    static let statsInterval: TimeInterval = 2

    private let store: ProfileStore
    private let screenCount: Int
    private var lastTicks: CPUTicks?
    private var statsTimer: Timer?
    private var minuteTimer: Timer?
    private var bag = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    init(store: ProfileStore, screenCount: Int = 3, observeWorkspace: Bool = true) {
        self.store = store
        self.screenCount = screenCount
        store.$profile.map(\.screens).removeDuplicates()
            .sink { [weak self] screens in self?.updateStatsSampling(screens) }
            .store(in: &bag)
        guard observeWorkspace else { return }
        frontmostAppPath = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            // Opening macDeck's own windows shouldn't replace the app being worked in.
            guard app?.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            self?.frontmostAppChanged(path: app?.bundleURL?.path)
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.now = Date()
            self?.scheduleMinuteTimer()
        })
        scheduleMinuteTimer()
    }

    deinit {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        statsTimer?.invalidate()
        minuteTimer?.invalidate()
    }

    func frontmostAppChanged(path: String?) {
        if path != frontmostAppPath { frontmostAppPath = path }
    }

    func context() -> ScreenContext {
        ScreenContext(now: now, locale: ScreenWidgets.appLocale, pageIndex: store.currentPageIndex,
                      pageCount: store.profile.pages.count, pageName: store.currentPage.name,
                      cpu: cpu, memory: memory, frontmostAppPath: frontmostAppPath, iconsDirectory: store.iconsDirectory)
    }

    /// What each of the first `screenCount` screens shows right now.
    func contents(screenCount: Int) -> [ScreenContent] {
        let ctx = context()
        return (0..<screenCount).map { ScreenWidgets.content(ScreenWidgets.widget(at: $0, in: store.profile.screens), ctx) }
    }

    // MARK: - Timers

    private func updateStatsSampling(_ screens: [ScreenWidget]) {
        let needed = ScreenWidgets.needsStats(screens, screenCount: screenCount)
        guard needed != isSamplingStats else { return }
        isSamplingStats = needed
        statsTimer?.invalidate()
        statsTimer = nil
        lastTicks = nil
        if needed {
            sampleStats()
            let t = Timer(timeInterval: Self.statsInterval, repeats: true) { [weak self] _ in self?.sampleStats() }
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            statsTimer = t
        } else {
            cpu = nil
            memory = nil
        }
    }

    private func sampleStats() {
        if let ticks = SystemStats.sampleCPUTicks() {
            if let last = lastTicks, let usage = SystemStats.cpuUsage(from: last, to: ticks) { publish(usage, to: \.cpu) }
            lastTicks = ticks
        }
        if let usage = SystemStats.sampleMemoryUsage() { publish(usage, to: \.memory) }
    }

    /// Screens show whole percents; skip updates that would draw the same thing.
    private func publish(_ value: Double, to key: ReferenceWritableKeyPath<ScreenDataSource, Double?>) {
        let rounded = value.rounded()
        if self[keyPath: key] != rounded { self[keyPath: key] = rounded }
    }

    private func scheduleMinuteTimer() {
        minuteTimer?.invalidate()
        let next = ceil(Date().timeIntervalSinceReferenceDate / 60) * 60 + 0.5
        let t = Timer(fire: Date(timeIntervalSinceReferenceDate: next), interval: 60, repeats: true) { [weak self] _ in
            self?.now = Date()
        }
        RunLoop.main.add(t, forMode: .common)
        minuteTimer = t
    }
}
