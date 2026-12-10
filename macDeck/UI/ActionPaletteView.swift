import SwiftUI

/// The editor's right-hand list: built-in actions and every installed plugin's actions, ready to drag onto a key.
struct ActionPaletteView: View {
    @ObservedObject var library: PluginLibrary
    /// Double-click: put the action on the selected key.
    let onApply: (PaletteItem) -> Void
    let openPlugins: () -> Void
    var inFolder = false
    @State private var query = ""
    @State private var collapsed: Set<String> = []

    var body: some View {
        let groups = ActionPalette.filter(ActionPalette.groups(plugins: library.plugins, inFolder: inFolder), query: query)
        VStack(spacing: 0) {
            TextField(L("Search actions"), text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups) { group in
                        header(group)
                        if !collapsed.contains(group.id) || !query.isEmpty {
                            ForEach(group.entries) { row($0) }
                        }
                    }
                    if groups.isEmpty {
                        Text(L("Nothing found")).foregroundColor(.secondary).padding(12)
                    }
                }
                .padding(.vertical, 6)
            }
            Divider()
            Button { openPlugins() } label: {
                Label(L("More Plugins…"), systemImage: "puzzlepiece.extension")
                    .frame(maxWidth: .infinity)
            }
            .padding(10)
        }
    }

    private func header(_ g: PaletteGroup) -> some View {
        Button {
            if collapsed.contains(g.id) { collapsed.remove(g.id) } else { collapsed.insert(g.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: collapsed.contains(g.id) && query.isEmpty ? "chevron.right" : "chevron.down")
                    .font(.caption2.weight(.bold)).foregroundColor(.secondary).frame(width: 10)
                icon(symbol: g.symbol, image: g.image, size: 16)
                Text(g.title).font(.callout.weight(.semibold)).lineLimit(1)
                if g.isPlugin { PluginBadge() }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private func row(_ e: PaletteEntry) -> some View {
        HStack(spacing: 8) {
            icon(symbol: e.symbol, image: e.image, size: 22)
            Text(e.title).lineLimit(1)
            Spacer()
        }
        .padding(.leading, 26)
        .padding(.trailing, 10)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .help(e.tooltip ?? L("Drag onto a key, or double-click to put it on the selected key"))
        .onTapGesture(count: 2) { onApply(e.item) }
        .onDrag { NSItemProvider(object: e.item.dragID as NSString) }
    }

    @ViewBuilder
    private func icon(symbol: String?, image: URL?, size: CGFloat) -> some View {
        if let url = image, let img = NSImage(contentsOf: url) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            Image(systemName: symbol ?? "puzzlepiece.extension")
                .font(.system(size: size * 0.7))
                .foregroundColor(.accentColor)
                .frame(width: size, height: size)
        }
    }
}

/// Small "Plugin" tag next to a plugin's name.
struct PluginBadge: View {
    var body: some View {
        Text(L("Plugin"))
            .font(.caption2.weight(.semibold))
            .foregroundColor(.accentColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
            .fixedSize()
    }
}
