import Foundation

struct RGBColor: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double

    static let black = RGBColor(r: 0, g: 0, b: 0)
    static let white = RGBColor(r: 1, g: 1, b: 1)
}

/// How a key looks: a full-bleed picture, or an icon with a title.
enum KeyStyle: String, Codable, CaseIterable {
    case picture
    case iconAndText
    /// The key's look and behaviour come from a plugin action.
    case plugin
}

struct KeyConfig: Codable, Equatable {
    /// Stable identity, so multi-action steps can refer to this key wherever it moves.
    var id: UUID
    var style: KeyStyle
    var title: String
    /// SF Symbol name (icon-and-text mode).
    var symbol: String?
    /// Small image inside the icons directory, e.g. an app icon (icon-and-text mode).
    var iconFile: String?
    /// Full-key image inside the icons directory (picture mode).
    var pictureFile: String?
    var background: RGBColor = .black
    var titleColor: RGBColor = .white
    var action: ActionConfig

    init(id: UUID = UUID(), style: KeyStyle = .iconAndText, title: String, symbol: String? = nil, iconFile: String? = nil,
         pictureFile: String? = nil, background: RGBColor = .black, titleColor: RGBColor = .white, action: ActionConfig) {
        self.id = id; self.style = style; self.title = title; self.symbol = symbol; self.iconFile = iconFile
        self.pictureFile = pictureFile; self.background = background; self.titleColor = titleColor; self.action = action
    }

    private enum CodingKeys: String, CodingKey {
        case id, style, title, symbol, iconFile, pictureFile, background, titleColor, action
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Profiles before 0.4 have no key IDs; a fresh one is saved with the next write.
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        iconFile = try c.decodeIfPresent(String.self, forKey: .iconFile)
        pictureFile = try c.decodeIfPresent(String.self, forKey: .pictureFile)
        background = try c.decodeIfPresent(RGBColor.self, forKey: .background) ?? .black
        titleColor = try c.decodeIfPresent(RGBColor.self, forKey: .titleColor) ?? .white
        action = try c.decode(ActionConfig.self, forKey: .action)
        if let s = try c.decodeIfPresent(KeyStyle.self, forKey: .style) {
            style = s
        } else if iconFile != nil && title.isEmpty {
            // Profiles before modes: an image without a title meant a full-key picture.
            style = .picture
            pictureFile = iconFile
            iconFile = nil
        } else {
            style = .iconAndText
        }
        // Plugin mode follows the action: plugin actions draw as plugins, anything else never does.
        if case .plugin = action { style = .plugin } else if style == .plugin { style = .iconAndText }
    }

    /// The key in another appearance mode. Entering plugin mode changes nothing else until a plugin
    /// action is picked; leaving it drops a plugin action (a plugin no longer placed anywhere stops).
    func switching(to newStyle: KeyStyle) -> KeyConfig {
        var c = self
        c.style = newStyle
        if newStyle != .plugin, case .plugin = action { c.action = .none }
        return c
    }
}

struct Page: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Always `KeyPosition.count` entries, indexed by `KeyPosition.index`.
    var keys: [KeyConfig?] = Array(repeating: nil, count: KeyPosition.count)
    /// Bundle IDs of apps that switch to this page when they become frontmost.
    var boundApps: [String] = []

    init(id: UUID = UUID(), name: String, keys: [KeyConfig?] = Array(repeating: nil, count: KeyPosition.count), boundApps: [String] = []) {
        self.id = id; self.name = name; self.keys = keys; self.boundApps = boundApps
    }

    private enum CodingKeys: String, CodingKey { case id, name, keys, boundApps }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        keys = try c.decode([KeyConfig?].self, forKey: .keys)
        boundApps = try c.decodeIfPresent([String].self, forKey: .boundApps) ?? []
    }
}

