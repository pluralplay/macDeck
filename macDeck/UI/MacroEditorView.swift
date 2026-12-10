import SwiftUI

/// Text for multi-action steps and which keys a step may press.
enum MacroStepSummary {
    static func describe(_ step: MacroStep, store: ProfileStore) -> (title: String, detail: String, missing: Bool) {
        switch step {
        case .key(let id):
            guard let loc = store.locate(keyID: id) else { return (L("Key deleted"), "", true) }
            let title = loc.key.title.isEmpty ? ActionKind(loc.key.action).title : loc.key.title
            return (title, location(of: loc.container, store: store), false)
        case .pause(let ms):
            return (String(format: L("Pause %d ms"), ms), "", false)
        case .action(let a):
            return (ActionKind(a).title, "", false)
        }
    }

    /// "Page › Folder › Sub-folder" for a page or folder.
    static func location(of container: KeyContainer, store: ProfileStore) -> String {
        var names: [String] = []
        var current = container
        var seen = Set<UUID>()
        while case .folder(let id) = current, !seen.contains(id) {
            seen.insert(id)
            names.insert(store.folder(id)?.name ?? "", at: 0)
            guard let parent = store.parent(ofFolder: id) else { break }
            current = parent.container
        }
        if case .page(let i) = current, store.profile.pages.indices.contains(i) {
            let page = store.profile.pages[i]
            names.insert(page.name.isEmpty ? String(format: L("Page %d"), i + 1) : page.name, at: 0)
        }
        return names.joined(separator: " › ")
    }

    /// A macro may press any key except multi-actions (no nesting), itself and the Back key.
    /// A macro inside a folder may not press next/previous page keys either.
    static func pickable(_ key: KeyConfig, editingKeyID: UUID, inFolder: Bool = false) -> Bool {
        if key.id == editingKeyID || key.id == KeyConfig.back.id { return false }
        if case .multi = key.action { return false }
        if inFolder, case .page(let t) = key.action, t == .next || t == .previous { return false }
        return true
    }
}

/// The steps of a multi-action key: reorder, delete, add keys, pauses and built-in actions.
struct MacroEditorView: View {
    @ObservedObject var store: ProfileStore
    @Binding var steps: [MacroStep]
    let editingKeyID: UUID
    @State private var picking = false

