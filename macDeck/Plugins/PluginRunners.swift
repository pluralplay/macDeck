import AppKit
import WebKit

/// Runs one plugin's code. All calls and callbacks happen on the main queue.
protocol PluginRunner: AnyObject {
    /// Called when the plugin stops on its own (crash, exit, failed start). Not called after `stop()`.
    var onExit: ((String) -> Void)? { get set }
    /// Progress text for the UI ("Downloading Node.js…").
    var onStatus: ((String) -> Void)? { get set }
    func start(port: UInt16, pluginUUID: String, info: String)
    func stop()
}

/// Restart-with-backoff for crashing plugins.
struct RestartPolicy {
    var delays: [TimeInterval] = [1, 3, 10, 30]
    /// A plugin that ran at least this long before failing starts over with the shortest delay.
    var stableAfter: TimeInterval = 60
    private(set) var attempts = 0

    init(delays: [TimeInterval] = [1, 3, 10, 30], stableAfter: TimeInterval = 60) {
        self.delays = delays
        self.stableAfter = stableAfter
    }

    /// Delay before the next restart, or nil to give up.
    mutating func nextDelay(afterRunning duration: TimeInterval) -> TimeInterval? {
        if duration >= stableAfter { attempts = 0 }
        guard attempts < delays.count else { return nil }
        defer { attempts += 1 }
        return delays[attempts]
    }

    mutating func reset() { attempts = 0 }
}

/// Per-plugin log files: `<root>/Logs/<uuid>.log`.
enum PluginLogs {
    /// Replaced by tests.
    static var directory: URL = PluginPaths.root.appendingPathComponent("Logs", isDirectory: true)

    /// Opens the log for appending; rotates it when it grows past 1 MB.
    static func open(_ pluginUUID: String, in directory: URL? = nil) -> FileHandle? {
        let directory = directory ?? PluginLogs.directory
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(pluginUUID.replacingOccurrences(of: "/", with: "_") + ".log")
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_000_000 {
            let old = url.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: url)
        h?.seekToEndOfFile()
        return h
    }

    static func write(_ line: String, to handle: FileHandle?) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        handle?.write(Data("[\(stamp)] \(line)\n".utf8))
    }
}

// MARK: - Process (Node and native)

/// Spawns an executable with the Stream Deck arguments; stdout/stderr go to the plugin log.
final class ProcessPluginRunner: PluginRunner {
    var onExit: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    let pluginUUID: String
    /// Builds the launch once per start; may be slow (runtime download), so it runs off the main queue.
    let prepare: (_ status: @escaping (String) -> Void) throws -> (executable: URL, leadingArgs: [String], cwd: URL, env: [String: String])
    private var process: Process?
    private var stopped = false
    private var log: FileHandle?
    private var generation = 0

    init(pluginUUID: String, prepare: @escaping (_ status: @escaping (String) -> Void) throws -> (executable: URL, leadingArgs: [String], cwd: URL, env: [String: String])) {
        self.pluginUUID = pluginUUID
        self.prepare = prepare
    }

