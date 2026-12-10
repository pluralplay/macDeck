import AppKit

/// Runs work later; multi-action pauses go through it so tests can control time.
protocol MacroScheduler {
    func after(milliseconds: Int, _ work: @escaping () -> Void)
}

struct MainQueueScheduler: MacroScheduler {
    func after(milliseconds: Int, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: work)
    }
}

/// Executes built-in actions. Failures are logged, never thrown.
final class ActionRunner {
    private let pageHandler: (PageTarget) -> Void
    private let folderHandler: (UUID) -> Void
    private let keyLookup: (UUID) -> KeyConfig?
    private let scheduler: MacroScheduler
    /// Multi-action keys currently running; a second press of the same key is ignored.
    private var runningMacros = Set<UUID>()
    /// Set by the plugin host; receives presses of plugin actions.
    var pluginHandler: ((PluginActionRef) -> Void)?

    init(pageHandler: @escaping (PageTarget) -> Void, folderHandler: @escaping (UUID) -> Void = { _ in },
         keyLookup: @escaping (UUID) -> KeyConfig? = { _ in nil }, scheduler: MacroScheduler = MainQueueScheduler()) {
        self.pageHandler = pageHandler
        self.folderHandler = folderHandler
        self.keyLookup = keyLookup
        self.scheduler = scheduler
    }

    /// `fromKey` is the pressed key's ID: it stops a macro from running twice at once or pressing itself.
    func run(_ action: ActionConfig, fromKey keyID: UUID? = nil) {
        switch action {
        case .none:
            break
        case .page(let target):
            pageHandler(target)
        case .openApp(let path):
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { return log("app not found: \(path)") }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                if let error = error { self.log("open app failed: \(error.localizedDescription)") }
            }
        case .openURL(let string):
            let trimmed = string.trimmingCharacters(in: .whitespaces)
            let url = trimmed.hasPrefix("/") || trimmed.hasPrefix("~")
                ? URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
                : URL(string: trimmed.contains("://") ? trimmed : "https://" + trimmed)
            guard let url = url else { return log("bad URL: \(string)") }
            NSWorkspace.shared.open(url)
        case .shell(let command):
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", command]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { log("shell failed: \(error.localizedDescription)") }
        case .hotkey(let hk):
            KeyboardEvents.post(hk)
        case .text(let text):
            KeyboardEvents.type(text)
        case .media(let key):
            KeyboardEvents.media(key)
        case .plugin(let ref):
            if let handler = pluginHandler { handler(ref) } else { log("plugin host not running: \(ref.actionUUID)") }
        case .folder(let id):
            folderHandler(id)
        case .multi(let steps):
            if let id = keyID {
                guard !runningMacros.contains(id) else { return }
                runningMacros.insert(id)
            }
            runSteps(steps[...], macroKey: keyID)
        }
    }

    private func runSteps(_ steps: ArraySlice<MacroStep>, macroKey: UUID?) {
        var rest = steps
        while let step = rest.popFirst() {
            switch step {
            case .pause(let ms):
                scheduler.after(milliseconds: MacroStep.clampedPause(ms)) { [weak self] in self?.runSteps(rest, macroKey: macroKey) }
                return
            case .action(let a):
                if a.isAllowedInlineStep { run(a) }
            case .key(let id):
                guard id != macroKey, let key = keyLookup(id) else { log("macro step: key \(id) not found"); continue }
                if case .multi = key.action { continue }
                run(key.action, fromKey: key.id)
            }
        }
        if let id = macroKey { runningMacros.remove(id) }
    }

    private func log(_ message: String) { NSLog("macDeck action: %@", message) }
}
