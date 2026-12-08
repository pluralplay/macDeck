import AppKit
import ImageIO
import WebKit

/// Decodes the images plugins send (`setImage`) or ship (manifest states).
enum PluginImageDecoder {
    enum Decoded {
        case bitmap(CGImage)
        case svg(String)
        case none
    }

    /// Accepts data URLs (png/jpeg/gif/webp/bmp, svg as base64, utf8 or percent-encoded), raw `<svg>` markup,
    /// or a path relative to `folder`.
    static func decode(_ string: String, folder: URL?) -> Decoded {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return .none }
        if s.hasPrefix("<") { return s.range(of: "<svg", options: .caseInsensitive) != nil ? .svg(s) : .none }
        if s.lowercased().hasPrefix("data:") { return decodeDataURL(s) }
        guard let folder = folder else { return .none }
        let path = s.hasPrefix("file://") ? (URL(string: s)?.path ?? s) : s
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path).standardizedFileURL
        return decodeFile(url)
    }

    static func decodeFile(_ url: URL) -> Decoded {
        guard let data = try? Data(contentsOf: url) else { return .none }
        if url.pathExtension.lowercased() == "svg" { return String(data: data, encoding: .utf8).map(Decoded.svg) ?? .none }
        return bitmap(data)
    }

    static func decodeDataURL(_ s: String) -> Decoded {
        guard let comma = s.firstIndex(of: ",") else { return .none }
        let header = s[s.index(s.startIndex, offsetBy: 5)..<comma].lowercased()
        let body = String(s[s.index(after: comma)...])
        let isBase64 = header.hasSuffix(";base64") || header.contains(";base64;")
        let isSVG = header.hasPrefix("image/svg")
        if isSVG {
            if isBase64 {
                guard let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters),
                      let text = String(data: data, encoding: .utf8) else { return .none }
                return .svg(text)
            }
            return .svg(body.removingPercentEncoding ?? body)
        }
        guard isBase64, let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else { return .none }
        return bitmap(data)
    }

    static func bitmap(_ data: Data) -> Decoded {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return .none }
        return .bitmap(img)
    }
}

/// Turns SVG markup into a bitmap. macOS 12's NSImage can't read SVG, so this falls back to
/// an offscreen WKWebView snapshot. Results arrive on the main queue; identical requests are cached.
final class SVGRasterizer: NSObject, WKNavigationDelegate {
    static let shared = SVGRasterizer()

    private struct Job { let svg: String; let size: Int; let done: (CGImage?) -> Void }
    private var queue: [Job] = []
    private var current: Job?
    private var webView: WKWebView?
    private var window: NSWindow?
    private var cache: [String: CGImage] = [:]
    private var cacheOrder: [String] = []
    private var timeout: DispatchWorkItem?

    private func key(_ svg: String, _ size: Int) -> String { "\(size):\(svg)" }

    func cached(_ svg: String, size: Int) -> CGImage? { cache[key(svg, size)] }

    func render(_ svg: String, size: Int, completion: @escaping (CGImage?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if let hit = cache[key(svg, size)] { return completion(hit) }
        if let img = Self.renderWithNSImage(svg, size: size) {
            store(img, svg, size)
            return completion(img)
        }
        queue.append(Job(svg: svg, size: size, done: completion))
        next()
    }

    /// Works where NSImage understands SVG (newer macOS); nil otherwise.
    static func renderWithNSImage(_ svg: String, size: Int) -> CGImage? {
        guard let image = NSImage(data: Data(svg.utf8)), image.isValid, image.size.width > 0 else { return nil }
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private func store(_ img: CGImage, _ svg: String, _ size: Int) {
        let k = key(svg, size)
        if cache[k] == nil { cacheOrder.append(k) }
        cache[k] = img
        if cacheOrder.count > 200 { cache[cacheOrder.removeFirst()] = nil }
    }

    private func next() {
        guard current == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        current = job
        let wv = ensureWebView(size: job.size)
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        html,body{margin:0;padding:0;width:\(job.size)px;height:\(job.size)px;overflow:hidden;background:transparent}
        svg{display:block;width:\(job.size)px;height:\(job.size)px}
        </style></head><body>\(Self.stripProlog(job.svg))</body></html>
        """
        wv.loadHTMLString(html, baseURL: nil)
        let t = DispatchWorkItem { [weak self] in self?.finish(nil) }
        timeout = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: t)
    }

    static func stripProlog(_ svg: String) -> String {
        guard let start = svg.range(of: "<svg", options: .caseInsensitive) else { return svg }
        return String(svg[start.lowerBound...])
    }

    private func ensureWebView(size: Int) -> WKWebView {
        let frame = NSRect(x: 0, y: 0, width: size, height: size)
        if let wv = webView {
            wv.frame = frame
            return wv
        }
        let wv = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
        wv.setValue(false, forKey: "drawsBackground")
        wv.navigationDelegate = self
        let win = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 300, height: 300), styleMask: .borderless,
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView?.addSubview(wv)
        webView = wv
        window = win
        return wv
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let job = current else { return }
        let config = WKSnapshotConfiguration()
        config.rect = NSRect(x: 0, y: 0, width: job.size, height: job.size)
        config.snapshotWidth = NSNumber(value: job.size)
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            self?.finish(image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }

    private func finish(_ image: CGImage?) {
        timeout?.cancel()
        timeout = nil
        guard let job = current else { return }
        current = nil
        if let img = image { store(img, job.svg, job.size) }
        job.done(image)
        next()
    }
}
