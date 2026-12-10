import SwiftUI
import UniformTypeIdentifiers

/// Kinds of built-in actions, for the picker.
enum ActionKind: String, CaseIterable, Identifiable {
    case none, openApp, openURL, shell, hotkey, text, media, page, plugin, folder, multi
    /// Kinds offered in the built-in action picker.
    static let builtIn: [ActionKind] = [.none, .openApp, .openURL, .shell, .hotkey, .text, .media, .page]
    /// Kinds a key's action picker offers: built-ins plus folders and multi-actions.
    static let keyKinds: [ActionKind] = builtIn + [.folder, .multi]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return L("No Action")
        case .openApp: return L("Open App")
        case .openURL: return L("Open Link or File")
        case .shell: return L("Shell Command")
        case .hotkey: return L("Hotkey")
        case .text: return L("Type Text")
        case .media: return L("Media Key")
        case .page: return L("Switch Page")
        case .plugin: return L("Plugin Action")
        case .folder: return L("Folder")
        case .multi: return L("Multi-action")
        }
    }

    init(_ a: ActionConfig) {
        switch a {
        case .none: self = .none
        case .openApp: self = .openApp
        case .openURL: self = .openURL
        case .shell: self = .shell
        case .hotkey: self = .hotkey
        case .text: self = .text
        case .media: self = .media
        case .page: self = .page
        case .plugin: self = .plugin
        case .folder: self = .folder
        case .multi: self = .multi
        }
    }

    /// Inside a folder "Switch Page" starts as "Go to Page 1": next/previous aren't allowed there.
    func defaultAction(inFolder: Bool) -> ActionConfig {
        inFolder && self == .page ? .page(.index(0)) : defaultAction
    }

    var defaultAction: ActionConfig {
        switch self {
        case .none: return .none
        case .openApp: return .openApp(path: "")
        case .openURL: return .openURL("")
        case .shell: return .shell("")
        case .hotkey: return .hotkey(Hotkey(keyCode: 49, modifiers: NSEvent.ModifierFlags.command.rawValue))
        case .text: return .text("")
        case .media: return .media(.playPause)
        case .page: return .page(.next)
        case .plugin: return .none
        case .folder: return .none
        case .multi: return .multi([])
        }
    }
}

struct KeyInspectorView: View {
    @ObservedObject var store: ProfileStore
    let position: KeyPosition
    let runAction: (ActionConfig) -> Void
    @Environment(\.pluginHost) private var pluginHost
    @State private var pendingDelete: PendingFolderDelete?

    private var config: Binding<KeyConfig> {
        Binding(get: { store.key(at: position) ?? KeyConfig(title: "", action: .none) },
                set: { store.update(key: position, $0) })
    }

    private var isPlugin: Bool { config.wrappedValue.action.isPlugin }

    /// Runs `change` now, or after confirming when it would delete a non-empty folder.
    private func guardFolder(_ change: @escaping () -> Void) {
        if let n = store.folderDeletionCount(at: position) {
            pendingDelete = PendingFolderDelete(name: config.wrappedValue.title, count: n, perform: store.onlyIfUnchanged(at: position, change))
        } else {
            change()
        }
    }

