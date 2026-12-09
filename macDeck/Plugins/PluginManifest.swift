import Foundation

/// Where plugins and their runtimes live.
enum PluginPaths {
    static var root: URL { ProfileStore.defaultDirectory }
    /// Installed plugins: `<root>/Plugins/<uuid>.sdPlugin/`.
    static var plugins: URL { root.appendingPathComponent("Plugins", isDirectory: true) }
    /// Downloaded runtimes, e.g. `<root>/Runtimes/node-v20.x/`.
    static var runtimes: URL { root.appendingPathComponent("Runtimes", isDirectory: true) }
}

/// A Stream Deck / Stream Dock plugin's `manifest.json`, parsed leniently.
struct PluginManifest: Equatable {
    enum Runtime: Equatable {
        case html(URL)
        case node(URL, version: String)
        case native(URL)
        case unsupported
    }

    struct State: Equatable {
        var image: String?
        var title: String?
        var showTitle: Bool
        var titleAlignment: String?
    }

    struct Action: Equatable, Identifiable {
        var uuid: String
        var name: String
        var icon: String?
        var tooltip: String?
        var propertyInspectorPath: String?
        var states: [State]
        var supportedInMultiActions: Bool
        var visibleInActionsList: Bool
        var userTitleEnabled: Bool
        /// Initial settings for a newly placed instance (Stream Dock `Settings`).
        var defaultSettings: JSONValue = .object([:])
        /// When true, the host doesn't toggle multi-state actions on key up.
        var disableAutomaticStates = false
        var controllers: [String] = []
        var id: String { uuid }
    }

    let folder: URL
    let uuid: String
    let name: String
    let version: String
    let author: String?
    let description: String?
    let icon: String?
    let category: String?
    let categoryIcon: String?
    let sdkVersion: Int
    let propertyInspectorPath: String?
    let platforms: [String]
    let runtime: Runtime
    let actions: [Action]
    /// `<lang>.json` tables keyed by language code ("en", "ru", "zh_CN"…).
    let localizations: [String: JSONValue]
    /// Bundle IDs from `ApplicationsToMonitor.mac`.
    var applicationsToMonitor: [String] = []
    /// `Software.MinimumVersion`: Stream Dock plugins say 2.x–3.x, Elgato ones 5.x–6.x.
    var minimumSoftwareVersion: String?

    var supportsMac: Bool { platforms.isEmpty || platforms.contains("mac") }

    enum LoadError: Error { case missingManifest, invalid(String) }

    static func load(from folder: URL) throws -> PluginManifest {
        let url = folder.appendingPathComponent("manifest.json")
        guard var data = try? Data(contentsOf: url) else { throw LoadError.missingManifest }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LoadError.invalid("manifest.json is not a JSON object")
        }
        let m = JSONValue(foundation: obj)

        let folderName = folder.lastPathComponent
        let fallbackUUID = folderName.hasSuffix(".sdPlugin") ? String(folderName.dropLast(".sdPlugin".count)) : folderName
        var platforms: [String] = []
        if case .array(let list)? = m["OS"] { platforms = list.compactMap { $0["Platform"]?.stringValue?.lowercased() } }

        let actions: [Action] = {
            guard case .array(let list)? = m["Actions"] else { return [] }
            return list.compactMap { a in
                guard let uuid = a["UUID"]?.stringValue else { return nil }
                let states: [State] = {
                    guard case .array(let ss)? = a["States"] else { return [] }
                    return ss.map { st in
                        State(image: st["Image"]?.stringValue, title: st["Title"]?.stringValue,
                              showTitle: bool(st["ShowTitle"]) ?? true, titleAlignment: st["TitleAlignment"]?.stringValue)
                    }
                }()
                var action = Action(uuid: uuid, name: a["Name"]?.stringValue ?? uuid, icon: a["Icon"]?.stringValue,
                                    tooltip: a["Tooltip"]?.stringValue, propertyInspectorPath: a["PropertyInspectorPath"]?.stringValue,
                                    states: states, supportedInMultiActions: bool(a["SupportedInMultiActions"]) ?? true,
                                    visibleInActionsList: bool(a["VisibleInActionsList"]) ?? true,
                                    userTitleEnabled: bool(a["UserTitleEnabled"]) ?? true)
                if case .object? = a["Settings"] { action.defaultSettings = a["Settings"]! }
                action.disableAutomaticStates = bool(a["DisableAutomaticStates"]) ?? false
                if case .array(let cs)? = a["Controllers"] { action.controllers = cs.compactMap(\.stringValue) }
                return action
            }
        }()

