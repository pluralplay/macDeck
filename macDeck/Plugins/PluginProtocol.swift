import Foundation

/// Identifies one WebSocket connection to the plugin server.
typealias ConnectionID = Int

/// A message received from a plugin or a property inspector.
struct SDKMessage: Equatable {
    var event: String
    var context: String?
    var action: String?
    var device: String?
    /// Only set on registration messages.
    var uuid: String?
    var payload: JSONValue?

    static func decode(_ text: String) -> SDKMessage? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let json = JSONValue(foundation: obj)
        guard let event = json["event"]?.stringValue else { return nil }
        return SDKMessage(event: event, context: json["context"]?.stringValue, action: json["action"]?.stringValue,
                          device: json["device"]?.stringValue, uuid: json["uuid"]?.stringValue, payload: json["payload"])
    }
}

extension JSONValue {
    /// Compact JSON text.
    var jsonString: String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        guard let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) else { return "null" }
        return s
    }

    var intValue: Int? {
        switch self {
        case .number(let n): return n.isFinite && abs(n) < 1e15 ? Int(n) : nil
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    var isNull: Bool { self == .null }
}

/// Where an action sits, in Stream Deck terms (column 5 is the screens column).
struct SDKCoordinates: Equatable {
    var column: Int
    var row: Int

    init(column: Int, row: Int) { self.column = column; self.row = row }
    init(_ pos: KeyPosition) { self.init(column: pos.col, row: pos.row) }

    var json: JSONValue { .object(["column": .number(Double(column)), "row": .number(Double(row))]) }
}

/// The device as plugins see it: a 6×3 Stream Deck, like the vendor app reports the 293S.
struct SDKDevice: Equatable {
    var id: String
    var name: String
    var columns = 6
    var rows = 3
    var type = 0

    static let streamDock293S = SDKDevice(id: "macDeck-293S", name: "StreamDock[293S]")

    var infoJSON: JSONValue {
        .object(["name": .string(name), "type": .number(Double(type)),
                 "size": .object(["columns": .number(Double(columns)), "rows": .number(Double(rows))])])
    }
}

/// Builds the messages the host sends.
enum SDKOutgoing {
    private static func message(_ event: String, _ fields: [String: JSONValue]) -> String {
        var obj = fields
        obj["event"] = .string(event)
        return JSONValue.object(obj).jsonString
    }

    /// Payload shared by keyDown/keyUp/willAppear/willDisappear/didReceiveSettings.
    static func actionPayload(settings: JSONValue, coordinates: SDKCoordinates, state: Int, extra: [String: JSONValue] = [:]) -> JSONValue {
        var p: [String: JSONValue] = [
            "settings": settings.isNull ? .object([:]) : settings,
            "coordinates": coordinates.json,
            "state": .number(Double(state)),
            "isInMultiAction": .bool(false),
            "controller": .string("Keypad"),
        ]
        for (k, v) in extra { p[k] = v }
        return .object(p)
    }

    /// keyDown, keyUp, willAppear, willDisappear, didReceiveSettings.
    static func actionEvent(_ event: String, action: String, context: String, device: String,
                            settings: JSONValue, coordinates: SDKCoordinates, state: Int, extra: [String: JSONValue] = [:]) -> String {
        message(event, ["action": .string(action), "context": .string(context), "device": .string(device),
                        "payload": actionPayload(settings: settings, coordinates: coordinates, state: state, extra: extra)])
    }

    static func titleParametersDidChange(action: String, context: String, device: String, settings: JSONValue,
                                         coordinates: SDKCoordinates, state: Int, title: String,
                                         showTitle: Bool, titleAlignment: String) -> String {
        let params: JSONValue = .object([
            "fontFamily": .string(""), "fontSize": .number(12), "fontStyle": .string(""), "fontUnderline": .bool(false),
            "showTitle": .bool(showTitle), "titleAlignment": .string(titleAlignment), "titleColor": .string("#ffffff"),
        ])
        return actionEvent("titleParametersDidChange", action: action, context: context, device: device, settings: settings,
                           coordinates: coordinates, state: state, extra: ["title": .string(title), "titleParameters": params])
    }

    static func didReceiveGlobalSettings(_ settings: JSONValue) -> String {
        message("didReceiveGlobalSettings", ["payload": .object(["settings": settings.isNull ? .object([:]) : settings])])
    }

    static func deviceDidConnect(_ device: SDKDevice) -> String {
        message("deviceDidConnect", ["device": .string(device.id), "deviceInfo": device.infoJSON])
    }

    static func deviceDidDisconnect(_ device: SDKDevice) -> String {
        message("deviceDidDisconnect", ["device": .string(device.id)])
    }

    /// propertyInspectorDidAppear / propertyInspectorDidDisappear.
    static func propertyInspectorEvent(_ event: String, action: String, context: String, device: String) -> String {
        message(event, ["action": .string(action), "context": .string(context), "device": .string(device)])
    }

    static func sendToPlugin(action: String, context: String, payload: JSONValue) -> String {
        message("sendToPlugin", ["action": .string(action), "context": .string(context), "payload": payload])
    }

    static func sendToPropertyInspector(action: String, context: String, payload: JSONValue) -> String {
        message("sendToPropertyInspector", ["action": .string(action), "context": .string(context), "payload": payload])
    }

    /// applicationDidLaunch / applicationDidTerminate.
    static func applicationEvent(_ event: String, bundleID: String) -> String {
        message(event, ["payload": .object(["application": .string(bundleID)])])
    }

    static func systemDidWakeUp() -> String { message("systemDidWakeUp", [:]) }
}

/// The `-info` / `inInfo` JSON handed to plugins and property inspectors.
enum RegistrationInfo {
    static let appVersion = "3.10.200.0"

    static func make(manifest: PluginManifest, language: String, device: SDKDevice?) -> JSONValue {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let colors: [String: JSONValue] = [
            "buttonMouseOverBackgroundColor": .string("#464646FF"), "buttonPressedBackgroundColor": .string("#303030FF"),
            "buttonPressedBorderColor": .string("#646464FF"), "buttonPressedTextColor": .string("#969696FF"),
            "disabledColor": .string("#F7821B59"), "highlightColor": .string("#F7821BFF"), "mouseDownColor": .string("#CF6304FF"),
        ]
        var devices: [JSONValue] = []
        if let d = device, case .object(var info) = d.infoJSON {
            info["id"] = .string(d.id)
            devices.append(.object(info))
        }
        return .object([
            "application": .object([
                "font": .string(".AppleSystemUIFont"), "language": .string(language), "platform": .string("mac"),
                "platformVersion": .string("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"),
                "version": .string(applicationVersion(for: manifest)),
            ]),
            "colors": .object(colors),
            "devicePixelRatio": .number(1),
            "devices": .array(devices),
            "plugin": .object(["uuid": .string(manifest.uuid), "version": .string(manifest.version)]),
        ])
    }

    /// Elgato plugins check the app version against their own minimum; Stream Dock ones expect 3.x.
    static func applicationVersion(for manifest: PluginManifest) -> String {
        guard let min = manifest.minimumSoftwareVersion, compare(min, appVersion) == .orderedDescending else { return appVersion }
        return min
    }

    /// Numeric dotted-version comparison.
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// `actionInfo` for a property inspector.
    static func actionInfo(ref: PluginActionRef, coordinates: SDKCoordinates, device: SDKDevice) -> JSONValue {
        .object(["action": .string(ref.actionUUID), "context": .string(ref.context), "device": .string(device.id),
                 "payload": SDKOutgoing.actionPayload(settings: ref.settings, coordinates: coordinates, state: ref.state)])
    }
}

/// The language code plugins expect ("en", "ru", "zh_CN", …).
enum PluginLanguage {
    static var current: String { code(for: Locale.preferredLanguages.first ?? "en") }

    static func code(for identifier: String) -> String {
        let parts = identifier.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        guard let base = parts.first?.lowercased(), !base.isEmpty else { return "en" }
        if base == "zh" { return parts.contains { $0 == "Hant" || $0 == "TW" || $0 == "HK" } ? "zh_HK" : "zh_CN" }
        return base
    }
}

/// How plugins are launched.
enum PluginLaunch {
    /// Command-line arguments after the script / executable, as Stream Deck and Stream Dock pass them.
    static func arguments(port: UInt16, pluginUUID: String, info: String) -> [String] {
        ["-port", String(port), "-pluginUUID", pluginUUID, "-registerEvent", "registerPlugin", "-info", info]
    }

    /// Elgato plugins read `manifest.json` from the working directory; Stream Dock runs `node index.js` from the code folder.
    static func workingDirectory(manifest: PluginManifest, code: URL) -> URL {
        manifest.isElgatoStyle ? manifest.folder : code.deletingLastPathComponent()
    }

    /// `file` relative to `dir` when inside it (so the vendor-style `node index.js` works), else the absolute path.
    static func relativePath(_ file: URL, to dir: URL) -> String {
        let f = file.standardizedFileURL.path, d = dir.standardizedFileURL.path
        return f.hasPrefix(d + "/") ? String(f.dropFirst(d.count + 1)) : f
    }

    /// JavaScript that registers an HTML plugin or property inspector, whichever entry function the page defines.
    static func entryCall(port: UInt16, uuid: String, event: String, info: String, actionInfo: String?) -> String {
        var args = [uuid, event, info]
        if let a = actionInfo { args.append(a) }
        let literals = args.map(jsStringLiteral).joined(separator: ", ")
        return """
        (function() {
          var f = window.connectElgatoStreamDeckSocket || window.connectSocket || window.connectSDSocket || window.connectMiraBoxSDSocket;
          if (typeof f !== 'function') { return false; }
          f(\(port), \(literals));
          return true;
        })()
        """
    }

    static func jsStringLiteral(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s]), let arr = String(data: data, encoding: .utf8) else { return "\"\"" }
        // "[\"…\"]" → "\"…\""; also escape the JS-only line terminators.
        return String(arr.dropFirst().dropLast())
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}

extension PluginManifest {
    func action(uuid: String) -> Action? { actions.first { $0.uuid == uuid } }

    /// The file the runtime executes.
    var codeURL: URL? {
        switch runtime {
        case .html(let u), .native(let u): return u
        case .node(let u, _): return u
        case .unsupported: return nil
        }
    }

    /// Elgato Stream Deck plugin (as opposed to a Stream Dock one), judged by the app version it requires.
    var isElgatoStyle: Bool {
        guard let v = minimumSoftwareVersion else { return false }
        return RegistrationInfo.compare(v, "4") != .orderedAscending
    }

    func propertyInspectorURL(for action: Action) -> URL? {
        guard let path = action.propertyInspectorPath ?? propertyInspectorPath, !path.isEmpty else { return nil }
        let url = folder.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Manifest state (clamped to the defined ones).
    func state(_ index: Int, of action: Action) -> State? {
        guard !action.states.isEmpty else { return nil }
        return action.states[min(max(index, 0), action.states.count - 1)]
    }
}
