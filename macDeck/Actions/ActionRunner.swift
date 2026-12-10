import AppKit

/// Executes built-in actions. Failures are logged, never thrown.
final class ActionRunner {
    private let pageHandler: (PageTarget) -> Void
    /// Set by the plugin host; receives presses of plugin actions.
    var pluginHandler: ((PluginActionRef) -> Void)?

    init(pageHandler: @escaping (PageTarget) -> Void) {
        self.pageHandler = pageHandler
    }

    func run(_ action: ActionConfig) {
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
        case .folder, .multi:
            log("folders and multi-actions are not wired yet")
        }
    }

    private func log(_ message: String) { NSLog("macDeck action: %@", message) }
}
