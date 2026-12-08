import Foundation

/// Everything a secondary screen's widget may show.
struct ScreenContext {
    var now: Date
    var locale: Locale
    var timeZone: TimeZone = .current
    var pageIndex: Int
    var pageCount: Int
    var pageName: String
    /// Percent, nil while unknown.
    var cpu: Double?
    var memory: Double?
    var frontmostAppPath: String?
    var iconsDirectory: URL
}

/// What to draw on a secondary screen; `KeyRenderer.screenImage(_:size:)` turns it into pixels.
enum ScreenContent: Equatable {
    case blank
    /// Lines of large text, each shrunk to fit (time, date).
    case lines([String])
    /// A large page counter with the page name below.
    case page(counter: String, name: String)
    /// A small label, a large value and a bar filled to `fraction` (0…1) when known.
    case gauge(label: String, value: String, fraction: Double?)
    /// Free text, wrapped and shrunk to fit.
    case text(String)
    /// An image file filling the whole screen.
    case picture(URL)
    /// The icon of the app at `path`, filling the screen.
    case appIcon(path: String)
}

enum ScreenWidgets {
    /// The locale the app's UI uses, so screens match the editor's language.
    static var appLocale: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en") }

    static func widget(at index: Int, in screens: [ScreenWidget]) -> ScreenWidget {
        screens.indices.contains(index) ? screens[index] : .none
    }

    static func content(_ widget: ScreenWidget, _ ctx: ScreenContext) -> ScreenContent {
        switch widget {
        case .none:
            return .blank
        case .time:
            return .lines([formatter(ctx, format: "HH:mm").string(from: ctx.now)])
        case .date:
            let weekday = formatter(ctx, template: "EEE").string(from: ctx.now)
            let capitalized = weekday.prefix(1).uppercased(with: ctx.locale) + weekday.dropFirst()
            return .lines([capitalized, formatter(ctx, template: "dMMM").string(from: ctx.now)])
        case .page:
            let n = ctx.pageIndex + 1
            return .page(counter: "\(n)/\(ctx.pageCount)",
                         name: ctx.pageName.isEmpty ? String(format: L("Page %d"), n) : ctx.pageName)
        case .currentApp:
            return ctx.frontmostAppPath.map { .appIcon(path: $0) } ?? .blank
        case .cpu:
            return gauge(L("CPU"), ctx.cpu)
        case .memory:
            return gauge(L("RAM"), ctx.memory)
        case .text(let s):
            return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .blank : .text(s)
        case .picture:
            return widget.pictureFile.map { .picture(ctx.iconsDirectory.appendingPathComponent($0)) } ?? .blank
        }
    }

    /// Whether any of the device's screens shows CPU or memory usage.
    static func needsStats(_ screens: [ScreenWidget], screenCount: Int = 3) -> Bool {
        screens.prefix(screenCount).contains { $0 == .cpu || $0 == .memory }
    }

    static func needsFrontmostApp(_ screens: [ScreenWidget], screenCount: Int = 3) -> Bool {
        screens.prefix(screenCount).contains(.currentApp)
    }

    private static func gauge(_ label: String, _ percent: Double?) -> ScreenContent {
        guard let p = percent else { return .gauge(label: label, value: "—", fraction: nil) }
        return .gauge(label: label, value: "\(Int(p.rounded()))%", fraction: min(max(p / 100, 0), 1))
    }

    private static func formatter(_ ctx: ScreenContext, format: String? = nil, template: String? = nil) -> DateFormatter {
        let f = DateFormatter()
        f.locale = ctx.locale
        f.timeZone = ctx.timeZone
        if let format = format { f.dateFormat = format }
        if let template = template { f.setLocalizedDateFormatFromTemplate(template) }
        return f
    }
}

extension ScreenWidget {
    /// The picture's file name, nil when none is chosen.
    var pictureFile: String? {
        if case .picture(let f) = self, !f.isEmpty { return f }
        return nil
    }

    var text: String? {
        if case .text(let s) = self { return s }
        return nil
    }
}

/// Widget kinds, for the screen inspector's picker.
enum ScreenWidgetKind: String, CaseIterable, Identifiable {
    case none, time, date, page, currentApp, cpu, memory, text, picture
    var id: String { rawValue }

    init(_ w: ScreenWidget) {
        switch w {
        case .none: self = .none
        case .time: self = .time
        case .date: self = .date
        case .page: self = .page
        case .currentApp: self = .currentApp
        case .cpu: self = .cpu
        case .memory: self = .memory
        case .text: self = .text
        case .picture: self = .picture
        }
    }

    var title: String {
        switch self {
        case .none: return L("Nothing")
        case .time: return L("Time")
        case .date: return L("Date")
        case .page: return L("Page")
        case .currentApp: return L("Current App")
        case .cpu: return L("CPU Load")
        case .memory: return L("Memory Usage")
        case .text: return L("Text")
        case .picture: return L("Picture")
        }
    }

    var defaultWidget: ScreenWidget {
        switch self {
        case .none: return .none
        case .time: return .time
        case .date: return .date
        case .page: return .page
        case .currentApp: return .currentApp
        case .cpu: return .cpu
        case .memory: return .memory
        case .text: return .text("")
        case .picture: return .picture(file: "")
        }
    }
}
