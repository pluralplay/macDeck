import SwiftUI
import WebKit

private struct PluginHostKey: EnvironmentKey {
    static let defaultValue: PluginHost? = nil
}

extension EnvironmentValues {
    /// The running plugin host; nil in previews and tests.
    var pluginHost: PluginHost? {
        get { self[PluginHostKey.self] }
        set { self[PluginHostKey.self] = newValue }
    }
}

/// "Plugin Actions" menu: plugin → action, localized, honoring `VisibleInActionsList`.
struct PluginActionMenu: View {
    @ObservedObject var library: PluginLibrary
    let onPick: (PluginManifest, PluginManifest.Action) -> Void

    /// Actions that fit a key: listed, and either no controllers declared or "Keypad" among them (not knob/touch-only).
    static func fitsKey(_ a: PluginManifest.Action) -> Bool {
        a.visibleInActionsList && (a.controllers.isEmpty || a.controllers.contains { $0.caseInsensitiveCompare("Keypad") == .orderedSame })
    }

    static func pickable(_ plugins: [PluginManifest]) -> [(PluginManifest, [PluginManifest.Action])] {
        plugins.filter { $0.supportsMac && $0.runtime != .unsupported }
            .map { ($0, $0.actions.filter(fitsKey)) }
            .filter { !$0.1.isEmpty }
            .sorted { $0.0.localizedName(language: PluginLanguage.current).localizedCaseInsensitiveCompare($1.0.localizedName(language: PluginLanguage.current)) == .orderedAscending }
    }

    var body: some View {
        let lang = PluginLanguage.current
        let groups = Self.pickable(library.plugins)
        Menu(L("Choose Plugin Action…")) {
            ForEach(groups, id: \.0.uuid) { plugin, actions in
                Menu(plugin.localizedName(language: lang)) {
                    ForEach(actions) { action in
                        Button(plugin.localizedActionName(action, language: lang)) { onPick(plugin, action) }
                    }
                }
            }
        }
        .disabled(groups.isEmpty)
        .help(groups.isEmpty ? L("No plugins installed") : L("Assign an action from an installed plugin"))
    }

    /// A key config for a freshly picked plugin action; the manifest image is kept as a fallback icon.
    static func keyConfig(from current: KeyConfig, plugin: PluginManifest, action: PluginManifest.Action, iconsDirectory: URL) -> KeyConfig {
        var c = current
        c.action = .plugin(PluginActionRef(pluginUUID: plugin.uuid, actionUUID: action.uuid, context: UUID().uuidString,
                                           settings: action.defaultSettings, state: 0))
        c.style = .plugin
        c.title = ""
        c.symbol = nil
        c.iconFile = nil
        if let src = plugin.imageURL(plugin.state(0, of: action)?.image ?? action.icon ?? plugin.icon),
           ["png", "jpg", "jpeg", "gif"].contains(src.pathExtension.lowercased()) {
            let name = UUID().uuidString + "." + src.pathExtension.lowercased()
            if (try? FileManager.default.copyItem(at: src, to: iconsDirectory.appendingPathComponent(name))) != nil { c.iconFile = name }
        }
        return c
    }
}

/// Name, status and Property Inspector of the selected key's plugin action.
struct PluginActionPanel: View {
    @ObservedObject var host: PluginHost
    let ref: PluginActionRef

