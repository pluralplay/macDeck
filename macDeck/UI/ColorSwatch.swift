import SwiftUI

/// Where the shared color panel goes: beside the window, never off-screen.
enum ColorPanelPlacement {
    static let gap: CGFloat = 8

    static func frame(panel: NSSize, nextTo window: NSRect, on screen: NSRect) -> NSRect {
        var x: CGFloat
        if window.maxX + gap + panel.width <= screen.maxX {
            x = window.maxX + gap
        } else if window.minX - gap - panel.width >= screen.minX {
            x = window.minX - gap - panel.width
        } else {
            x = window.maxX - panel.width - 20   // over the window's right edge
        }
        x = min(max(x, screen.minX), screen.maxX - panel.width)
        var y = window.maxY - panel.height
        y = min(max(y, screen.minY), screen.maxY - panel.height)
        return NSRect(x: x, y: y, width: panel.width, height: panel.height)
    }
}

/// Owns the shared NSColorPanel's target so swatches can come and go safely.
final class ColorPanelController: NSObject {
    static let shared = ColorPanelController()
    private var onChange: ((NSColor) -> Void)?

    func open(color: NSColor, near window: NSWindow?, onChange: @escaping (NSColor) -> Void) {
        let panel = NSColorPanel.shared
        self.onChange = nil                       // don't echo the initial color back
        panel.showsAlpha = false
        panel.color = color
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        if let window = window, let screen = window.screen ?? NSScreen.main {
            panel.setFrame(ColorPanelPlacement.frame(panel: panel.frame.size, nextTo: window.frame, on: screen.visibleFrame),
                           display: false)
        }
        self.onChange = onChange
        panel.orderFront(nil)
    }

    /// Stops sending changes (e.g. when the edited key goes away).
    func detach() { onChange = nil }

    @objc private func colorChanged(_ sender: NSColorPanel) { onChange?(sender.color) }
}

/// A color well that opens the color panel next to the app's window.
struct ColorSwatch: View {
    let title: String
    @Binding var color: RGBColor

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button {
                ColorPanelController.shared.open(color: KeyRenderer.nsColor(color), near: NSApp.keyWindow) { ns in
                    guard let c = ns.usingColorSpace(.sRGB) else { return }
                    color = RGBColor(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
                }
            } label: {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: KeyRenderer.nsColor(color)))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.5)))
                    .frame(width: 44, height: 22)
            }
            .buttonStyle(.plain)
            .help(title)
        }
    }
}
