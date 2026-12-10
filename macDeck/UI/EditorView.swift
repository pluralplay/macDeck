import SwiftUI

/// What the editor's inspector shows: a key or a secondary screen.
enum EditorSelection: Hashable {
    case key(KeyPosition)
    case screen(Int)
}

/// Main editor: page bar, device grid, key or screen inspector.
struct EditorView: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var device: DeviceManager
    let screens: ScreenDataSource
    let runAction: (ActionConfig) -> Void
    var openPlugins: () -> Void = {}
    @Environment(\.pluginHost) private var pluginHost
    @State private var selected: EditorSelection? = .key(KeyPosition(row: 0, col: 0))
    @State private var pendingDelete: PendingFolderDelete?
    @State private var moveMessage: String?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    if store.isInFolder {
                        FolderBar(store: store, onMoveFailed: { moveMessage = $0 })
                    } else {
                        PageBar(store: store)
                    }
                    DeviceGridView(store: store, screens: screens, selected: $selected, onDropItem: place,
                                   onMoveFailed: { moveMessage = $0 })
                }
                .padding(18)
                Divider()
                Group {
                    switch selected {
                    case .key(let pos):
                        KeyInspectorView(store: store, position: pos, runAction: runAction)
                            .id("\(store.currentPage.id)-\(pos.index)")
                    case .screen(let i):
                        ScreenInspectorView(store: store, index: i)
                            .id("screen-\(i)")
                    case nil:
                        Text(L("Select a key")).foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                Text(statusText).font(.footnote).foregroundColor(.secondary)
                    .padding(.horizontal, 18).padding(.vertical, 8)
            }
            .frame(minWidth: 640)
            Divider()
            Group {
                if let host = pluginHost {
                    ActionPaletteView(library: host.library, onApply: applyToSelected, openPlugins: openPlugins, inFolder: store.isInFolder)
                } else {
                    ActionPaletteView(library: PluginLibrary.empty, onApply: applyToSelected, openPlugins: openPlugins, inFolder: store.isInFolder)
                }
            }
            .frame(width: 260)
        }
        .frame(minHeight: 700)
        .onAppear(perform: leaveBackSlot)
        .onChange(of: store.folderPath) { _ in leaveBackSlot() }
        .folderDeleteAlert($pendingDelete)
        .alert(moveMessage ?? "", isPresented: Binding(get: { moveMessage != nil }, set: { if !$0 { moveMessage = nil } })) {
            Button(L("OK"), role: .cancel) {}
        }
    }

    /// Never leave the inspector on the Back key.
    private func leaveBackSlot() {
        if case .key(let pos)? = selected, store.isBackSlot(pos) { selected = .key(KeyPosition(index: 1)) }
    }

    /// Replaces the key with a fresh one for the dropped action and selects it; asks first when that deletes a folder.
    private func place(_ item: PaletteItem, at pos: KeyPosition) {
        guard !store.isBackSlot(pos) else { return }
        let apply = {
            let library = pluginHost?.library ?? PluginLibrary.empty
            guard let config = ActionPalette.keyConfig(for: item, library: library, iconsDirectory: store.iconsDirectory,
                                                       newFolder: { store.createFolder(named: L("Folder")) }) else { return }
            store.update(key: pos, config)
            selected = .key(pos)
        }
        if let n = store.folderDeletionCount(at: pos) {
            pendingDelete = PendingFolderDelete(name: store.key(at: pos)?.title ?? "", count: n, perform: store.onlyIfUnchanged(at: pos, apply))
        } else {
            apply()
        }
    }

    private func applyToSelected(_ item: PaletteItem) {
        if case .key(let pos) = selected { place(item, at: pos) }
    }

    private var statusText: String {
        switch device.state {
        case .connected(let name): return String(format: L("Connected: %@"), name)
        case .disconnected: return L("Device not connected")
        case .blockedByVendorApp: return L("Stream Dock app is using the device")
        }
    }
}

