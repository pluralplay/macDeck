import Combine
import Foundation

/// Where a key lives: on a top-level page or inside a folder.
enum KeyContainer: Equatable {
    case page(Int)
    case folder(UUID)
}

/// One step of the editor's breadcrumb: the page (`id` nil), then each open folder.
struct Crumb: Equatable {
    let id: UUID?
    let name: String
}

/// Owns the profile on disk, the current page and the open folders.
final class ProfileStore: ObservableObject {
    @Published private(set) var profile: Profile {
        didSet { trimFolderPath() }
    }
    @Published var currentPageIndex = 0 {
        didSet {
            if !profile.pages.indices.contains(currentPageIndex) { currentPageIndex = 0 }
            if currentPageIndex != oldValue { folderPath = [] }
        }
    }
    /// Open folders, outermost first; empty while a page itself is shown.
    @Published private(set) var folderPath: [UUID] = []

    /// Fires whenever what the device shows may have changed: profile, page or open folder.
    var viewChanges: AnyPublisher<Void, Never> {
        Publishers.CombineLatest3($profile, $currentPageIndex, $folderPath).map { _ in () }.eraseToAnyPublisher()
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
        profile = Self.load(from: directory.appendingPathComponent("profile.json")).map(Self.pruned) ?? .makeDefault()
    }

