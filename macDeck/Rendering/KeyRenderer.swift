import AppKit
import ImageIO

/// Draws key and screen images. `image(...)` output is upright; `deviceJPEG` rotates for the hardware.
enum KeyRenderer {
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    private static func makeContext(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    }

    private static func drawing(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func nsColor(_ c: RGBColor) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }

    /// Set by the plugin host: the current look of a plugin key (nil draws it like any other key).
    static var pluginAppearance: ((KeyConfig) -> PluginKeyAppearance?)?

    static func image(for config: KeyConfig?, size: Int, iconsDirectory: URL) -> CGImage {
        let ctx = makeContext(size, size)
        let s = CGFloat(size)
        guard var config = config else {
            ctx.setFillColor(NSColor.black.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            return ctx.makeImage()!
        }
        if case .plugin = config.action, let look = pluginAppearance?(config) {
            return pluginImage(config, look, size: size)
        }
        // Plugin mode before a plugin action is picked: the key keeps its previous look.
        if config.style == .plugin, !config.action.isPlugin { config.style = .iconAndText }
        drawing(ctx) {
            nsColor(config.background).setFill()
            NSRect(x: 0, y: 0, width: s, height: s).fill()
            switch config.style {
            case .picture:
                if let file = config.pictureFile,
                   let image = NSImage(contentsOf: iconsDirectory.appendingPathComponent(file)) {
                    image.draw(in: aspectFill(image.size, in: NSRect(x: 0, y: 0, width: s, height: s)))
                }
            case .iconAndText:
                let icon = loadIcon(config, iconsDirectory: iconsDirectory, tint: nsColor(config.titleColor), size: s)
                let hasTitle = !config.title.isEmpty
                if let icon = icon {
                    let area = hasTitle ? NSRect(x: s * 0.15, y: s * 0.3, width: s * 0.7, height: s * 0.62)
                                        : NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
                    icon.draw(in: aspectFit(icon.size, in: area))
                }
                if hasTitle {
                    drawTitle(config.title, color: nsColor(config.titleColor), size: s, centered: icon == nil)
                }
            case .plugin:
                // Until the plugin draws: the action's own icon, if any.
                if let file = config.iconFile,
                   let icon = NSImage(contentsOf: iconsDirectory.appendingPathComponent(file)) {
                    icon.draw(in: aspectFit(icon.size, in: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)))
                }
            }
        }
        return ctx.makeImage()!
    }

    /// A plugin key: the plugin's image over the key background, its title, and a brief OK/alert badge.
    static func pluginImage(_ config: KeyConfig, _ look: PluginKeyAppearance, size: Int) -> CGImage {
        let ctx = makeContext(size, size)
        let s = CGFloat(size)
        let full = CGRect(x: 0, y: 0, width: s, height: s)
        ctx.setFillColor(nsColor(config.background).cgColor)
        ctx.fill(full)
        if let img = look.image {
            ctx.interpolationQuality = .high
            ctx.draw(img, in: aspectFill(NSSize(width: img.width, height: img.height), in: full))
        }
        drawing(ctx) {
            if let title = look.title, !title.isEmpty {
                drawPluginTitle(title, alignment: look.titleAlignment, color: nsColor(config.titleColor), size: s)
            }
            if let overlay = look.overlay { drawOverlay(overlay, size: s) }
        }
        return ctx.makeImage()!
    }