    var body: some View {
        if store.isBackSlot(position) {
            Text(L("The Back key can’t be changed.")).foregroundColor(.secondary).padding(18)
        } else {
            editor.folderDeleteAlert($pendingDelete)
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(String(format: L("Key %d"), position.index + 1)).font(.headline)
                    Spacer()
                    Button(L("Test Action")) { runAction(config.wrappedValue.action) }
                        .disabled(config.wrappedValue.action == .none)
                    Button(L("Clear Key"), role: .destructive) { guardFolder { store.update(key: position, nil) } }
                        .disabled(store.key(at: position) == nil)
                }
                HStack(alignment: .top, spacing: 20) {
                    inspectorSection(L("Appearance")) {
                        KeyAppearanceEditor(store: store, position: position)
                    }
                    .frame(width: 280)
                    Divider()
                    inspectorSection(isPlugin ? L("Plugin Settings") : L("Action")) {
                        if isPlugin { pluginSettings } else { builtInAction }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(18)
        }
    }

    @ViewBuilder private var builtInAction: some View {
        Picker(L("Action"), selection: Binding(
            get: { ActionKind(config.wrappedValue.action) },
            set: { k in if k != ActionKind(config.wrappedValue.action) { guardFolder { setKind(k) } } })) {
            ForEach(ActionKind.keyKinds) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        switch config.wrappedValue.action {
        case .folder(let id):
            folderFields(id)
        case .multi:
            MacroEditorView(store: store, steps: Binding(
                get: { if case .multi(let s) = config.wrappedValue.action { return s } else { return [] } },
                set: { config.wrappedValue.action = .multi($0) }), editingKeyID: config.wrappedValue.id)
        default:
            ActionFields(action: config.action, onAppChosen: appChosen, inFolder: store.isInFolder)
        }
    }

    /// Switches the key to another kind of action; a folder gets a new empty folder.
    private func setKind(_ k: ActionKind) {
        var c = config.wrappedValue
        if k == .folder {
            c.action = .folder(store.createFolder(named: c.title.isEmpty ? L("Folder") : c.title))
            if c.title.isEmpty { c.title = L("Folder") }
            if c.symbol == nil && c.iconFile == nil { c.symbol = ActionPalette.builtInSymbol(.folder) }
        } else {
            c.action = k.defaultAction(inFolder: store.isInFolder)
        }
        config.wrappedValue = c
    }

    @ViewBuilder private func folderFields(_ id: UUID) -> some View {
        let count = store.folder(id)?.keys.compactMap { $0 }.count ?? 0
        Text(String(format: L("%d keys inside. Double-click the key to open it."), count))
            .font(.caption).foregroundColor(.secondary)
        Button(L("Open Folder")) { store.openFolder(id) }
    }

    @ViewBuilder private var pluginSettings: some View {
        if let host = pluginHost, case .plugin(let ref) = config.wrappedValue.action {
            PluginActionPanel(host: host, ref: ref)
        } else {
            Text(L("Plugins are not available.")).foregroundColor(.secondary)
        }
    }

    /// Uses the app's own icon and name unless the key already has a custom image or title.
    private func appChosen(_ path: String) {
        var c = config.wrappedValue
        c.action = .openApp(path: path)
        if c.style == .iconAndText, c.iconFile == nil, let file = AppIconExporter.export(appPath: path, to: store.iconsDirectory) {
            c.iconFile = file
            c.symbol = nil
        }
        if c.title.isEmpty { c.title = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "") }
        config.wrappedValue = c
    }
}

@ViewBuilder
private func inspectorSection<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.subheadline).foregroundColor(.secondary)
        content()
    }
}

/// The appearance mode switch (Picture / Text and Icon / Plugin) and that mode's fields.
struct KeyAppearanceEditor: View {
    @ObservedObject var store: ProfileStore
    let position: KeyPosition

    private var config: Binding<KeyConfig> {
        Binding(get: { store.key(at: position) ?? KeyConfig(title: "", action: .none) },
                set: { store.update(key: position, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if config.wrappedValue.action.isPlugin {
                pluginFields
            } else {
                Picker(L("Appearance"), selection: Binding(
                    get: { config.wrappedValue.style },
                    set: { config.wrappedValue = config.wrappedValue.switching(to: $0) })) {
                    Text(L("Picture")).tag(KeyStyle.picture)
                    Text(L("Text and Icon")).tag(KeyStyle.iconAndText)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                // Both layouts are always laid out so the block keeps one height when switching.
                ZStack(alignment: .topLeading) {
                    pictureFields.modeVisible(config.wrappedValue.style == .picture)
                    iconFields.modeVisible(config.wrappedValue.style == .iconAndText)
                }
            }
        }
    }

    private var pictureFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(L("Choose Image…")) { if let f = importImage() { config.wrappedValue.pictureFile = f } }
                if config.wrappedValue.pictureFile != nil {
                    Button(L("Remove Image")) { config.wrappedValue.pictureFile = nil }
                }
            }
            Text(L("The image fills the whole key.")).font(.caption).foregroundColor(.secondary)
            ColorSwatch(title: L("Background"), color: config.background)
        }
    }

