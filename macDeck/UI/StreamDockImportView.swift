import SwiftUI

/// Sheet listing the vendor app's plugins with checkboxes; importing copies them into macDeck.
struct StreamDockImportView: View {
    @ObservedObject var model: PluginsModel
    @ObservedObject var library: PluginLibrary
    @Binding var isPresented: Bool
    @State private var candidates: [StreamDockImport.Candidate] = []
    @State private var selected: Set<String> = []
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Import from Stream Dock")).font(.headline)
                Text(L("Plugins are copied; the Stream Dock app keeps its own."))
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(16)
            Divider()
            Group {
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if candidates.isEmpty {
                    Text(L("No Stream Dock plugins found."))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(candidates) { c in row(c) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Button(allSelected ? L("Select None") : L("Select All")) {
                    selected = allSelected ? [] : Set(compatible.map(\.id))
                }
                .disabled(compatible.isEmpty)
                .frame(minWidth: 110, alignment: .leading)
                Spacer()
                Button(L("Cancel")) { isPresented = false }.keyboardShortcut(.cancelAction)
                Button(L("Import All")) { finish(compatible) }.disabled(compatible.isEmpty)
                Button(L("Import Selected")) { finish(compatible.filter { selected.contains($0.id) }) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 560, height: 460)
        .onAppear(perform: load)
    }

    private var compatible: [StreamDockImport.Candidate] { candidates.filter(\.isCompatible) }
    private var allSelected: Bool { !compatible.isEmpty && selected.count == compatible.count }

    private func row(_ c: StreamDockImport.Candidate) -> some View {
        let m = c.manifest
        return Toggle(isOn: Binding(
            get: { selected.contains(c.id) },
            set: { on in if on { selected.insert(c.id) } else { selected.remove(c.id) } })) {
            HStack(spacing: 10) {
                PluginIcon(url: m.imageURL(m.icon), runtime: m.runtime.kind, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(m.localizedName(language: PluginsModel.language)).lineLimit(1)
                        RuntimeBadge(kind: c.isCompatible ? m.runtime.kind : .unsupported)
                    }
                    Text(note(c)).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(!c.isCompatible)
        .padding(.vertical, 2)
    }

    private func note(_ c: StreamDockImport.Candidate) -> String {
        let m = c.manifest
        var parts = [String(format: L("Version %@"), m.version)]
        if !c.isCompatible { parts.append(L("Not supported on Mac")) }
        else if let installed = library.plugin(uuid: m.uuid) {
            parts.append(String(format: L("Installed: %@"), installed.version))
        }
        return parts.joined(separator: " · ")
    }

    private func load() {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = StreamDockImport.candidates()
            DispatchQueue.main.async {
                candidates = found
                // Preselect what isn't in macDeck yet.
                selected = Set(found.filter { $0.isCompatible && library.plugin(uuid: $0.manifest.uuid) == nil }.map(\.id))
                loaded = true
            }
        }
    }

    private func finish(_ list: [StreamDockImport.Candidate]) {
        isPresented = false
        model.importFromStreamDock(list)
    }
}
