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

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    PageBar(store: store)
                    DeviceGridView(store: store, screens: screens, selected: $selected, onDropItem: place)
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
                    ActionPaletteView(library: host.library, onApply: applyToSelected, openPlugins: openPlugins)
                } else {
                    ActionPaletteView(library: PluginLibrary.empty, onApply: applyToSelected, openPlugins: openPlugins)
                }
            }
            .frame(width: 260)
        }
        .frame(minHeight: 700)
    }

    /// Replaces the key with a fresh one for the dropped action and selects it.
    private func place(_ item: PaletteItem, at pos: KeyPosition) {
        let library = pluginHost?.library ?? PluginLibrary.empty
        guard let config = ActionPalette.keyConfig(for: item, library: library, iconsDirectory: store.iconsDirectory) else { return }
        store.update(key: pos, config)
        selected = .key(pos)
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

    private func keyTile(_ pos: KeyPosition) -> some View {
        let img = KeyRenderer.image(for: store.key(at: pos), size: 85, iconsDirectory: store.iconsDirectory)
        return Image(nsImage: NSImage(cgImage: img, size: NSSize(width: tile, height: tile)))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected == .key(pos) ? Color.accentColor : Color.white.opacity(0.12),
                                                              lineWidth: selected == .key(pos) ? 3 : 1))
            .contentShape(Rectangle())
            .onTapGesture { selected = .key(pos) }
            .onDrag { NSItemProvider(object: "\(pos.index)" as NSString) }
            .onDrop(of: ["public.text"], isTargeted: nil) { providers in
                providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
                    guard let s = obj as? String else { return }
                    DispatchQueue.main.async {
                        if let item = PaletteItem(dragID: s) {
                            onDropItem(item, pos)
                        } else if let from = Int(s), (0..<KeyPosition.count).contains(from) {
                            store.swapKeys(KeyPosition(index: from), pos)
                            selected = .key(pos)
                        }
                    }
                }
                return true
            }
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