    func start(port: UInt16, pluginUUID instance: String, info: String) {
        stopped = false
        generation += 1
        let gen = generation
        let status: (String) -> Void = { [weak self] s in DispatchQueue.main.async { self?.onStatus?(s) } }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let launch: (executable: URL, leadingArgs: [String], cwd: URL, env: [String: String])
            do { launch = try self.prepare(status) } catch {
                DispatchQueue.main.async {
                    guard !self.stopped, gen == self.generation else { return }
                    self.onExit?("\(error)")
                }
                return
            }
            DispatchQueue.main.async {
                guard !self.stopped, gen == self.generation else { return }
                self.spawn(launch, args: PluginLaunch.arguments(port: port, pluginUUID: instance, info: info))
            }
        }
    }

    private func spawn(_ launch: (executable: URL, leadingArgs: [String], cwd: URL, env: [String: String]), args: [String]) {
        let p = Process()
        p.executableURL = launch.executable
        p.arguments = launch.leadingArgs + args
        p.currentDirectoryURL = launch.cwd
        p.environment = launch.env
        log = PluginLogs.open(pluginUUID)
        PluginLogs.write("starting \(launch.executable.path) \(launch.leadingArgs.joined(separator: " ")) (cwd \(launch.cwd.path))", to: log)
        p.standardOutput = log ?? FileHandle.nullDevice
        p.standardError = log ?? FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let gen = generation
        p.terminationHandler = { [weak self] proc in
            ChildProcesses.shared.remove(proc)
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else { return }
                PluginLogs.write("exited with status \(proc.terminationStatus)", to: self.log)
                self.process = nil
                if !self.stopped { self.onExit?("exit status \(proc.terminationStatus)") }
            }
        }
        do {
            try p.run()
            ChildProcesses.shared.add(p)
            process = p
        } catch {
            PluginLogs.write("cannot start: \(error.localizedDescription)", to: log)
            onExit?(error.localizedDescription)
        }
    }

    func stop() {
        stopped = true
        generation += 1
        guard let p = process else { return }
        process = nil
        if p.isRunning {
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        }
    }

    /// Mach-O (thin or fat) executables only; scripts and Windows binaries are skipped.
    static func isMachOExecutable(_ url: URL) -> Bool {
        FileManager.default.isExecutableFile(atPath: url.path) && isMachO(url)
    }

    static func isMachO(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        let magic = h.readData(ofLength: 4)
        guard magic.count == 4 else { return false }
        let be = magic.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return [0xFEEDFACE, 0xFEEDFACF, 0xCEFAEDFE, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA].contains(be)
    }

    /// Archives often drop the executable bit; restore it on a plugin's own Mach-O binary.
    static func prepareNative(_ url: URL) -> Bool {
        guard isMachO(url) else { return false }
        if !FileManager.default.isExecutableFile(atPath: url.path) {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }
}

// MARK: - HTML

/// Shared WKWebView setup for plugin pages and property inspectors.
enum PluginWebView {
    static let logHandlerName = "macdeckLog"

    static func configuration(logHandler: WKScriptMessageHandler?) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let prefs = config.preferences
        // Plugin pages are local files that load siblings via XHR/fetch/workers.
        prefs.setValue(true, forKey: "allowFileAccessFromFileURLs")
        config.setValue(true, forKey: "allowUniversalAccessFromFileURLs")
        // Setup dialogs are opened from socket callbacks, without a click; PluginPopups decides what opens.
        prefs.javaScriptCanOpenWindowsAutomatically = true
        if let handler = logHandler {
            config.userContentController.add(WeakScriptHandler(handler), name: logHandlerName)
            let js = """
            (function() {
              var post = function(level, args) {
                try {
                  var text = Array.prototype.map.call(args, function(a) {
                    if (typeof a === 'string') return a;
                    try { return JSON.stringify(a); } catch (e) { return String(a); }
                  }).join(' ');
                  window.webkit.messageHandlers.\(logHandlerName).postMessage(level + ': ' + text);
                } catch (e) {}
              };
              ['log', 'info', 'warn', 'error', 'debug'].forEach(function(level) {
                var orig = console[level];
                console[level] = function() { post(level, arguments); if (orig) orig.apply(console, arguments); };
              });
              window.addEventListener('error', function(e) { post('error', [e.message + ' (' + e.filename + ':' + e.lineno + ')']); });
            })();
            """
            config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        return config
    }

    /// Keeps hidden plugin pages from having their timers throttled (private WebKit switches, used only if present).
    static func disableBackgroundThrottling(_ config: WKWebViewConfiguration) {
        typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
        let prefs = config.preferences
        for name in ["_setHiddenPageDOMTimerThrottlingEnabled:", "_setPageVisibilityBasedProcessSuppressionEnabled:"] {
            let sel = NSSelectorFromString(name)
            guard prefs.responds(to: sel), let imp = prefs.method(for: sel) else { continue }
            unsafeBitCast(imp, to: SetBool.self)(prefs, sel, false)
        }
    }

    /// A fully transparent, click-through window that hosts plugin web views. It sits on screen (behind everything)
    /// because WebKit throttles timers of pages in off-screen windows, which would make clock plugins stutter.
    static let hostWindow: NSWindow = {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless,
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.ignoresMouseEvents = true
        w.alphaValue = 0
        w.hasShadow = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.sharingType = .none
        w.isExcludedFromWindowsMenu = true
        w.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary, .transient]
        return w
    }()
}

/// WKUserContentController retains its handlers; this breaks the cycle.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// Runs an HTML plugin in a hidden WKWebView and calls its `connectElgatoStreamDeckSocket` (or Stream Dock alias).
final class WebViewPluginRunner: NSObject, PluginRunner, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate {
    var onExit: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    let pluginUUID: String
    let page: URL
    let folder: URL
    private var webView: WKWebView?
    private var entry: String?
    private var log: FileHandle?
    private lazy var popups = PluginPopups(folder: folder)

