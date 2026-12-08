import AppKit

/// Curated SF Symbols for keys, filtered to those this macOS actually has.
enum SymbolCatalog {
    static let candidates: [String] = [
        // Media & sound
        "play.fill", "pause.fill", "playpause.fill", "stop.fill", "backward.fill", "forward.fill",
        "backward.end.fill", "forward.end.fill", "shuffle", "repeat", "speaker.fill", "speaker.slash.fill",
        "speaker.wave.1.fill", "speaker.wave.2.fill", "speaker.wave.3.fill", "music.note", "music.note.list",
        "headphones", "airpods", "hifispeaker.fill", "radio.fill", "mic.fill", "mic.slash.fill",
        // Video & streaming
        "video.fill", "video.slash.fill", "camera.fill", "record.circle", "dot.radiowaves.left.and.right",
        "antenna.radiowaves.left.and.right", "tv.fill", "display", "rectangle.on.rectangle", "film.fill",
        "eye.fill", "eye.slash.fill", "livephoto", "photo.fill", "scissors",
        // Apps & system
        "folder.fill", "doc.fill", "doc.text.fill", "terminal.fill", "globe", "safari.fill", "envelope.fill",
        "message.fill", "phone.fill", "calendar", "clock.fill", "alarm.fill", "timer", "stopwatch.fill",
        "gearshape.fill", "gearshape.2.fill", "slider.horizontal.3", "wrench.and.screwdriver.fill",
        "hammer.fill", "lock.fill", "lock.open.fill", "key.fill", "power", "moon.fill", "sun.max.fill",
        "lightbulb.fill", "bolt.fill", "battery.100", "wifi", "network", "server.rack", "externaldrive.fill",
        "keyboard", "command", "option", "control", "shift.fill", "delete.left.fill", "return",
        "magnifyingglass", "trash.fill", "tray.full.fill", "archivebox.fill", "printer.fill", "app.badge",
        "square.grid.3x3.fill", "rectangle.split.3x1.fill", "macwindow", "dock.rectangle", "menubar.rectangle",
        "cursorarrow.click", "hand.tap.fill", "arrow.up.arrow.down", "arrow.clockwise", "arrow.counterclockwise",
        // Navigation
        "arrow.left.circle.fill", "arrow.right.circle.fill", "arrow.up.circle.fill", "arrow.down.circle.fill",
        "chevron.left", "chevron.right", "house.fill", "list.bullet", "square.and.arrow.up.fill",
        "square.and.arrow.down.fill", "link", "paperclip", "pin.fill", "bookmark.fill", "flag.fill",
        // Communication & people
        "person.fill", "person.2.fill", "person.3.fill", "bubble.left.fill", "bubble.left.and.bubble.right.fill",
        "bell.fill", "bell.slash.fill", "hand.raised.fill", "hand.thumbsup.fill", "hand.thumbsdown.fill",
        "face.smiling", "heart.fill", "star.fill", "sparkles", "crown.fill",
        // Dev & work
        "chevron.left.forwardslash.chevron.right", "curlybraces", "ladybug.fill", "cpu", "memorychip",
        "chart.bar.fill", "chart.pie.fill", "chart.line.uptrend.xyaxis", "cloud.fill", "icloud.fill",
        "arrow.triangle.branch", "shippingbox.fill", "cube.fill", "puzzlepiece.fill", "book.fill",
        "pencil", "paintbrush.fill", "paintpalette.fill", "eyedropper.halffull", "ruler.fill",
        // Fun & misc
        "gamecontroller.fill", "flame.fill", "drop.fill", "leaf.fill", "pawprint.fill", "cup.and.saucer.fill",
        "cart.fill", "creditcard.fill", "gift.fill", "airplane", "car.fill", "map.fill", "location.fill",
        "cloud.sun.fill", "thermometer", "umbrella.fill", "snowflake", "checkmark.circle.fill",
        "xmark.circle.fill", "exclamationmark.triangle.fill", "questionmark.circle.fill", "info.circle.fill",
        "plus.circle.fill", "minus.circle.fill", "1.circle.fill", "2.circle.fill", "3.circle.fill",
    ]

    static let available: [String] = candidates.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }

    static func search(_ query: String) -> [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? available : available.filter { $0.contains(q) }
    }
}

/// Saves an application's icon as a PNG into the icons directory.
enum AppIconExporter {
    /// Returns the file name written, or nil when the app does not exist.
    static func export(appPath: String, to directory: URL, size: CGFloat = 128) -> String? {
        guard FileManager.default.fileExists(atPath: appPath) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: appPath)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let name = "app-\(UUID().uuidString).png"
        do { try png.write(to: directory.appendingPathComponent(name)) } catch { return nil }
        return name
    }
}
