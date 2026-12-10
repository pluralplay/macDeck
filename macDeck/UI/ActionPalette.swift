import Foundation

/// Something that can be dragged from the action list onto a key.
enum PaletteItem: Hashable {
    case builtIn(ActionKind)
    case media(MediaKey)
    case page(PageTarget)
    case plugin(pluginUUID: String, actionUUID: String)

    private static let prefix = "macdeck-action:"

    /// Text carried by the drag; key-to-key drags carry a bare index instead.
    var dragID: String {
        switch self {
        case .builtIn(let k): return Self.prefix + "builtin/" + k.rawValue
        case .media(let m): return Self.prefix + "media/" + m.rawValue
        case .page(.next): return Self.prefix + "page/next"
        case .page(.previous): return Self.prefix + "page/previous"
        case .page(.index(let i)): return Self.prefix + "page/\(i)"
        case .plugin(let p, let a): return Self.prefix + "plugin/" + p + "\n" + a
        }
    }

    init?(dragID: String) {
        guard dragID.hasPrefix(Self.prefix) else { return nil }
        let body = dragID.dropFirst(Self.prefix.count)
        guard let slash = body.firstIndex(of: "/") else { return nil }
        let kind = body[..<slash], rest = String(body[body.index(after: slash)...])
        switch kind {
        case "builtin": guard let k = ActionKind(rawValue: rest) else { return nil }; self = .builtIn(k)
        case "media": guard let m = MediaKey(rawValue: rest) else { return nil }; self = .media(m)
        case "page":
            if rest == "next" { self = .page(.next) } else if rest == "previous" { self = .page(.previous) }
            else if let i = Int(rest) { self = .page(.index(i)) } else { return nil }
        case "plugin":
            let parts = rest.split(separator: "\n", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            self = .plugin(pluginUUID: parts[0], actionUUID: parts[1])
        default: return nil
        }
    }
}

struct PaletteEntry: Identifiable, Equatable {
    var id: String { item.dragID }
    let item: PaletteItem
    let title: String
    let symbol: String?
    let image: URL?
    let tooltip: String?
}

struct PaletteGroup: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String?
    let image: URL?
    let entries: [PaletteEntry]
    var isPlugin: Bool { id.hasPrefix("plugin.") }
}

/// The editor's list of actions: built-ins first, then one group per installed plugin.
enum ActionPalette {
    static let keyBackground = RGBColor(r: 0.16, g: 0.16, b: 0.18)

    static func builtInSymbol(_ k: ActionKind) -> String {
        switch k {
        case .openApp: return "app.badge"
        case .openURL: return "link"
        case .shell: return "terminal"
        case .hotkey: return "command"
        case .text: return "text.cursor"
        case .media: return "playpause"
        case .page: return "rectangle.stack"
        case .plugin: return "puzzlepiece.extension"
        case .folder: return "folder.fill"
        case .multi: return "square.stack.3d.down.right.fill"
        case .none: return "square.dashed"
        }
    }

    static func mediaSymbol(_ m: MediaKey) -> String {
        switch m {
        case .playPause: return "playpause.fill"
        case .next: return "forward.fill"
        case .previous: return "backward.fill"
        case .volumeUp: return "speaker.wave.3.fill"
        case .volumeDown: return "speaker.wave.1.fill"
        case .mute: return "speaker.slash.fill"
        }
    }

    static func pageTitle(_ t: PageTarget) -> String {
        switch t {
        case .next: return L("Next Page")
        case .previous: return L("Previous Page")
        case .index(let i): return String(format: L("Page %d"), i + 1)
        }
    }

    static func pageSymbol(_ t: PageTarget) -> String {
        switch t {
        case .next: return "arrow.right.circle.fill"
        case .previous: return "arrow.left.circle.fill"
        case .index: return "number.circle.fill"
        }
    }

