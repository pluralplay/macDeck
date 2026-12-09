import SwiftUI
import UniformTypeIdentifiers

/// Installed plugins, the plugin catalog, and ways to add plugins (file, drag-and-drop, Stream Dock import).
struct PluginsView: View {
    @ObservedObject var model: PluginsModel
    @ObservedObject var library: PluginLibrary
    @State private var tab = Tab.installed
    @State private var showImport = false
    @State private var dropTargeted = false

    enum Tab: Hashable { case installed, catalog }

    init(model: PluginsModel) {
        _model = ObservedObject(wrappedValue: model)
        _library = ObservedObject(wrappedValue: model.library)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("", selection: $tab) {
                    Text(L("My Plugins")).tag(Tab.installed)
                    Text(L("Catalog")).tag(Tab.catalog)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                Spacer()
                Button(L("Install from File…")) { model.chooseFiles() }
                Button(L("Import from Stream Dock…")) { showImport = true }
            }
            .padding(12)
            Divider()
            Group {
                switch tab {
                case .installed: InstalledPluginsList(model: model, library: library)
                case .catalog: CatalogList(model: model, library: library)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            StatusBar(model: model)
        }
        .frame(minWidth: 640, minHeight: 420)
        .overlay(dropOverlay)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted, perform: drop)
        .onAppear { model.refreshCatalog() }
        .sheet(isPresented: $showImport) {
            StreamDockImportView(model: model, library: library, isPresented: $showImport)
        }
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color.accentColor, lineWidth: 3)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
            .overlay(Text(L("Drop to install")).font(.title2).foregroundColor(.accentColor))
            .padding(6)
            .opacity(dropTargeted ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let url = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? item as? URL
                if let url = url { lock.lock(); urls.append(url); lock.unlock() }
            }
        }
        group.notify(queue: .main) { model.install(files: urls) }
        return true
    }
}

// MARK: - Installed

private struct InstalledPluginsList: View {
    @ObservedObject var model: PluginsModel
    @ObservedObject var library: PluginLibrary
    @State private var pendingUninstall: PluginManifest?

    var body: some View {
        if library.plugins.isEmpty {
            EmptyHint(symbol: "puzzlepiece.extension",
                      text: L("No plugins installed. Install one from the Catalog, import from Stream Dock, or drop a .streamDeckPlugin file here."))
        } else {
            List {
                ForEach(library.plugins, id: \.uuid) { plugin in
                    HStack(spacing: 12) {
                        PluginIcon(url: plugin.imageURL(plugin.icon), runtime: plugin.runtime.kind)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(plugin.localizedName(language: PluginsModel.language)).fontWeight(.semibold).lineLimit(1)
                                RuntimeBadge(kind: plugin.runtime.kind)
                            }
                            Text(details(plugin)).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button(L("Uninstall…")) { pendingUninstall = plugin }
                    }
                    .padding(.vertical, 4)
                }
            }
            .alert(String(format: L("Uninstall “%@”?"), pendingUninstall?.localizedName(language: PluginsModel.language) ?? ""),
                   isPresented: Binding(get: { pendingUninstall != nil }, set: { if !$0 { pendingUninstall = nil } }),
                   presenting: pendingUninstall) { plugin in
                Button(L("Uninstall"), role: .destructive) { model.uninstall(plugin) }
                Button(L("Cancel"), role: .cancel) {}
            } message: { _ in
                Text(L("The plugin will be moved to the Trash. Keys that use it will stop working."))
            }
        }
    }

    private func details(_ p: PluginManifest) -> String {
        var parts = [String(format: L("Version %@"), p.version)]
        if let author = p.author, !author.isEmpty { parts.append(author) }
        parts.append(p.uuid)
        return parts.joined(separator: " · ")
    }
}

// MARK: - Catalog

private struct CatalogList: View {
    @ObservedObject var model: PluginsModel
    @ObservedObject var library: PluginLibrary

    var body: some View {
        if let catalog = model.catalog {
            List {
                Section(footer: Text(String(format: L("Open-source plugins from github.com/%@ that run on a Mac."), catalog.repository))
                            .font(.caption).foregroundColor(.secondary)) {
                    ForEach(catalog.plugins) { entry in row(entry) }
                }
            }
        } else {
            EmptyHint(symbol: "exclamationmark.triangle", text: L("The plugin catalog is unavailable."))
        }
    }

