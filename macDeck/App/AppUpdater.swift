import Foundation
import Combine
import Sparkle

/// Where each build looks for updates: one appcast per architecture, attached to the latest release.
enum UpdateFeed {
    static let base = URL(string: "https://github.com/pluralplay/macDeck/releases/latest/download/")!

    static func url(arch: String) -> URL {
        base.appendingPathComponent(arch == "arm64" ? "appcast-apple-silicon.xml" : "appcast-intel.xml")
    }

    static var buildArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    static var current: URL { url(arch: buildArch) }
}

/// Sparkle, with its settings exposed for the Settings window.
final class AppUpdater: NSObject, ObservableObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController!
    var updater: SPUUpdater { controller.updater }
    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    private var bag = Set<AnyCancellable>()

    init(startingUpdater: Bool) {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: startingUpdater, updaterDelegate: self, userDriverDelegate: nil)
        updater.publisher(for: \.canCheckForUpdates).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheck = $0 }.store(in: &bag)
        updater.publisher(for: \.lastUpdateCheckDate).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.lastCheck = $0 }.store(in: &bag)
    }

    var automaticallyChecks: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloads: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { objectWillChange.send(); updater.automaticallyDownloadsUpdates = newValue }
    }

    func checkNow() { controller.checkForUpdates(nil) }

    func feedURLString(for updater: SPUUpdater) -> String? { UpdateFeed.current.absoluteString }
}
