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
}

struct KeyConfig: Codable, Equatable {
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

    init(style: KeyStyle = .iconAndText, title: String, symbol: String? = nil, iconFile: String? = nil,
         pictureFile: String? = nil, background: RGBColor = .black, titleColor: RGBColor = .white, action: ActionConfig) {
        self.style = style; self.title = title; self.symbol = symbol; self.iconFile = iconFile
        self.pictureFile = pictureFile; self.background = background; self.titleColor = titleColor; self.action = action
    }

    private enum CodingKeys: String, CodingKey {
        case style, title, symbol, iconFile, pictureFile, background, titleColor, action
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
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
    }
}

struct Page: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Always `KeyPosition.count` entries, indexed by `KeyPosition.index`.
    var keys: [KeyConfig?] = Array(repeating: nil, count: KeyPosition.count)
}

struct Profile: Codable, Equatable {
    static let currentVersion = 1

    var version = Profile.currentVersion
    var pages: [Page]
    var brightness = 80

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