    /// Drops folders that no key can reach (and malformed ones).
    static func pruned(_ p: Profile) -> Profile {
        var p = p
        p.folders.removeAll { $0.keys.count != KeyPosition.count }
        let byID = Dictionary(p.folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var reachable = Set<UUID>()
        var queue = p.pages.flatMap { Self.folderIDs(in: $0.keys) }
        while let id = queue.popLast() {
            guard !reachable.contains(id), let f = byID[id] else { continue }
            reachable.insert(id)
            queue += Self.folderIDs(in: f.keys)
        }
        p.folders.removeAll { !reachable.contains($0.id) }
        return p
    }

    private static func folderIDs(in keys: [KeyConfig?]) -> [UUID] {
        keys.compactMap { if case .folder(let id)? = $0?.action { return id } else { return nil } }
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

    /// What the device shows: the page, or the innermost open folder with its Back key.
    /// Next/previous page make no sense inside a folder: not as a key there, nor as a step of a macro there.
    static func allows(_ action: ActionConfig, in container: KeyContainer) -> Bool {
        guard case .folder = container else { return true }
        switch action {
        case .page(.next), .page(.previous): return false
        case .multi(let steps):
            return !steps.contains { if case .action(let a) = $0 { return !allows(a, in: container) }; return false }
        default: return true
        }
    }

    /// The page showing, or the page under the open folders.
    var currentPageID: UUID { profile.pages[currentPageIndex].id }

    var currentPage: Page {
        if let id = folderPath.last, let f = folder(id) {
            var keys = f.keys
            keys[KeyConfig.backSlot.index] = KeyConfig.back
            return Page(id: f.id, name: f.name, keys: keys)
        }
        return profile.pages[currentPageIndex]
    }

    func key(at pos: KeyPosition) -> KeyConfig? { currentPage.keys[pos.index] }

    func goTo(_ target: PageTarget) {
        folderPath = []
        let n = profile.pages.count
        switch target {
        case .next: currentPageIndex = (currentPageIndex + 1) % n
        case .previous: currentPageIndex = (currentPageIndex - 1 + n) % n
        case .index(let i): if profile.pages.indices.contains(i) { currentPageIndex = i }
        }
    }

    /// Replaces the key in the open page or folder. A key that stays a key keeps its ID, so
    /// multi-action steps follow it; replacing a folder key deletes that folder's tree.
    func update(key pos: KeyPosition, _ config: KeyConfig?) {
        guard !isBackSlot(pos) else { return }
        let container = currentContainer
        if let c = config, !Self.allows(c.action, in: container) { return }
        let old = keys(in: container)[pos.index]
        var new = config
        if let o = old, var n = new { n.id = o.id; new = n }
        setKey(new, at: pos.index, in: container)
        if case .folder(let id)? = old?.action, new?.action != .folder(id) { removeFolderTree(id) }
        // A folder is named after the key that opens it.
        if case .folder(let id)? = new?.action, let title = new?.title, !title.isEmpty,
           let i = profile.folders.firstIndex(where: { $0.id == id }), profile.folders[i].name != title {
            profile.folders[i].name = title
        }
        save()
    }

    func swapKeys(_ a: KeyPosition, _ b: KeyPosition) {
        let valid = 0..<KeyPosition.count
        guard a != b, valid.contains(a.index), valid.contains(b.index), !isBackSlot(a), !isBackSlot(b) else { return }
        let container = currentContainer
        var ks = keys(in: container)
        ks.swapAt(a.index, b.index)
        setKeys(ks, in: container)
        save()
    }

    // MARK: - Folders

    var isInFolder: Bool { !folderPath.isEmpty }

    func isBackSlot(_ pos: KeyPosition) -> Bool { isInFolder && pos == KeyConfig.backSlot }

    /// The open page or folder that edits apply to.
    var currentContainer: KeyContainer {
        if let id = folderPath.last { return .folder(id) }
        return .page(currentPageIndex)
    }

    func folder(_ id: UUID) -> Folder? { profile.folders.first { $0.id == id } }

    /// Adds an empty folder; place a `.folder(id)` key to reach it.
    func createFolder(named name: String) -> UUID {
        let f = Folder(name: name)
        profile.folders.append(f)
        save()
        return f.id
    }

    func renameFolder(_ id: UUID, to name: String) {
        guard let i = profile.folders.firstIndex(where: { $0.id == id }) else { return }
        profile.folders[i].name = name
        save()
    }

    func openFolder(_ id: UUID) {
        guard folder(id) != nil else { return }
        folderPath.append(id)
    }

    func closeFolder() {
        _ = folderPath.popLast()
    }

    /// Leaves folders down to `level` of the breadcrumb (0 = the page).
    func closeFolders(toLevel level: Int) {
        guard level >= 0, level <= folderPath.count else { return }
        folderPath = Array(folderPath.prefix(level))
    }

    /// Shows a folder wherever it lives: switches to its page and opens every folder on the way.
    func reveal(folder id: UUID) {
        guard folder(id) != nil else { return }
        var chain = [id]
        var current = id
        var seen: Set<UUID> = [id]
        while let parent = parent(ofFolder: current) {
            switch parent.container {
            case .page(let i):
                if currentPageIndex != i { currentPageIndex = i }
                folderPath = chain.reversed()
                return
            case .folder(let up):
                guard !seen.contains(up) else { return }
                seen.insert(up)
                chain.append(up)
                current = up
            }
        }
    }

    /// Wraps an action confirmed later (an alert): it runs only if the same page or folder is showing
    /// and the same key is still at `pos`.
    func onlyIfUnchanged(at pos: KeyPosition, _ action: @escaping () -> Void) -> () -> Void {
        let container = currentContainer
        let keyID = key(at: pos)?.id
        return { [weak self] in
            guard let self = self, self.currentContainer == container, self.key(at: pos)?.id == keyID else { return }
            action()
        }
    }

    /// The page, then each open folder.
    var breadcrumb: [Crumb] {
        let page = profile.pages[currentPageIndex]
        let pageName = page.name.isEmpty ? String(format: L("Page %d"), currentPageIndex + 1) : page.name
        return [Crumb(id: nil, name: pageName)] + folderPath.compactMap { id in folder(id).map { Crumb(id: id, name: $0.name) } }
    }

    /// Where the key that opens a folder sits.
    func parent(ofFolder id: UUID) -> (container: KeyContainer, position: KeyPosition)? {
        for (container, keys) in allContainers {
            if let i = keys.firstIndex(where: { $0?.action == .folder(id) }) { return (container, KeyPosition(index: i)) }
        }
        return nil
    }

    /// Finds a key by its ID on any page or in any folder.
    func locate(keyID: UUID) -> (container: KeyContainer, position: KeyPosition, key: KeyConfig)? {
        for (container, keys) in allContainers {
            if let i = keys.firstIndex(where: { $0?.id == keyID }), let key = keys[i] { return (container, KeyPosition(index: i), key) }
        }
        return nil
    }

    /// For a key that opens a non-empty folder: how many keys deleting it would remove (sub-folders included).
    func folderDeletionCount(at pos: KeyPosition) -> Int? {
        guard case .folder(let id)? = key(at: pos)?.action else { return nil }
        let n = keyCount(inFolderTree: id, seen: [])
        return n > 0 ? n : nil
    }

    private func keyCount(inFolderTree id: UUID, seen: Set<UUID>) -> Int {
        guard !seen.contains(id), let f = folder(id) else { return 0 }
        var n = 0
        for key in f.keys.compactMap({ $0 }) {
            n += 1
            if case .folder(let sub) = key.action { n += keyCount(inFolderTree: sub, seen: seen.union([id])) }
        }
        return n
    }

    enum MoveResult: Equatable {
        case moved(KeyPosition)
        case noFreeSlot
        case notAllowed
    }

    /// Moves the key at `pos` (open page or folder) into a folder, keeping its ID and plugin context.
    func moveKey(from pos: KeyPosition, into folderID: UUID) -> MoveResult {
        guard folder(folderID) != nil else { return .notAllowed }
        if case .folder(let moving)? = key(at: pos)?.action, isFolder(folderID, inTreeOf: moving) { return .notAllowed }
        return move(from: pos, to: .folder(folderID))
    }

    /// Moves the key at `pos` up to a breadcrumb level (0 = the page).
    func moveKey(from pos: KeyPosition, toLevel level: Int) -> MoveResult {
        guard level >= 0, level < folderPath.count else { return .notAllowed }
        let target: KeyContainer = level == 0 ? .page(currentPageIndex) : .folder(folderPath[level - 1])
        return move(from: pos, to: target)
    }

    private func move(from pos: KeyPosition, to target: KeyContainer) -> MoveResult {
        let source = currentContainer
        guard target != source, !isBackSlot(pos), let key = keys(in: source)[pos.index],
              Self.allows(key.action, in: target) else { return .notAllowed }
        let targetKeys = keys(in: target)
        let skip: Int? = { if case .folder = target { return KeyConfig.backSlot.index }; return nil }()
        guard let free = targetKeys.indices.first(where: { $0 != skip && targetKeys[$0] == nil }) else { return .noFreeSlot }
        setKey(nil, at: pos.index, in: source)
        setKey(key, at: free, in: target)
        save()
        return .moved(KeyPosition(index: free))
    }

    /// True when `id` is `root` or one of its sub-folders.
    private func isFolder(_ id: UUID, inTreeOf root: UUID) -> Bool {
        var queue = [root], seen = Set<UUID>()
        while let next = queue.popLast() {
            if next == id { return true }
            guard !seen.contains(next), let f = folder(next) else { continue }
            seen.insert(next)
            queue += Self.folderIDs(in: f.keys)
        }
        return false
    }

    private func removeFolderTree(_ id: UUID) {
        var remove = Set<UUID>()
        var queue = [id]
        while let next = queue.popLast() {
            guard !remove.contains(next), let f = folder(next) else { continue }
            remove.insert(next)
            queue += Self.folderIDs(in: f.keys)
        }
        profile.folders.removeAll { remove.contains($0.id) }
    }

    /// Keeps only the open folders that still exist.
    private func trimFolderPath() {
        if let bad = folderPath.firstIndex(where: { folder($0) == nil }) { folderPath = Array(folderPath.prefix(bad)) }
    }

    /// Every page and folder with its keys.
    var allContainers: [(KeyContainer, [KeyConfig?])] {
        profile.pages.enumerated().map { (.page($0.offset), $0.element.keys) } + profile.folders.map { (.folder($0.id), $0.keys) }
    }

    func keys(in container: KeyContainer) -> [KeyConfig?] {
        switch container {
        case .page(let i): return profile.pages.indices.contains(i) ? profile.pages[i].keys : []
        case .folder(let id): return folder(id)?.keys ?? []
        }
    }

    private func setKeys(_ keys: [KeyConfig?], in container: KeyContainer) {
        switch container {
        case .page(let i): if profile.pages.indices.contains(i) { profile.pages[i].keys = keys }
        case .folder(let id): if let i = profile.folders.firstIndex(where: { $0.id == id }) { profile.folders[i].keys = keys }
        }
    }

    private func setKey(_ key: KeyConfig?, at index: Int, in container: KeyContainer) {
        var ks = keys(in: container)
        guard ks.indices.contains(index) else { return }
        ks[index] = key
        setKeys(ks, in: container)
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
        let removed = Self.folderIDs(in: profile.pages[index].keys)
        folderPath = []
        profile.pages.remove(at: index)
        removed.forEach(removeFolderTree)
        if currentPageIndex >= profile.pages.count { currentPageIndex = profile.pages.count - 1 }
        save()
    }

    func pageIndex(id: UUID) -> Int? { profile.pages.firstIndex { $0.id == id } }

    func goTo(pageID: UUID) {
        if let i = pageIndex(id: pageID) { folderPath = []; currentPageIndex = i }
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
        var container: KeyContainer
        var position: KeyPosition
        var ref: PluginActionRef
        var key: KeyConfig
    }

    func pluginAction(context: String) -> PluginActionLocation? {
        for (container, keys) in allContainers {
            for (i, key) in keys.enumerated() {
                if let key = key, case .plugin(let ref) = key.action, ref.context == context {
                    return PluginActionLocation(container: container, position: KeyPosition(index: i), ref: ref, key: key)
                }
            }
        }
        return nil
    }

    /// Every placed plugin action, on all pages and in all folders.
    var pluginActions: [PluginActionRef] {
        allContainers.flatMap { $0.1.compactMap { key -> PluginActionRef? in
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
        setKey(key, at: loc.position.index, in: loc.container)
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