    private var iconFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("Title"), text: config.title).textFieldStyle(.roundedBorder)
            SymbolPicker(symbol: Binding(
                get: { config.wrappedValue.symbol },
                set: { config.wrappedValue.symbol = $0; if $0 != nil { config.wrappedValue.iconFile = nil } }))
            if let file = config.wrappedValue.iconFile {
                HStack {
                    if let img = NSImage(contentsOf: store.iconsDirectory.appendingPathComponent(file)) {
                        Image(nsImage: img).resizable().frame(width: 20, height: 20)
                    }
                    Text(L("App icon"))
                    Spacer()
                    Button(L("Remove")) { config.wrappedValue.iconFile = nil }
                }
            }
            ColorSwatch(title: L("Background"), color: config.background)
            ColorSwatch(title: L("Text and symbol"), color: config.titleColor)
        }
    }

    private var pluginFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("The plugin draws the picture and the title.")).font(.caption).foregroundColor(.secondary)
            ColorSwatch(title: L("Background"), color: config.background)
            ColorSwatch(title: L("Title"), color: config.titleColor)
        }
    }

    /// Copies a user-picked image into the icons directory; returns its file name.
    private func importImage() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let name = UUID().uuidString + "." + (url.pathExtension.isEmpty ? "png" : url.pathExtension)
        do {
            try FileManager.default.copyItem(at: url, to: store.iconsDirectory.appendingPathComponent(name))
            return name
        } catch {
            NSLog("macDeck: cannot copy image: %@", error.localizedDescription)
            return nil
        }
    }
}

private extension View {
    /// Keeps the view's size in layout but hides it and disables interaction when not visible.
    func modeVisible(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0).allowsHitTesting(visible).accessibilityHidden(!visible)
    }
}

/// Editors for the selected action's parameters.
struct ActionFields: View {
    @Binding var action: ActionConfig
    let onAppChosen: (String) -> Void
    /// The key lives in a folder: no next/previous page.
    var inFolder = false

    var body: some View {
        switch action {
        case .none:
            EmptyView()
        case .openApp(let path):
            HStack {
                Text(path.isEmpty ? L("No app chosen") : FileManager.default.displayName(atPath: path))
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(L("Choose App…")) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.application]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    if panel.runModal() == .OK, let url = panel.url { onAppChosen(url.path) }
                }
            }
        case .openURL(let s):
            TextField(L("https://… or /path/to/file"), text: Binding(get: { s }, set: { action = .openURL($0) }))
                .textFieldStyle(.roundedBorder)
        case .shell(let s):
            TextEditor(text: Binding(get: { s }, set: { action = .shell($0) }))
                .font(.system(.body, design: .monospaced)).frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            Text(L("Runs with /bin/zsh -lc")).font(.caption).foregroundColor(.secondary)
        case .hotkey(let hk):
            HotkeyRecorder(hotkey: Binding(get: { hk }, set: { action = .hotkey($0) }))
            accessibilityNote
        case .text(let s):
            TextEditor(text: Binding(get: { s }, set: { action = .text($0) }))
                .frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            accessibilityNote
        case .media(let key):
            Picker(L("Media Key"), selection: Binding(get: { key }, set: { action = .media($0) })) {
                ForEach(MediaKey.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden()
            accessibilityNote
        case .page(let target):
            PageTargetFields(target: Binding(get: { target }, set: { action = .page($0) }), allowsNextPrevious: !inFolder)
        case .plugin, .folder, .multi:
            EmptyView()
        }
    }

    private var accessibilityNote: some View {
        Text(L("Needs Accessibility permission (Settings → Privacy & Security)."))
            .font(.caption).foregroundColor(.secondary)
    }
}

private struct PageTargetFields: View {
    @Binding var target: PageTarget
    var allowsNextPrevious = true

    private enum Kind: Hashable { case next, previous, index }

    var body: some View {
        let kind: Kind = { switch target { case .next: return .next; case .previous: return .previous; case .index: return .index } }()
        Picker(L("Page"), selection: Binding(get: { kind }, set: { k in
            switch k { case .next: target = .next; case .previous: target = .previous; case .index: target = .index(0) }
        })) {
            if allowsNextPrevious {
                Text(L("Next Page")).tag(Kind.next)
                Text(L("Previous Page")).tag(Kind.previous)
            }
            Text(L("Go to Page")).tag(Kind.index)
        }.labelsHidden()
        if case .index(let i) = target {
            Stepper(String(format: L("Page %d"), i + 1), value: Binding(get: { i + 1 }, set: { target = .index(max(0, $0 - 1)) }), in: 1...99)
        }
    }
}