        var manifest = PluginManifest(
            folder: folder,
            uuid: m["UUID"]?.stringValue ?? fallbackUUID,
            name: m["Name"]?.stringValue ?? fallbackUUID,
            version: m["Version"]?.stringValue ?? "0",
            author: m["Author"]?.stringValue,
            description: m["Description"]?.stringValue,
            icon: m["Icon"]?.stringValue,
            category: m["Category"]?.stringValue,
            categoryIcon: m["CategoryIcon"]?.stringValue,
            sdkVersion: number(m["SDKVersion"]).map(Int.init) ?? 1,
            propertyInspectorPath: m["PropertyInspectorPath"]?.stringValue,
            platforms: platforms,
            runtime: resolveRuntime(m, folder: folder, platforms: platforms),
            actions: actions,
            localizations: loadLocalizations(folder))
        if case .array(let apps)? = m["ApplicationsToMonitor"]?["mac"] { manifest.applicationsToMonitor = apps.compactMap(\.stringValue) }
        manifest.minimumSoftwareVersion = m["Software"]?["MinimumVersion"]?.stringValue
            ?? number(m["Software"]?["MinimumVersion"]).map { String($0) }
        return manifest
    }

    private static func resolveRuntime(_ m: JSONValue, folder: URL, platforms: [String]) -> Runtime {
        guard platforms.isEmpty || platforms.contains("mac") else { return .unsupported }
        guard let path = m["CodePathMac"]?.stringValue ?? m["CodePath"]?.stringValue else { return .unsupported }
        let url = folder.appendingPathComponent(path)
        switch url.pathExtension.lowercased() {
        case "html", "htm": return .html(url)
        case "js", "mjs", "cjs":
            let v = m["Nodejs"]?["Version"]?.stringValue ?? number(m["Nodejs"]?["Version"]).flatMap { $0.isFinite && abs($0) < 1e6 ? String(Int($0)) : nil } ?? "20"
            return .node(url, version: v)
        case "exe", "dll", "bat", "cmd", "ps1": return .unsupported
        default: return .native(url)
        }
    }

    private static func loadLocalizations(_ folder: URL) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "json" && f.lastPathComponent != "manifest.json" {
            guard var data = try? Data(contentsOf: f) else { continue }
            if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                out[f.deletingPathExtension().lastPathComponent] = JSONValue(foundation: obj)
            }
        }
        return out
    }

    private static func bool(_ v: JSONValue?) -> Bool? { if case .bool(let b)? = v { return b } else { return nil } }
    private static func number(_ v: JSONValue?) -> Double? {
        switch v {
        case .number(let n)?: return n
        case .string(let s)?: return Double(s)
        default: return nil
        }
    }

    // MARK: - Localization

    /// Language codes to try, most specific first, always ending with English.
    private func languageChain(_ language: String) -> [String] {
        let base = String(language.prefix(2))
        return [language, language.replacingOccurrences(of: "-", with: "_"), base, "en"]
    }

    private func localized(_ key: String, in lookup: (JSONValue) -> JSONValue?, language: String) -> String? {
        for lang in languageChain(language) {
            if let table = localizations[lang], let s = lookup(table)?.stringValue, !s.isEmpty { return s }
        }
        return nil
    }

    func localizedName(language: String) -> String {
        localized("Name", in: { $0["Name"] ?? $0["Localization"]?["Name"] }, language: language) ?? name
    }

    func localizedActionName(_ action: Action, language: String) -> String {
        localized(action.uuid, in: { $0[action.uuid]?["Name"] }, language: language) ?? action.name
    }

    func localizedActionTooltip(_ action: Action, language: String) -> String? {
        localized(action.uuid, in: { $0[action.uuid]?["Tooltip"] }, language: language) ?? action.tooltip
    }

    // MARK: - Images

    /// Resolves a manifest image path (usually without extension) to a file on disk.
    func imageURL(_ path: String?) -> URL? {
        guard let path = path, !path.isEmpty else { return nil }
        let fm = FileManager.default
        let base = folder.appendingPathComponent(path)
        if !base.pathExtension.isEmpty, fm.fileExists(atPath: base.path) { return base }
        for suffix in ["@2x.png", ".png", "@2x.jpg", ".jpg", ".svg", ".gif", ".webp"] {
            let candidate = URL(fileURLWithPath: base.path + suffix)
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}