/// A set of keys opened by a `.folder` key. Slot (0,0) is the Back key: never stored, always nil here.
struct Folder: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Always `KeyPosition.count` entries, indexed by `KeyPosition.index`.
    var keys: [KeyConfig?] = Array(repeating: nil, count: KeyPosition.count)

    init(id: UUID = UUID(), name: String, keys: [KeyConfig?] = Array(repeating: nil, count: KeyPosition.count)) {
        self.id = id; self.name = name; self.keys = keys
    }
}

extension KeyConfig {
    /// The Back key shown in the top-left slot of every folder. Synthesized, never stored or edited.
    static let back = KeyConfig(id: UUID(uuidString: "00000000-0000-0000-0000-00000000BAC0")!,
                                title: L("Back"), symbol: "chevron.left", background: RGBColor(r: 0.16, g: 0.16, b: 0.18),
                                action: .none)
    /// Slot of the Back key inside folders.
    static let backSlot = KeyPosition(row: 0, col: 0)
}

/// What a display-only secondary screen shows.
enum ScreenWidget: Codable, Equatable {
    case none
    case time
    case date
    case page
    case currentApp
    case cpu
    case memory
    case text(String)
    case picture(file: String)
}

struct Profile: Codable, Equatable {
    static let currentVersion = 1

    static let defaultScreens: [ScreenWidget] = [.time, .date, .page]

    var version = Profile.currentVersion
    var pages: [Page]
    var brightness = 80
    /// One entry per secondary screen, top to bottom.
    var screens: [ScreenWidget] = Profile.defaultScreens
    /// Folders opened by `.folder` keys on pages or in other folders.
    var folders: [Folder] = []

    init(pages: [Page], brightness: Int = 80, screens: [ScreenWidget] = Profile.defaultScreens, folders: [Folder] = []) {
        self.pages = pages; self.brightness = brightness; self.screens = screens; self.folders = folders
    }

    private enum CodingKeys: String, CodingKey { case version, pages, brightness, screens, folders }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        pages = try c.decode([Page].self, forKey: .pages)
        brightness = try c.decodeIfPresent(Int.self, forKey: .brightness) ?? 80
        screens = try c.decodeIfPresent([ScreenWidget].self, forKey: .screens) ?? Profile.defaultScreens
        folders = try c.decodeIfPresent([Folder].self, forKey: .folders) ?? []
    }

    static func makeDefault() -> Profile {
        var page = Page(name: L("Main"))
        func set(_ row: Int, _ col: Int, _ key: KeyConfig) { page.keys[KeyPosition(row: row, col: col).index] = key }
        let gray = RGBColor(r: 0.16, g: 0.16, b: 0.18)
        set(0, 0, KeyConfig(title: "Finder", symbol: "folder.fill", background: RGBColor(r: 0.1, g: 0.4, b: 0.85),
                            action: .openApp(path: "/System/Library/CoreServices/Finder.app")))
        set(0, 1, KeyConfig(title: L("Terminal"), symbol: "terminal.fill", background: gray,
                            action: .openApp(path: "/System/Applications/Utilities/Terminal.app")))
        set(0, 4, KeyConfig(title: "macDeck", symbol: "globe", background: gray,
                            action: .openURL("https://github.com/pluralplay/macDeck")))
        set(1, 0, KeyConfig(title: L("Play/Pause"), symbol: "playpause.fill", background: gray, action: .media(.playPause)))
        set(1, 1, KeyConfig(title: L("Volume Down"), symbol: "speaker.wave.1.fill", background: gray, action: .media(.volumeDown)))
        set(1, 2, KeyConfig(title: L("Volume Up"), symbol: "speaker.wave.3.fill", background: gray, action: .media(.volumeUp)))
        set(1, 3, KeyConfig(title: L("Mute"), symbol: "speaker.slash.fill", background: gray, action: .media(.mute)))
        set(2, 4, KeyConfig(title: L("Next Page"), symbol: "arrow.right.circle.fill", background: RGBColor(r: 0.3, g: 0.3, b: 0.3),
                            action: .page(.next)))
        return Profile(pages: [page])
    }
}