    private static func drawPluginTitle(_ text: String, alignment: String, color: NSColor, size s: CGFloat) {
        let lines = text.components(separatedBy: "\n")
        let fontSize = lines.map { titleFontSize($0, keySize: s) }.min() ?? 9
        var attrs = titleAttributes(fontSize, color, wrap: false)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.9)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        attrs[.shadow] = shadow
        let h = (text as NSString).boundingRect(with: NSSize(width: s - 6, height: s), options: [.usesLineFragmentOrigin], attributes: attrs).height
        let y: CGFloat
        switch alignment {
        case "top": y = s - h - s * 0.05
        case "middle", "center": y = (s - h) / 2
        default: y = s * 0.05
        }
        (text as NSString).draw(with: NSRect(x: 3, y: y, width: s - 6, height: h), options: [.usesLineFragmentOrigin], attributes: attrs)
    }

    private static func drawOverlay(_ overlay: PluginKeyAppearance.Overlay, size s: CGFloat) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        NSRect(x: 0, y: 0, width: s, height: s).fill()
        let (name, color): (String, NSColor) = overlay == .ok ? ("checkmark.circle.fill", .systemGreen) : ("exclamationmark.triangle.fill", .systemYellow)
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: s * 0.45, weight: .bold)) else { return }
        let img = tinted(sym, color)
        img.draw(in: aspectFit(img.size, in: NSRect(x: s * 0.2, y: s * 0.2, width: s * 0.6, height: s * 0.6)))
    }

    static func screenImage(lines: [String], size: Int) -> CGImage {
        let ctx = makeContext(size, size)
        let s = CGFloat(size)
        drawing(ctx) {
            NSColor.black.setFill(); NSRect(x: 0, y: 0, width: s, height: s).fill()
            drawTitle(lines.joined(separator: "\n"), color: .white, size: s, centered: true, scale: 0.26)
        }
        return ctx.makeImage()!
    }

    /// Draws a secondary screen's widget content on black.
    static func screenImage(_ content: ScreenContent, size: Int) -> CGImage {
        let ctx = makeContext(size, size)
        let s = CGFloat(size)
        let full = NSRect(x: 0, y: 0, width: s, height: s)
        drawing(ctx) {
            NSGraphicsContext.current?.imageInterpolation = .high
            NSColor.black.setFill(); full.fill()
            switch content {
            case .blank:
                break
            case .lines(let lines):
                let font = fittedFont(lines, max: s * (lines.count > 1 ? 0.27 : 0.36), width: s - 8, height: s - 8)
                drawStack(lines.map { ($0, font, NSColor.white) }, in: full)
            case .page(let counter, let name):
                let big = fittedFont([counter], max: s * 0.34, width: s - 8, height: s * 0.5)
                let small = fittedFont([name], max: s * 0.17, min: 8, width: s - 8, height: s * 0.3, weight: .medium)
                drawStack([(counter, big, .white), (name, small, NSColor(white: 0.75, alpha: 1))], in: full, gap: s * 0.03)
            case .gauge(let label, let value, let fraction):
                let barHeight = (s * 0.08).rounded()
                let track = NSRect(x: s * 0.1, y: s * 0.12, width: s * 0.8, height: barHeight)
                let small = fittedFont([label], max: s * 0.16, min: 8, width: s - 8, height: s * 0.2, weight: .medium)
                let big = fittedFont([value], max: s * 0.32, width: s - 8, height: s * 0.45)
                let textArea = NSRect(x: 0, y: track.maxY, width: s, height: s - track.maxY)
                drawStack([(label, small, NSColor(white: 0.65, alpha: 1)), (value, big, .white)], in: textArea)
                NSColor(white: 0.22, alpha: 1).setFill()
                NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
                if let f = fraction, f > 0 {
                    gaugeColor(f).setFill()
                    let bar = NSRect(x: track.minX, y: track.minY, width: max(track.width * CGFloat(min(f, 1)), barHeight), height: barHeight)
                    NSBezierPath(roundedRect: bar, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
                }
            case .text(let text):
                drawTitle(text, color: .white, size: s, centered: true, scale: 0.24)
            case .picture(let url):
                if let image = NSImage(contentsOf: url) { image.draw(in: aspectFill(image.size, in: full)) }
            case .appIcon(let path):
                // App icons carry a transparent margin around the body; overscan a little so the body fills the screen.
                NSWorkspace.shared.icon(forFile: path).draw(in: full.insetBy(dx: -s * 0.07, dy: -s * 0.07))
            }
        }
        return ctx.makeImage()!
    }

    /// Green, then orange, then red as usage grows.
    private static func gaugeColor(_ fraction: Double) -> NSColor {
        if fraction < 0.6 { return NSColor(srgbRed: 0.2, green: 0.8, blue: 0.35, alpha: 1) }
        if fraction < 0.85 { return NSColor(srgbRed: 1, green: 0.62, blue: 0.1, alpha: 1) }
        return NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1)
    }

    private static func screenFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    /// Largest font (≤ `max`, ≥ `min`) at which every line fits `width` and all lines fit `height`.
    private static func fittedFont(_ lines: [String], max: CGFloat, min: CGFloat = 9, width: CGFloat, height: CGFloat,
                                   weight: NSFont.Weight = .semibold) -> NSFont {
        var size = max.rounded(.down)
        while size > min {
            let font = screenFont(size, weight)
            let sizes = lines.map { ($0 as NSString).size(withAttributes: [.font: font]) }
            if sizes.allSatisfy({ $0.width <= width }), sizes.reduce(0, { $0 + $1.height }) <= height { break }
            size -= 1
        }
        return screenFont(size, weight)
    }

    /// Draws single lines stacked and centered in `rect`; lines too wide are truncated.
    private static func drawStack(_ lines: [(String, NSFont, NSColor)], in rect: NSRect, gap: CGFloat = 0) {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = .byTruncatingTail
        let items = lines.map { text, font, color -> (String, [NSAttributedString.Key: Any], CGFloat) in
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: p]
            return (text, attrs, (text as NSString).size(withAttributes: attrs).height)
        }
        let total = items.reduce(0) { $0 + $1.2 } + gap * CGFloat(max(items.count - 1, 0))
        var top = rect.midY + total / 2
        for (text, attrs, h) in items {
            top -= h
            (text as NSString).draw(with: NSRect(x: rect.minX + 4, y: top, width: rect.width - 8, height: h),
                                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
            top -= gap
        }
    }

    /// Rotates clockwise by `rotationDegrees` (multiple of 90) and encodes as JPEG.
    static func deviceJPEG(_ image: CGImage, rotationDegrees: Int) -> Data {
        let w = image.width, h = image.height
        let quarter = ((rotationDegrees / 90) % 4 + 4) % 4
        let (ow, oh) = quarter % 2 == 0 ? (w, h) : (h, w)
        let ctx = makeContext(ow, oh)
        ctx.translateBy(x: CGFloat(ow) / 2, y: CGFloat(oh) / 2)
        ctx.rotate(by: -CGFloat(quarter) * .pi / 2)
        ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        let out = NSMutableData()
        let dst = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dst, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(dst)
        return out as Data
    }

    // MARK: - Helpers

    /// The key's icon image (e.g. app icon) or tinted symbol.
    private static func loadIcon(_ c: KeyConfig, iconsDirectory: URL, tint: NSColor, size: CGFloat) -> NSImage? {
        if let file = c.iconFile, let img = NSImage(contentsOf: iconsDirectory.appendingPathComponent(file)) {
            return img
        }
        if let name = c.symbol,
           let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size * 0.4, weight: .semibold)) {
            return tinted(sym, tint)
        }
        return nil
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let out = NSImage(size: image.size)
        out.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: image.size))
        color.set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
        out.unlockFocus()
        return out
    }

    private static func aspectFill(_ size: NSSize, in rect: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let k = max(rect.width / size.width, rect.height / size.height)
        let w = size.width * k, h = size.height * k
        return NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    private static func aspectFit(_ size: NSSize, in rect: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let k = min(rect.width / size.width, rect.height / size.height)
        let w = size.width * k, h = size.height * k
        return NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    private static func titleAttributes(_ fontSize: CGFloat, _ color: NSColor, wrap: Bool) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        return [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: color, .paragraphStyle: p]
    }

    /// Largest font size (from 17 % of the key down to 9 pt) at which `text` fits on one line.
    static func titleFontSize(_ text: String, keySize s: CGFloat) -> CGFloat {
        var size = (s * 0.17).rounded(.down)
        while size > 9 {
            let w = (text as NSString).size(withAttributes: titleAttributes(size, .white, wrap: false)).width
            if w <= s - 6 { break }
            size -= 1
        }
        return size
    }

    private static func drawTitle(_ text: String, color: NSColor, size s: CGFloat, centered: Bool, scale: CGFloat = 0.17) {
        let maxW = s - 6
        if !centered {
            let attrs = titleAttributes(titleFontSize(text, keySize: s), color, wrap: false)
            let h = (text as NSString).size(withAttributes: attrs).height
            (text as NSString).draw(with: NSRect(x: 3, y: s * 0.05, width: maxW, height: h),
                                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
            return
        }
        // Centered, multi-line: shrink until the wrapped block fits.
        var fontSize = s * scale
        var attrs = titleAttributes(fontSize, color, wrap: true)
        var bounds = NSRect.zero
        repeat {
            attrs = titleAttributes(fontSize, color, wrap: true)
            bounds = (text as NSString).boundingRect(with: NSSize(width: maxW, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin], attributes: attrs)
            if bounds.height <= s - 6 { break }
            fontSize -= 1
        } while fontSize > 8
        let h = min(bounds.height, s - 6)
        (text as NSString).draw(with: NSRect(x: 3, y: (s - h) / 2, width: maxW, height: h),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }
}