    /// `inFolder`: no next/previous page (they make no sense inside a folder).
    static func groups(plugins: [PluginManifest], inFolder: Bool = false, language: String = PluginLanguage.current) -> [PaletteGroup] {
        let pageTargets: [PageTarget] = inFolder ? [] : [.next, .previous]
        let system: [ActionKind] = [.openApp, .openURL, .shell, .hotkey, .text, .multi]
        var out = [
            PaletteGroup(id: "builtin.system", title: L("General"), symbol: "gearshape", image: nil,
                         entries: system.map { PaletteEntry(item: .builtIn($0), title: $0.title, symbol: builtInSymbol($0), image: nil, tooltip: nil) }),
            PaletteGroup(id: "builtin.media", title: L("Media"), symbol: "music.note", image: nil,
                         entries: MediaKey.allCases.map { PaletteEntry(item: .media($0), title: $0.title, symbol: mediaSymbol($0), image: nil, tooltip: nil) }),
            PaletteGroup(id: "builtin.pages", title: L("Pages"), symbol: "rectangle.stack", image: nil,
                         entries: pageTargets.map { PaletteEntry(item: .page($0), title: pageTitle($0), symbol: pageSymbol($0), image: nil, tooltip: nil) }
                            + [PaletteEntry(item: .builtIn(.folder), title: ActionKind.folder.title, symbol: builtInSymbol(.folder), image: nil, tooltip: nil)]),
        ]
        for (plugin, actions) in PluginActionMenu.pickable(plugins) {
            out.append(PaletteGroup(
                id: "plugin." + plugin.uuid, title: plugin.localizedName(language: language), symbol: nil,
                image: plugin.imageURL(plugin.categoryIcon ?? plugin.icon),
                entries: actions.map { a in
                    PaletteEntry(item: .plugin(pluginUUID: plugin.uuid, actionUUID: a.uuid),
                                 title: plugin.localizedActionName(a, language: language), symbol: nil,
                                 image: plugin.imageURL(a.icon ?? plugin.state(0, of: a)?.image),
                                 tooltip: plugin.localizedActionTooltip(a, language: language))
                }))
        }
        return out
    }

    /// Case-insensitive: a group whose name matches is kept whole, otherwise only matching actions.
    static func filter(_ groups: [PaletteGroup], query: String) -> [PaletteGroup] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return groups }
        func hit(_ s: String) -> Bool { s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return groups.compactMap { g in
            if hit(g.title) { return g }
            let entries = g.entries.filter { hit($0.title) }
            return entries.isEmpty ? nil : PaletteGroup(id: g.id, title: g.title, symbol: g.symbol, image: g.image, entries: entries)
        }
    }

    /// A key that opens folder `id`.
    static func folderKey(id: UUID, title: String = L("Folder")) -> KeyConfig {
        KeyConfig(title: title, symbol: builtInSymbol(.folder), background: keyBackground, action: .folder(id))
    }

    /// A fresh key for a dropped action; nil if the plugin or action is gone.
    /// `newFolder` creates the folder a dropped Folder action opens.
    static func keyConfig(for item: PaletteItem, library: PluginLibrary, iconsDirectory: URL,
                          newFolder: () -> UUID = { UUID() }) -> KeyConfig? {
        switch item {
        case .builtIn(.folder):
            return folderKey(id: newFolder())
        case .builtIn(.multi):
            return KeyConfig(title: ActionKind.multi.title, symbol: builtInSymbol(.multi), background: keyBackground, action: .multi([]))
        case .builtIn(let k):
            return KeyConfig(title: "", symbol: builtInSymbol(k), background: keyBackground, action: k.defaultAction)
        case .media(let m):
            return KeyConfig(title: m.title, symbol: mediaSymbol(m), background: keyBackground, action: .media(m))
        case .page(let t):
            return KeyConfig(title: pageTitle(t), symbol: pageSymbol(t), background: keyBackground, action: .page(t))
        case .plugin(let p, let a):
            guard let plugin = library.plugin(uuid: p), let action = plugin.action(uuid: a) else { return nil }
            return PluginActionMenu.keyConfig(from: KeyConfig(title: "", action: .none), plugin: plugin, action: action,
                                              iconsDirectory: iconsDirectory)
        }
    }
}