    private func row(_ entry: PluginCatalog.Entry) -> some View {
        let installed = library.plugin(uuid: entry.uuid)
        return HStack(spacing: 12) {
            PluginIcon(url: installed.flatMap { $0.imageURL($0.icon) }, runtime: entry.runtime.kind)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.name).fontWeight(.semibold).lineLimit(1)
                    RuntimeBadge(kind: entry.runtime.kind)
                }
                Text(entry.description(language: PluginsModel.language))
                    .font(.caption).foregroundColor(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            CatalogAction(model: model, entry: entry, status: PluginCatalog.status(of: entry, installed: installed))
        }
        .padding(.vertical, 4)
    }
}

/// Fixed-size trailing control, so rows don't shift while an install progresses.
private struct CatalogAction: View {
    @ObservedObject var model: PluginsModel
    let entry: PluginCatalog.Entry
    let status: PluginCatalog.Status

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if let p = model.downloads[entry.uuid] {
                ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                    .progressViewStyle(.linear)
                    .frame(width: 140)
                Text(progressText(p)).font(.caption).foregroundColor(.secondary).monospacedDigit()
            } else {
                switch status {
                case .notInstalled:
                    Button(L("Install")) { model.install(entry) }
                    Text(String(format: L("Version %@"), entry.version)).font(.caption).foregroundColor(.secondary)
                case .installed:
                    Button(L("Reinstall")) { model.install(entry) }
                    Label(L("Installed"), systemImage: "checkmark.circle.fill").font(.caption).foregroundColor(.green)
                case .updateAvailable(let current):
                    Button(L("Update")) { model.install(entry) }
                    Text(String(format: L("Update available: %@ → %@"), current, entry.version))
                        .font(.caption).foregroundColor(.orange).lineLimit(1)
                }
            }
        }
        .frame(width: 190, height: 44, alignment: .trailing)
    }

    private func progressText(_ p: PluginsModel.Progress) -> String {
        if p.total == 0 { return L("Preparing…") }
        if p.done >= p.total { return L("Installing…") }
        return String(format: L("Downloading %d of %d"), p.done, p.total)
    }
}

// MARK: - Shared pieces

enum RuntimeKind { case html, node, native, unsupported }

extension PluginManifest.Runtime {
    var kind: RuntimeKind {
        switch self {
        case .html: return .html
        case .node: return .node
        case .native: return .native
        case .unsupported: return .unsupported
        }
    }
}

extension PluginCatalog.Runtime {
    var kind: RuntimeKind {
        switch self {
        case .html: return .html
        case .node: return .node
        case .native: return .native
        }
    }
}

struct RuntimeBadge: View {
    let kind: RuntimeKind

    var body: some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundColor(color)
    }

    private var title: String {
        switch kind {
        case .html: return "HTML"
        case .node: return "Node"
        case .native: return L("Native")
        case .unsupported: return L("Unsupported")
        }
    }

    private var color: Color {
        switch kind {
        case .html: return .blue
        case .node: return .green
        case .native: return .purple
        case .unsupported: return .gray
        }
    }
}

struct PluginIcon: View {
    let url: URL?
    let runtime: RuntimeKind
    var size: CGFloat = 32
    private static let cache = NSCache<NSURL, NSImage>()

    var body: some View {
        Group {
            if let image = image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: size * 0.5))
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(image == nil ? 0.12 : 0)))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var image: NSImage? {
        guard let url = url else { return nil }
        if let cached = Self.cache.object(forKey: url as NSURL) { return cached }
        guard let img = NSImage(contentsOf: url) else { return nil }
        Self.cache.setObject(img, forKey: url as NSURL)
        return img
    }
}

private struct EmptyHint: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundColor(.secondary)
            Text(text).foregroundColor(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Fixed-height line at the bottom: activity or the last result.
private struct StatusBar: View {
    @ObservedObject var model: PluginsModel

    var body: some View {
        HStack(spacing: 8) {
            if model.activeJobs > 0 {
                ProgressView().controlSize(.small)
                Text(L("Installing…")).foregroundColor(.secondary)
            } else if let m = model.message {
                Image(systemName: m.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundColor(m.isError ? .orange : .green)
                Text(m.text).lineLimit(2).truncationMode(.middle).help(m.text)
                    .textSelection(.enabled)
            } else {
                Text(L("Drop .streamDeckPlugin, .zip or .sdPlugin files here to install them."))
                    .foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.activeJobs == 0, model.message != nil {
                Button { model.message = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundColor(.secondary).help(L("Dismiss"))
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 44)
    }
}
