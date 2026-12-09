import XCTest
@testable import macDeck

final class ColorPickerTests: XCTestCase {
    func testHexFormatsAsUppercaseSixDigits() {
        XCTAssertEqual(RGBColor(r: 1, g: 0.5, b: 0).hex, "#FF8000")
        XCTAssertEqual(RGBColor.black.hex, "#000000")
        XCTAssertEqual(RGBColor.white.hex, "#FFFFFF")
    }

    func testHexParsesLongShortAndWithoutHash() {
        XCTAssertEqual(RGBColor(hex: "#1E90FF")?.hex, "#1E90FF")
        XCTAssertEqual(RGBColor(hex: "1e90ff")?.hex, "#1E90FF")
        XCTAssertEqual(RGBColor(hex: " #f80 ")?.hex, "#FF8800")
    }

    func testHexRejectsGarbage() {
        XCTAssertNil(RGBColor(hex: ""))
        XCTAssertNil(RGBColor(hex: "#12345"))
        XCTAssertNil(RGBColor(hex: "#GGGGGG"))
        XCTAssertNil(RGBColor(hex: "#1234567"))
    }

    func testHSBRoundTrip() {
        for hex in ["#FF0000", "#00FF00", "#0000FF", "#1E90FF", "#FFD60A", "#808080", "#000000", "#FFFFFF"] {
            let c = RGBColor(hex: hex)!
            XCTAssertEqual(HSBColor(c).rgb.hex, hex, hex)
        }
    }

    func testHSBValues() {
        let red = HSBColor(RGBColor(r: 1, g: 0, b: 0))
        XCTAssertEqual(red.hue, 0, accuracy: 1e-9)
        XCTAssertEqual(red.saturation, 1, accuracy: 1e-9)
        XCTAssertEqual(red.brightness, 1, accuracy: 1e-9)
        let blue = HSBColor(RGBColor(r: 0, g: 0, b: 1))
        XCTAssertEqual(blue.hue, 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(HSBColor(hue: 1.0 / 3.0, saturation: 1, brightness: 1).rgb, RGBColor(r: 0, g: 1, b: 0))
    }

    func testPaletteHasDistinctColorsIncludingBlackAndWhite() {
        let hexes = ColorPalette.presets.map(\.hex)
        XCTAssertEqual(Set(hexes).count, hexes.count)
        XCTAssertEqual(hexes.count % ColorPalette.columns, 0)
        XCTAssertTrue(hexes.contains("#000000"))
        XCTAssertTrue(hexes.contains("#FFFFFF"))
    }
}