    var body: some View {
        let lang = PluginLanguage.current
        let plugin = host.library.plugin(uuid: ref.pluginUUID)
        let action = plugin?.action(uuid: ref.actionUUID)
        VStack(alignment: .leading, spacing: 8) {
            if let plugin = plugin, let action = action {
                Text("\(plugin.localizedName(language: lang)) › \(plugin.localizedActionName(action, language: lang))")
                    .font(.callout.weight(.medium))
                status
                if let tip = plugin.localizedActionTooltip(action, language: lang), !tip.isEmpty {
                    Text(tip).font(.caption).foregroundColor(.secondary)
                }
                if let url = plugin.propertyInspectorURL(for: action) {
                    PropertyInspectorView(host: host, context: ref.context, page: url, folder: plugin.folder)
                        .id(ref.context)
                }
            } else {
                Text(L("Plugin not installed")).foregroundColor(.secondary)
                Text(ref.pluginUUID).font(.caption).foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch host.statuses[ref.pluginUUID] {
        case .running?:
            Label(L("Running"), systemImage: "circle.fill").font(.caption).foregroundColor(.green)
        case .starting(let text)?:
            Label(text ?? L("Starting…"), systemImage: "hourglass").font(.caption).foregroundColor(.secondary)
        case .failed(let reason)?:
            Label(String(format: L("Failed: %@"), reason), systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundColor(.orange).lineLimit(3)
        case nil:
            Label(L("Not running"), systemImage: "circle").font(.caption).foregroundColor(.secondary)
        }
    }
}

/// A plugin's Property Inspector page, connected to the host as `registerPropertyInspector`, sized to its content.
struct PropertyInspectorView: View {
    let host: PluginHost
    let context: String
    let page: URL
    let folder: URL
    @State private var height: CGFloat = 220

    var body: some View {
        InspectorWebView(host: host, context: context, page: page, folder: folder, height: $height)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// The web view behind `PropertyInspectorView`.
struct InspectorWebView: NSViewRepresentable {
    let host: PluginHost
    let context: String
    let page: URL
    let folder: URL
    @Binding var height: CGFloat

    func makeCoordinator() -> PropertyInspectorController {
        PropertyInspectorController(host: host, context: context, page: page, folder: folder)
    }

    func makeNSView(context ctx: Context) -> WKWebView {
        let binding = $height
        ctx.coordinator.onHeight = { h in binding.wrappedValue = min(max(h, 80), 1500) }
        return ctx.coordinator.load()
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    static func dismantleNSView(_ nsView: WKWebView, coordinator: PropertyInspectorController) {
        coordinator.close()
    }
}

/// Loads an inspector page, registers it with the host and reports its content height.
final class PropertyInspectorController: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate {
    static let heightHandler = "macdeckHeight"

    let host: PluginHost
    let context: String
    let page: URL
    let folder: URL
    var onHeight: ((CGFloat) -> Void)?
    private var webView: WKWebView?
    private var log: FileHandle?

    init(host: PluginHost, context: String, page: URL, folder: URL) {
        self.host = host
        self.context = context
        self.page = page
        self.folder = folder
    }

    func load() -> WKWebView {
        let config = PluginWebView.configuration(logHandler: self)
        config.userContentController.add(WeakScriptHandler(self), name: Self.heightHandler)
        let js = """
        (function() {
          var report = function() {
            var h = Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0);
            window.webkit.messageHandlers.\(Self.heightHandler).postMessage(h);
          };
          new ResizeObserver(report).observe(document.documentElement);
          window.addEventListener('load', report);
          report();
        })();
        """
        config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 284, height: 220), configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        webView = wv
        if let uuid = host.library.plugin(uuid: host.store.pluginAction(context: context)?.ref.pluginUUID ?? "")?.uuid {
            log = PluginLogs.open(uuid)
        }
        host.propertyInspectorDidAppear(context: context)
        wv.loadFileURL(page, allowingReadAccessTo: folder)
        return wv
    }

    func close() {
        guard let wv = webView else { return }
        webView = nil
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.configuration.userContentController.removeScriptMessageHandler(forName: Self.heightHandler)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: PluginWebView.logHandlerName)
        wv.stopLoading()
        host.propertyInspectorDidDisappear(context: context)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        connect(webView, attempt: 0)
    }

    private func connect(_ wv: WKWebView, attempt: Int) {
        guard wv === webView, let js = host.inspectorEntryCall(context: context) else { return }
        wv.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self, wv === self.webView, (result as? Bool) != true, attempt < 30 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.connect(wv, attempt: attempt + 1) }
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == Self.heightHandler, let h = message.body as? Double {
            DispatchQueue.main.async { self.onHeight?(CGFloat(h)) }
        } else if let s = message.body as? String {
            PluginLogs.write("inspector \(s)", to: log)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Links clicked in an inspector open in the browser.
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url, url.scheme != "file" {
            NSWorkspace.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, url.scheme != "file" { NSWorkspace.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L("OK"))
        alert.addButton(withTitle: L("Cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
}
