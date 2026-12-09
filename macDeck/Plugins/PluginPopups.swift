import AppKit
import WebKit

/// `window.open` from plugin pages: the plugin's own pages open as macDeck windows that keep
/// `window.opener` (setup and sign-in dialogs rely on it); web links go to the browser.
final class PluginPopups: NSObject, WKUIDelegate, WKNavigationDelegate, NSWindowDelegate {
    struct Popup {
        let window: NSWindow
        let webView: WKWebView
    }

    private let folder: URL
    private let openExternal: (URL) -> Void
    private(set) var windows: [Popup] = []

    init(folder: URL, openExternal: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.folder = folder.standardizedFileURL.resolvingSymlinksInPath()
        self.openExternal = openExternal
    }

    /// A file inside the plugin folder (or about:blank, which pages fill in themselves).
    func isPluginPage(_ url: URL?) -> Bool {
        guard let url = url else { return true }
        if url.absoluteString == "about:blank" || url.absoluteString.isEmpty { return true }
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path == folder.path || path.hasPrefix(folder.path + "/")
    }

    static func isWeb(_ url: URL?) -> Bool {
        ["http", "https", "mailto"].contains(url?.scheme?.lowercased() ?? "")
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let url = navigationAction.request.url
        if Self.isWeb(url) { openExternal(url!); return nil }
        guard isPluginPage(url) else { return nil }
        let width = windowFeatures.width.map { CGFloat(truncating: $0) } ?? 800
        let height = windowFeatures.height.map { CGFloat(truncating: $0) } ?? 550
        let size = NSSize(width: min(max(width, 200), 1600), height: min(max(height, 150), 1200))
        let wv = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        wv.uiDelegate = self
        wv.navigationDelegate = self
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = wv
        window.delegate = self
        window.title = webView.title ?? ""
        if let parent = webView.window {
            let p = parent.frame
            window.setFrameOrigin(NSPoint(x: p.midX - window.frame.width / 2, y: p.midY - window.frame.height / 2))
        } else {
            window.center()
        }
        windows.append(Popup(window: window, webView: wv))
        window.makeKeyAndOrderFront(nil)
        return wv
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let p = windows.first(where: { $0.webView === webView }) else { return }
        p.window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, let i = windows.firstIndex(where: { $0.window === w }) else { return }
        let p = windows.remove(at: i)
        p.webView.uiDelegate = nil
        p.webView.navigationDelegate = nil
        p.webView.stopLoading()
    }

    /// Popups stay inside the plugin; links out go to the browser.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        if isPluginPage(url) || navigationAction.targetFrame?.isMainFrame == false && !Self.isWeb(url) {
            return decisionHandler(.allow)
        }
        if Self.isWeb(url) { openExternal(url!) }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let p = windows.first(where: { $0.webView === webView }), let t = webView.title, !t.isEmpty { p.window.title = t }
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

    func closeAll() {
        for p in windows { p.window.close() }
        windows.removeAll()
    }
}
