import SwiftUI

extension RGBColor {
    /// "#RRGGBB", uppercase.
    var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// Parses "#RRGGBB", "RRGGBB", "#RGB" or "RGB" (case and surrounding spaces ignored).
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }
}

/// Hue, saturation and brightness, each 0...1.
struct HSBColor: Equatable {
    var hue: Double
    var saturation: Double
    var brightness: Double

    init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue; self.saturation = saturation; self.brightness = brightness
    }

    init(_ c: RGBColor) {
        let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == c.r { h = (c.g - c.b) / d }
            else if mx == c.g { h = (c.b - c.r) / d + 2 }
            else { h = (c.r - c.g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        self.init(hue: h, saturation: mx == 0 ? 0 : d / mx, brightness: mx)
    }

    var rgb: RGBColor {
        let h = (hue >= 1 ? 0 : max(hue, 0)) * 6, s = saturation, v = brightness
        let i = Int(h), f = h - Double(i)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch i {
        case 0: return RGBColor(r: v, g: t, b: p)
        case 1: return RGBColor(r: q, g: v, b: p)
        case 2: return RGBColor(r: p, g: v, b: t)
        case 3: return RGBColor(r: p, g: q, b: v)
        case 4: return RGBColor(r: t, g: p, b: v)
        default: return RGBColor(r: v, g: p, b: q)
        }
    }
}

enum ColorPalette {
    static let columns = 10
    static let presets: [RGBColor] = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE", "#30B0C7", "#007AFF", "#5856D6", "#AF52DE", "#FF2D55",
        "#8E1C16", "#8A4B00", "#7A6200", "#1B6B30", "#00625D", "#155E6B", "#003D80", "#2C2A6B", "#57296F", "#80162B",
        "#000000", "#1C1C1E", "#2C2C2E", "#3A3A3C", "#48484A", "#636366", "#8E8E93", "#AEAEB2", "#D1D1D6", "#FFFFFF",
    ].compactMap(RGBColor.init(hex:))
}

/// A color well that opens a color picker popover.
struct ColorSwatch: View {
    let title: String
    @Binding var color: RGBColor
    @State private var open = false

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button { open.toggle() } label: {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(color))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.5)))
                    .frame(width: 44, height: 22)
            }
            .buttonStyle(.plain)
            .help(title)
            .popover(isPresented: $open, arrowEdge: .bottom) {
                ColorPickerPopover(color: $color)
            }
        }
    }
}

private extension Color {
    init(_ c: RGBColor) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
}

/// Presets, a saturation/brightness square with a hue bar, and a hex field.
struct ColorPickerPopover: View {
    @Binding var color: RGBColor
    @State private var hsb = HSBColor(hue: 0, saturation: 0, brightness: 0)
    @State private var hexText = ""
    @State private var original: RGBColor?

    private let width: CGFloat = 270

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 5), count: ColorPalette.columns), spacing: 5) {
                ForEach(ColorPalette.presets, id: \.hex) { preset in
                    Button { set(preset) } label: {
                        RoundedRectangle(cornerRadius: 4).fill(Color(preset))
                            .overlay(RoundedRectangle(cornerRadius: 4)
                                .stroke(preset.hex == color.hex ? Color.accentColor : Color.secondary.opacity(0.35),
                                        lineWidth: preset.hex == color.hex ? 2 : 1))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help(preset.hex)
                }
            }
            saturationBrightness.frame(width: width, height: 150)
            hueBar.frame(width: width, height: 14)
            HStack(spacing: 8) {
                Text("HEX").foregroundColor(.secondary)
                TextField("#000000", text: $hexText, onCommit: commitHex)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 92)
                Spacer()
                if let original = original, original.hex != color.hex {
                    Button { set(original) } label: {
                        RoundedRectangle(cornerRadius: 4).fill(Color(original))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5)))
                            .frame(width: 30, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help(L("Revert"))
                }
                RoundedRectangle(cornerRadius: 4).fill(Color(color))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5)))
                    .frame(width: 30, height: 22)
            }
        }
        .padding(12)
        .onAppear {
            original = color
            hsb = HSBColor(color)
            hexText = color.hex
        }
    }

    private var saturationBrightness: some View {
        GeometryReader { geo in
            ZStack {
                ZStack {
                    LinearGradient(colors: [.white, Color(HSBColor(hue: hsb.hue, saturation: 1, brightness: 1).rgb)],
                                   startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                Circle().stroke(Color.white, lineWidth: 2).shadow(radius: 1)
                    .frame(width: 12, height: 12)
                    .position(x: hsb.saturation * geo.size.width, y: (1 - hsb.brightness) * geo.size.height)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                hsb.saturation = clamp(v.location.x / geo.size.width)
                hsb.brightness = 1 - clamp(v.location.y / geo.size.height)
                apply()
            })
        }
    }

    private var hueBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 6).map {
                    Color(HSBColor(hue: $0 == 1 ? 0.9999 : $0, saturation: 1, brightness: 1).rgb)
                }, startPoint: .leading, endPoint: .trailing)
                .clipShape(Capsule())
                Circle().fill(Color(HSBColor(hue: hsb.hue, saturation: 1, brightness: 1).rgb))
                    .overlay(Circle().stroke(Color.white, lineWidth: 2)).shadow(radius: 1)
                    .frame(width: geo.size.height + 4, height: geo.size.height + 4)
                    .position(x: hsb.hue * geo.size.width, y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                hsb.hue = min(clamp(v.location.x / geo.size.width), 0.9999)
                apply()
            })
        }
    }

    private func clamp(_ v: CGFloat) -> Double { Double(min(max(v, 0), 1)) }

    /// HSB changed by dragging: keep the hue even when the color is gray.
    private func apply() {
        color = hsb.rgb
        hexText = color.hex
    }

    private func set(_ c: RGBColor) {
        color = c
        hsb = HSBColor(c)
        hexText = c.hex
    }

    private func commitHex() {
        if let c = RGBColor(hex: hexText) { set(c) } else { hexText = color.hex }
    }
}
