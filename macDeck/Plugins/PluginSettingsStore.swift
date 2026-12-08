import Foundation

/// Global settings per plugin: `<root>/PluginSettings/<uuid>.json`.
final class GlobalSettingsStore {
    let directory: URL
    private var cache: [String: JSONValue] = [:]

    static var defaultDirectory: URL { PluginPaths.root.appendingPathComponent("PluginSettings", isDirectory: true) }

    init(directory: URL = GlobalSettingsStore.defaultDirectory) {
        self.directory = directory
    }

    private func url(_ pluginUUID: String) -> URL {
        let safe = pluginUUID.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return directory.appendingPathComponent(safe + ".json")
    }

    func settings(for pluginUUID: String) -> JSONValue {
        if let v = cache[pluginUUID] { return v }
        var value: JSONValue = .object([:])
        if let data = try? Data(contentsOf: url(pluginUUID)), let v = try? JSONDecoder().decode(JSONValue.self, from: data) {
            value = v
        }
        cache[pluginUUID] = value
        return value
    }

    func set(_ value: JSONValue, for pluginUUID: String) {
        cache[pluginUUID] = value
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(value.jsonString.utf8).write(to: url(pluginUUID), options: .atomic)
        } catch {
            NSLog("macDeck: cannot save global settings for %@: %@", pluginUUID, error.localizedDescription)
        }
    }
}
