import SwiftUI
import UniformTypeIdentifiers

/// Right-hand panel for a selected secondary screen: what it shows.
struct ScreenInspectorView: View {
    @ObservedObject var store: ProfileStore
    let index: Int

    private var widget: ScreenWidget { ScreenWidgets.widget(at: index, in: store.profile.screens) }
    private var kind: ScreenWidgetKind { ScreenWidgetKind(widget) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(String(format: L("Screen %d"), index + 1)).font(.headline)
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Shows")).font(.subheadline).foregroundColor(.secondary)
                    Picker(L("Shows"), selection: Binding(
                        get: { kind },
                        set: { k in if k != kind { store.setScreen(index, k.defaultWidget) } })) {
                        ForEach(ScreenWidgetKind.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    // Every kind's fields are always laid out so the panel keeps one height when switching.
                    ZStack(alignment: .topLeading) {
                        ForEach(ScreenWidgetKind.allCases) { k in
                            fields(for: k).modeVisible(k == kind)
                        }
                    }
                }
                Text(L("Screens only show information; pressing them does nothing."))
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
        }
    }

    @ViewBuilder
    private func fields(for k: ScreenWidgetKind) -> some View {
        switch k {
        case .text:
            VStack(alignment: .leading, spacing: 8) {
                TextField(L("Text"), text: Binding(
                    get: { widget.text ?? "" },
                    set: { if kind == .text { store.setScreen(index, .text($0)) } }))
                    .textFieldStyle(.roundedBorder)
                caption(L("Long text is wrapped and shrunk to fit."))
            }
        case .picture:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button(L("Choose Image…")) { if let f = importImage() { store.setScreen(index, .picture(file: f)) } }
                    if widget.pictureFile != nil {
                        Button(L("Remove Image")) { store.setScreen(index, .picture(file: "")) }
                    }
                }
                caption(L("The image fills the whole screen."))
            }
        default:
            caption(description(k))
        }
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func description(_ k: ScreenWidgetKind) -> String {
        switch k {
        case .none: return L("The screen stays dark.")
        case .time: return L("Hours and minutes, 24-hour clock.")
        case .date: return L("Weekday, day and month.")
        case .page: return L("Number and name of the current page.")
        case .currentApp: return L("Icon of the app in front.")
        case .cpu: return L("Total processor load, updated every 2 seconds.")
        case .memory: return L("Share of memory in use, updated every 2 seconds.")
        case .text, .picture: return ""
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