private struct PageBar: View {
    @ObservedObject var store: ProfileStore
    @State private var confirmDelete = false
    @State private var showApps = false

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(store.profile.pages.enumerated()), id: \.element.id) { i, page in
                        Button(page.name.isEmpty ? String(format: L("Page %d"), i + 1) : page.name) { store.goTo(.index(i)) }
                            .buttonStyle(PageButtonStyle(selected: i == store.currentPageIndex))
                    }
                }
            }
            Button { store.addPage(); store.goTo(.index(store.profile.pages.count - 1)) } label: { Image(systemName: "plus") }
                .help(L("Add Page"))
        }
        HStack(spacing: 8) {
            TextField(L("Page name"), text: Binding(
                get: { store.currentPage.name },
                set: { store.renamePage(at: store.currentPageIndex, to: $0) }))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
                .id(store.currentPage.id)
            Button(appsTitle) { showApps = true }
                .help(L("Apps that switch to this page when they come to the front"))
                .popover(isPresented: $showApps, arrowEdge: .bottom) {
                    PageAppsView(store: store, pageID: store.currentPage.id)
                }
            Button(L("Delete Page")) { confirmDelete = true }
                .disabled(store.profile.pages.count < 2)
                .alert(L("Delete this page?"), isPresented: $confirmDelete) {
                    Button(L("Delete"), role: .destructive) { store.removePage(at: store.currentPageIndex) }
                    Button(L("Cancel"), role: .cancel) {}
                }
        }
    }

    private var appsTitle: String {
        let n = store.currentPage.boundApps.count
        return n == 0 ? L("Apps…") : String(format: L("Apps (%d)…"), n)
    }
}

/// While a folder is open: Back plus the path, each step clickable and a drop target for moving keys up.
private struct FolderBar: View {
    @ObservedObject var store: ProfileStore
    var onMoveFailed: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button { store.closeFolder() } label: { Label(L("Back"), systemImage: "chevron.left") }
            Divider().frame(height: 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let crumbs = store.breadcrumb
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { i, crumb in
                        if i > 0 { Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary) }
                        Button(crumb.name) { store.closeFolders(toLevel: i) }
                            .buttonStyle(PageButtonStyle(selected: i == crumbs.count - 1))
                            .onDrop(of: ["public.text"], isTargeted: nil) { providers in
                                guard i < crumbs.count - 1 else { return false }
                                providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
                                    guard let s = obj as? String, let from = Int(s), (0..<KeyPosition.count).contains(from) else { return }
                                    DispatchQueue.main.async {
                                        if store.moveKey(from: KeyPosition(index: from), toLevel: i) == .noFreeSlot {
                                            onMoveFailed(String(format: L("No free key in “%@”"), crumb.name))
                                        }
                                    }
                                }
                                return true
                            }
                    }
                }
            }
        }
        .help(L("Drag a key onto a step of the path to move it there"))
    }
}

/// A folder about to be deleted together with its keys.
struct PendingFolderDelete: Identifiable {
    let id = UUID()
    let name: String
    let count: Int
    let perform: () -> Void
}

extension View {
    /// Asks before deleting a non-empty folder.
    func folderDeleteAlert(_ pending: Binding<PendingFolderDelete?>) -> some View {
        alert(pending.wrappedValue.map { String(format: L("Delete folder “%@” and its %d keys?"), $0.name, $0.count) } ?? "",
              isPresented: Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } })) {
            Button(L("Delete"), role: .destructive) { pending.wrappedValue?.perform(); pending.wrappedValue = nil }
            Button(L("Cancel"), role: .cancel) { pending.wrappedValue = nil }
        }
    }
}

private struct PageButtonStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor : Color.secondary.opacity(0.15)))
            .foregroundColor(selected ? .white : .primary)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The 5×3 keys plus the three display-only screens, laid out like the hardware.
