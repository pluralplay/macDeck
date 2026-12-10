import AppKit
import Combine

/// Decides page switches for pages bound to apps. Works with page IDs, so deleting or
/// reordering pages never sends the user to the wrong page.
struct AutoPageSwitcher {
    /// Bundle ID of macDeck itself; its activation (opening the editor) is ignored.
    let ownBundleID: String?
    /// The page to go back to when an unbound app becomes frontmost; non-nil while auto-switched.
    private(set) var returnPageID: UUID?

    init(ownBundleID: String?) { self.ownBundleID = ownBundleID }

    /// Returns the page to switch to, or nil to stay.
    mutating func appActivated(_ bundleID: String?, pages: [Page], currentPageID: UUID) -> UUID? {
        if let bundleID = bundleID, bundleID == ownBundleID { return nil }
        if let bundleID = bundleID, let target = pages.first(where: { $0.boundApps.contains(bundleID) }) {
            guard target.id != currentPageID else { return nil }
            if returnPageID == nil { returnPageID = currentPageID }
            return target.id
        }
        guard let back = returnPageID else { return nil }
        returnPageID = nil
        guard back != currentPageID, pages.contains(where: { $0.id == back }) else { return nil }
        return back
    }

    /// The user picked a page: stay there.
    mutating func userChangedPage() { returnPageID = nil }
}

/// Feeds app activations to `AutoPageSwitcher` and applies its decisions to the store.
final class AutoPageController {
    private let store: ProfileStore
    private var switcher: AutoPageSwitcher
    private var applying = false
    private var bag = Set<AnyCancellable>()
    private var observer: NSObjectProtocol?

    init(store: ProfileStore, ownBundleID: String? = Bundle.main.bundleIdentifier, observeWorkspace: Bool = true) {
        self.store = store
        switcher = AutoPageSwitcher(ownBundleID: ownBundleID)
        // Any page change not made here (page bar, page keys, deleting a page) is the user's choice.
        store.$currentPageIndex.dropFirst().removeDuplicates()
            .sink { [weak self] _ in
                guard let self = self, !self.applying else { return }
                self.switcher.userChangedPage()
            }
            .store(in: &bag)
        if observeWorkspace {
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.appActivated(app?.bundleIdentifier)
            }
        }
    }

    deinit {
        if let o = observer { NSWorkspace.shared.notificationCenter.removeObserver(o) }
    }

    func appActivated(_ bundleID: String?) {
        guard let target = switcher.appActivated(bundleID, pages: store.profile.pages, currentPageID: store.currentPageID)
        else { return }
        applying = true
        store.goTo(pageID: target)
        applying = false
    }
}
