import SwiftUI

/// Main editor: page bar, device grid, key inspector.
struct EditorView: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var device: DeviceManager
    let runAction: (ActionConfig) -> Void
    @State private var selected: KeyPosition? = KeyPosition(row: 0, col: 0)

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                PageBar(store: store)
                DeviceGridView(store: store, selected: $selected)
                Spacer(minLength: 0)
                Text(statusText).font(.footnote).foregroundColor(.secondary)
            }
            .padding(18)
            .frame(minWidth: 560)
            Divider()
            Group {
                if let pos = selected {
                    KeyInspectorView(store: store, position: pos, runAction: runAction)
                        .id("\(store.currentPage.id)-\(pos.index)")
                } else {
                    Text(L("Select a key")).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 320)
        }
        .frame(minHeight: 460)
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
            Button(L("Delete Page")) { confirmDelete = true }
                .disabled(store.profile.pages.count < 2)
                .alert(L("Delete this page?"), isPresented: $confirmDelete) {
                    Button(L("Delete"), role: .destructive) { store.removePage(at: store.currentPageIndex) }
                    Button(L("Cancel"), role: .cancel) {}
                }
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
    @Binding var selected: KeyPosition?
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
            VStack(spacing: 10) {
                ForEach(Array(DeckController.screenLines(store: store).enumerated()), id: \.offset) { _, lines in
                    Image(nsImage: NSImage(cgImage: KeyRenderer.screenImage(lines: lines, size: 80), size: NSSize(width: tile * 0.8, height: tile * 0.8)))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .frame(width: tile, height: tile)
                        .help(L("Display-only screen"))
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.1)))
    }

    private func keyTile(_ pos: KeyPosition) -> some View {
        let img = KeyRenderer.image(for: store.key(at: pos), size: 85, iconsDirectory: store.iconsDirectory)
        return Image(nsImage: NSImage(cgImage: img, size: NSSize(width: tile, height: tile)))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected == pos ? Color.accentColor : Color.white.opacity(0.12),
                                                              lineWidth: selected == pos ? 3 : 1))
            .contentShape(Rectangle())
            .onTapGesture { selected = pos }
            .onDrag { NSItemProvider(object: "\(pos.index)" as NSString) }
            .onDrop(of: ["public.text"], isTargeted: nil) { providers in
                providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
                    guard let s = obj as? String, let from = Int(s), (0..<KeyPosition.count).contains(from) else { return }
                    DispatchQueue.main.async {
                        store.swapKeys(KeyPosition(index: from), pos)
                        selected = pos
                    }
                }
                return true
            }
    }
}