struct DeviceGridView: View {
    @ObservedObject var store: ProfileStore
    /// Not observed here: only the screen column redraws on clock and stats ticks.
    let screens: ScreenDataSource
    @Binding var selected: EditorSelection?
    var onDropItem: (PaletteItem, KeyPosition) -> Void = { _, _ in }
    var onMoveFailed: (String) -> Void = { _ in }
    private let tile: CGFloat = 76

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 10) {
                ForEach(0..<KeyPosition.rows, id: \.self) { row in
                    HStack(spacing: 10) {
                        ForEach(0..<KeyPosition.columns, id: \.self) { col in
                            keyTile(KeyPosition(row: row, col: col))
                        }
                    }
                }
            }
            ScreenColumn(store: store, screens: screens, selected: $selected, tile: tile)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.1)))
    }

    @ViewBuilder
    private func keyTile(_ pos: KeyPosition) -> some View {
        let img = KeyRenderer.image(for: store.key(at: pos), size: 85, iconsDirectory: store.iconsDirectory)
        let image = Image(nsImage: NSImage(cgImage: img, size: NSSize(width: tile, height: tile)))
            .clipShape(RoundedRectangle(cornerRadius: 9))
        if store.isBackSlot(pos) {
            // The Back key: shown as on the device, never selectable, dragged or replaced.
            image.opacity(0.45)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.12), lineWidth: 1))
                .help(L("The Back key can’t be changed."))
        } else {
            image
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected == .key(pos) ? Color.accentColor : Color.white.opacity(0.12),
                                                                  lineWidth: selected == .key(pos) ? 3 : 1))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { openFolder(at: pos) }
                .onTapGesture { selected = .key(pos) }
                .onDrag { NSItemProvider(object: "\(pos.index)" as NSString) }
                .onDrop(of: ["public.text"], isTargeted: nil) { providers in
                    providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
                        guard let s = obj as? String else { return }
                        DispatchQueue.main.async { dropped(s, on: pos) }
                    }
                    return true
                }
        }
    }

    private func openFolder(at pos: KeyPosition) {
        guard case .folder(let id)? = store.key(at: pos)?.action else { return }
        store.openFolder(id)
        selected = .key(KeyPosition(index: 1))
    }

    /// A palette action replaces the key; another key moves into a folder key, otherwise swaps places.
    private func dropped(_ payload: String, on pos: KeyPosition) {
        if let item = PaletteItem(dragID: payload) { return onDropItem(item, pos) }
        guard let from = Int(payload), (0..<KeyPosition.count).contains(from), from != pos.index else { return }
        if case .folder(let id)? = store.key(at: pos)?.action {
            switch store.moveKey(from: KeyPosition(index: from), into: id) {
            case .moved: selected = .key(pos)
            case .noFreeSlot: onMoveFailed(String(format: L("No free key in “%@”"), store.folder(id)?.name ?? ""))
            case .notAllowed: break
            }
            return
        }
        store.swapKeys(KeyPosition(index: from), pos)
        selected = .key(pos)
    }
}

/// Previews of the display-only screens, selectable to edit what they show.
private struct ScreenColumn: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var screens: ScreenDataSource
    @Binding var selected: EditorSelection?
    let tile: CGFloat

    var body: some View {
        let model = DeviceModel.streamDock293S
        VStack(spacing: 10) {
            ForEach(Array(screens.contents(screenCount: model.screenCount).enumerated()), id: \.offset) { i, content in
                screenTile(i, content, size: model.screenImageSize)
            }
        }
    }

    private func screenTile(_ index: Int, _ content: ScreenContent, size: Int) -> some View {
        let side = tile * 0.8
        let isSelected = selected == .screen(index)
        return Image(nsImage: NSImage(cgImage: KeyRenderer.screenImage(content, size: size), size: NSSize(width: side, height: side)))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSelected ? Color.accentColor : Color.white.opacity(0.12),
                                                              lineWidth: isSelected ? 3 : 1))
            .frame(width: tile, height: tile)
            .contentShape(Rectangle())
            .onTapGesture { selected = .screen(index) }
            .help(L("Display-only screen"))
    }
}
