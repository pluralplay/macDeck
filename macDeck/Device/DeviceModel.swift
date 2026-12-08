import Foundation

/// A key on the main grid. Row 0 is the top row, col 0 the leftmost column.
struct KeyPosition: Hashable, Codable {
    let row: Int
    let col: Int

    static let columns = 5
    static let rows = 3
    static let count = columns * rows

    init(row: Int, col: Int) { self.row = row; self.col = col }
    init(index: Int) { self.init(row: index / Self.columns, col: index % Self.columns) }

    var index: Int { row * Self.columns + col }
    static var all: [KeyPosition] { (0..<count).map(KeyPosition.init(index:)) }
}

/// Hardware description of a Mirabox Stream Dock model.
struct DeviceModel {
    let name: String
    let vendorID: Int
    let productID: Int
    let columns: Int
    let rows: Int
    let screenCount: Int
    let keyImageSize: Int
    let screenImageSize: Int
    /// Clockwise rotation applied to image content so it appears upright.
    let rotationDegrees: Int
    /// Full-panel boot logo canvas, as the user sees it (landscape).
    let logoWidth: Int
    let logoHeight: Int

    /// Image slot (and input key code) of a main-grid key.
    func slot(for pos: KeyPosition) -> UInt8 {
        UInt8(13 - 3 * pos.col + pos.row)
    }

    /// Image slot of a display-only secondary screen (0 = top).
    func screenSlot(_ index: Int) -> UInt8 { UInt8(16 + index) }

    /// Main-grid key for an input key code; nil for anything else.
    func position(forKeyCode code: UInt8) -> KeyPosition? {
        KeyPosition.all.first { slot(for: $0) == code }
    }

    static let streamDock293S = DeviceModel(
        name: "Stream Dock 293S", vendorID: 0x5548, productID: 0x6670,
        columns: 5, rows: 3, screenCount: 3,
        keyImageSize: 85, screenImageSize: 80, rotationDegrees: 270,
        logoWidth: 854, logoHeight: 480)

    static let all = [streamDock293S]
}