    init(pluginUUID: String, page: URL, folder: URL) {
        self.pluginUUID = pluginUUID
        self.page = page
        self.folder = folder
    }

    func start(port: UInt16, pluginUUID instance: String, info: String) {
        stop()
        log = PluginLogs.open(pluginUUID)
        PluginLogs.write("loading \(page.path)", to: log)
        entry = PluginLaunch.entryCall(port: port, uuid: instance, event: "registerPlugin", info: info, actionInfo: nil)
        let config = PluginWebView.configuration(logHandler: self)
        PluginWebView.disableBackgroundThrottling(config)
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 144, height: 144), configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        PluginWebView.hostWindow.contentView?.addSubview(wv)
        PluginWebView.hostWindow.orderBack(nil)
        webView = wv
        wv.loadFileURL(page, allowingReadAccessTo: folder)
    }

    func stop() {
        popups.closeAll()
        guard let wv = webView else { return }
        webView = nil
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.configuration.userContentController.removeScriptMessageHandler(forName: PluginWebView.logHandlerName)
        wv.stopLoading()
        wv.loadHTMLString("", baseURL: nil)
        wv.removeFromSuperview()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        callEntry(webView, attempt: 0)
    }

    /// The entry function may be defined late (module scripts, bundlers); retry briefly.
    private func callEntry(_ wv: WKWebView, attempt: Int) {
        guard wv === webView, let js = entry else { return }
        wv.evaluateJavaScript(js) { [weak self] result, error in
            guard let self = self, wv === self.webView else { return }
            if (result as? Bool) == true { return }
            if attempt >= 50 {
                PluginLogs.write("no connectElgatoStreamDeckSocket entry point (\(error?.localizedDescription ?? "not defined"))", to: self.log)
                self.onExit?("no entry point")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.callEntry(wv, attempt: attempt + 1) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        PluginLogs.write("load failed: \(error.localizedDescription)", to: log)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        PluginLogs.write("load failed: \(error.localizedDescription)", to: log)
        onExit?(error.localizedDescription)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        PluginLogs.write("web content process terminated", to: log)
        onExit?("web content process terminated")
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if let s = message.body as? String { PluginLogs.write(s, to: log) }
    }

    /// `window.open` from a plugin goes to the default browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        popups.webView(webView, createWebViewWith: configuration, for: navigationAction, windowFeatures: windowFeatures)
    }
}

// MARK: - Factory

/// Picks the runner for a manifest's runtime.
enum PluginRunnerFactory {
    static func make(_ manifest: PluginManifest, node: NodeRuntime) -> PluginRunner? {
        switch manifest.runtime {
        case .html(let page):
            return WebViewPluginRunner(pluginUUID: manifest.uuid, page: page, folder: manifest.folder)
        case .node(let script, let version):
            return ProcessPluginRunner(pluginUUID: manifest.uuid) { status in
                guard FileManager.default.fileExists(atPath: script.path) else {
                    throw NodeRuntime.RuntimeError.extract("missing \(script.lastPathComponent)")
                }
                let binary = try node.ensure(version: version, status: status)
                if let dir = NodeRuntime.folderNeedingInstall(code: script, pluginFolder: manifest.folder) {
                    status(L("Installing plugin dependencies…"))
                    let log = PluginLogs.open(manifest.uuid)
                    do { try NodeRuntime.npmInstall(node: binary, in: dir, log: log) }
                    catch { PluginLogs.write("npm install failed: \(error)", to: log) }
                }
                let cwd = PluginLaunch.workingDirectory(manifest: manifest, code: script)
                return (binary, [PluginLaunch.relativePath(script, to: cwd)], cwd, NodeRuntime.environment(node: binary))
            }
        case .native(let exe):
            guard ProcessPluginRunner.prepareNative(exe) else {
                NSLog("macDeck: %@ is not a macOS executable", exe.path)
                return nil
            }
            return ProcessPluginRunner(pluginUUID: manifest.uuid) { _ in
                (exe, [], PluginLaunch.workingDirectory(manifest: manifest, code: exe), ProcessInfo.processInfo.environment)
            }
        case .unsupported:
            return nil
        }
    }
}
