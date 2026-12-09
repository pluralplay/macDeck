import Foundation

/// Owns the profile on disk and the current page.
final class ProfileStore: ObservableObject {
    @Published private(set) var profile: Profile
    @Published var currentPageIndex = 0 {
        didSet { if !profile.pages.indices.contains(currentPageIndex) { currentPageIndex = 0 } }
    }

    let directory: URL
    var iconsDirectory: URL { directory.appendingPathComponent("icons", isDirectory: true) }
    private var fileURL: URL { directory.appendingPathComponent("profile.json") }
    private var pendingSave: DispatchWorkItem?

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("macDeck", isDirectory: true)
    }

    init(directory: URL = ProfileStore.defaultDirectory) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("icons"), withIntermediateDirectories: true)
        profile = Self.load(from: directory.appendingPathComponent("profile.json")) ?? .makeDefault()
    }

    /// Loads the profile; a file that cannot be decoded is moved aside so it is never overwritten.
    private static func load(from url: URL) -> Profile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let p = try? JSONDecoder().decode(Profile.self, from: data),
           p.version <= Profile.currentVersion, !p.pages.isEmpty,
           p.pages.allSatisfy({ $0.keys.count == KeyPosition.count }) {
            return p
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = url.deletingLastPathComponent().appendingPathComponent("profile.json.bak-\(stamp)")
        try? FileManager.default.moveItem(at: url, to: backup)
        NSLog("macDeck: unreadable profile moved to %@", backup.path)
        return nil
    }

    var currentPage: Page { profile.pages[currentPageIndex] }

    func key(at pos: KeyPosition) -> KeyConfig? { currentPage.keys[pos.index] }

    func goTo(_ target: PageTarget) {
        let n = profile.pages.count
        switch target {
        case .next: currentPageIndex = (currentPageIndex + 1) % n
        case .previous: currentPageIndex = (currentPageIndex - 1 + n) % n
        case .index(let i): if profile.pages.indices.contains(i) { currentPageIndex = i }
        }
    }

    func update(key pos: KeyPosition, _ config: KeyConfig?) {
        profile.pages[currentPageIndex].keys[pos.index] = config
        save()
    }

    func swapKeys(_ a: KeyPosition, _ b: KeyPosition) {
        let valid = 0..<KeyPosition.count
        guard a != b, valid.contains(a.index), valid.contains(b.index) else { return }
        profile.pages[currentPageIndex].keys.swapAt(a.index, b.index)
        save()
    }

    func addPage() {
        profile.pages.append(Page(name: String(format: L("Page %d"), profile.pages.count + 1)))
        save()
    }

    func renamePage(at index: Int, to name: String) {
        guard profile.pages.indices.contains(index) else { return }
        profile.pages[index].name = name
        save()
    }

    func removePage(at index: Int) {
        guard profile.pages.count > 1, profile.pages.indices.contains(index) else { return }
        profile.pages.remove(at: index)
        if currentPageIndex >= profile.pages.count { currentPageIndex = profile.pages.count - 1 }
        save()
    }

    func pageIndex(id: UUID) -> Int? { profile.pages.firstIndex { $0.id == id } }

    func goTo(pageID: UUID) {
        if let i = pageIndex(id: pageID) { currentPageIndex = i }
    }

    /// Makes `bundleID` switch to the page when that app becomes frontmost.
    func bindApp(_ bundleID: String, toPage id: UUID) {
        guard let i = pageIndex(id: id), !profile.pages[i].boundApps.contains(bundleID) else { return }
        profile.pages[i].boundApps.append(bundleID)
        save()
    }

    func unbindApp(_ bundleID: String, fromPage id: UUID) {
        guard let i = pageIndex(id: id) else { return }
        profile.pages[i].boundApps.removeAll { $0 == bundleID }
        save()
    }

    /// Sets what secondary screen `index` shows; missing entries before it become `.none`.
    func setScreen(_ index: Int, _ widget: ScreenWidget) {
        guard index >= 0 else { return }
        var screens = profile.screens
        while screens.count <= index { screens.append(.none) }
        screens[index] = widget
        setScreens(screens)
    }

    func setScreens(_ screens: [ScreenWidget]) {
        profile.screens = screens
        save()
    }

    func setBrightness(_ value: Int) {
        profile.brightness = min(max(value, 0), 100)
        save()
    }

    // MARK: - Plugin actions

    /// Where a plugin action instance lives, found by its context.
    struct PluginActionLocation: Equatable {
        var page: Int
        var position: KeyPosition
        var ref: PluginActionRef
        var key: KeyConfig
    }

    func pluginAction(context: String) -> PluginActionLocation? {
        for (p, page) in profile.pages.enumerated() {
            for (i, key) in page.keys.enumerated() {
                if let key = key, case .plugin(let ref) = key.action, ref.context == context {
                    return PluginActionLocation(page: p, position: KeyPosition(index: i), ref: ref, key: key)
                }
            }
        }
        return nil
    }

    /// Every placed plugin action, on all pages.
    var pluginActions: [PluginActionRef] {
        profile.pages.flatMap { $0.keys.compactMap { key -> PluginActionRef? in
            if let key = key, case .plugin(let ref) = key.action { return ref }
            return nil
        } }
    }

    /// Changes a plugin action's settings or state wherever it is; returns false if the context is unknown.
    @discardableResult
    func updatePluginAction(context: String, _ change: (inout PluginActionRef) -> Void) -> Bool {
        guard let loc = pluginAction(context: context) else { return false }
        var ref = loc.ref
        change(&ref)
        guard ref != loc.ref else { return true }
        var key = loc.key
        key.action = .plugin(ref)
        profile.pages[loc.page].keys[loc.position.index] = key
        save()
        return true
    }

    /// Debounced save.
    func save() {
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try enc.encode(profile).write(to: fileURL, options: .atomic) }
        catch { NSLog("macDeck: failed to save profile: %@", error.localizedDescription) }
    }
}