    private static let inlineKinds: [ActionKind] = ActionKind.builtIn.filter { $0 != .none }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if steps.isEmpty {
                Text(L("No steps yet: add keys to press, pauses and actions."))
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(Array(steps.indices), id: \.self) { i in
                if steps.indices.contains(i) { row(i) }
            }
            Menu(L("Add Step")) {
                Button(L("Press Key…")) { picking = true }
                Button(L("Pause")) { steps.append(.pause(milliseconds: MacroStep.defaultPause)) }
                Divider()
                ForEach(Self.inlineKinds) { k in Button(k.title) { steps.append(.action(k.defaultAction(inFolder: store.isInFolder))) } }
            }
            .fixedSize()
        }
        .sheet(isPresented: $picking) {
            MacroKeyPicker(store: store, editingKeyID: editingKeyID, inFolder: store.isInFolder,
                           onPick: { steps.append(.key($0)); picking = false },
                           onCancel: { picking = false })
        }
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        let step = steps[i]
        let info = MacroStepSummary.describe(step, store: store)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("\(i + 1).").monospacedDigit().foregroundColor(.secondary).frame(width: 22, alignment: .trailing)
                Image(systemName: symbol(step)).foregroundColor(info.missing ? .orange : .accentColor).frame(width: 18)
                switch step {
                case .pause(let ms):
                    Text(L("Pause"))
                    TextField("", value: Binding(get: { ms }, set: { set(i, .pause(milliseconds: MacroStep.clampedPause($0))) }),
                              formatter: NumberFormatter())
                        .frame(width: 70).textFieldStyle(.roundedBorder)
                    Text(L("ms")).foregroundColor(.secondary)
                default:
                    VStack(alignment: .leading, spacing: 1) {
                        Text(info.title).foregroundColor(info.missing ? .orange : .primary)
                        if !info.detail.isEmpty { Text(info.detail).font(.caption).foregroundColor(.secondary) }
                    }
                }
                Spacer()
                Button { move(i, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                Button { move(i, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(i == steps.count - 1)
                Button { steps.remove(at: i) } label: { Image(systemName: "trash") }
            }
            .buttonStyle(.borderless)
            if case .action(let a) = step {
                ActionFields(action: Binding(get: { a }, set: { set(i, .action($0)) }), onAppChosen: { set(i, .action(.openApp(path: $0))) }, inFolder: store.isInFolder)
                    .padding(.leading, 52)
            }
        }
        .padding(.vertical, 4)
    }

    private func symbol(_ step: MacroStep) -> String {
        switch step {
        case .key: return "hand.tap"
        case .pause: return "timer"
        case .action(let a): return ActionPalette.builtInSymbol(ActionKind(a))
        }
    }

    private func set(_ i: Int, _ step: MacroStep) {
        guard steps.indices.contains(i) else { return }
        steps[i] = step
    }

    private func move(_ i: Int, by delta: Int) {
        let j = i + delta
        guard steps.indices.contains(i), steps.indices.contains(j) else { return }
        steps.swapAt(i, j)
    }
}

/// Browses pages and folders without touching the device, to pick a key for a macro step.
private struct MacroKeyPicker: View {
    @ObservedObject var store: ProfileStore
    let editingKeyID: UUID
    let inFolder: Bool
    let onPick: (UUID) -> Void
    let onCancel: () -> Void
    @State private var pageIndex = 0
    @State private var path: [UUID] = []

    private var container: KeyContainer { path.last.map { .folder($0) } ?? .page(pageIndex) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Pick a key to press")).font(.headline)
            HStack {
                Picker(L("Page"), selection: Binding(get: { pageIndex }, set: { pageIndex = $0; path = [] })) {
                    ForEach(Array(store.profile.pages.enumerated()), id: \.offset) { i, page in
                        Text(page.name.isEmpty ? String(format: L("Page %d"), i + 1) : page.name).tag(i)
                    }
                }
                .fixedSize()
                if !path.isEmpty {
                    Button { path.removeLast() } label: { Label(L("Back"), systemImage: "chevron.left") }
                    Text(MacroStepSummary.location(of: container, store: store)).foregroundColor(.secondary)
                }
            }
            grid
            Text(L("Click a key to add it. Double-click a folder to look inside."))
                .font(.caption).foregroundColor(.secondary)
            HStack {
                Spacer()
                Button(L("Cancel"), action: onCancel).keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 520)
        .onAppear { pageIndex = store.currentPageIndex }
    }

    private var grid: some View {
        let keys = store.keys(in: container)
        return VStack(spacing: 8) {
            ForEach(0..<KeyPosition.rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(0..<KeyPosition.columns, id: \.self) { col in
                        let pos = KeyPosition(row: row, col: col)
                        let inFolderBack = !path.isEmpty && pos == KeyConfig.backSlot
                        let key = inFolderBack ? KeyConfig.back : (keys.indices.contains(pos.index) ? keys[pos.index] : nil)
                        tile(key, enabled: !inFolderBack && key.map { MacroStepSummary.pickable($0, editingKeyID: editingKeyID, inFolder: inFolder) } == true)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.1)))
    }

    private func tile(_ key: KeyConfig?, enabled: Bool) -> some View {
        let img = KeyRenderer.image(for: key, size: 85, iconsDirectory: store.iconsDirectory)
        return Image(nsImage: NSImage(cgImage: img, size: NSSize(width: 64, height: 64)))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .opacity(enabled || key == nil ? 1 : 0.35)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if case .folder(let id)? = key?.action { path.append(id) } }
            .onTapGesture { if enabled, let key = key { onPick(key.id) } }
    }
}
