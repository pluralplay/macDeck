import Foundation

/// Packet builders for the Mirabox HID protocol. Every report is exactly `reportSize` bytes.
enum MiraboxProtocol {
    static let reportSize = 512
    private static let prefix: [UInt8] = Array("CRT".utf8) + [0, 0]

    private static func report(_ bytes: [UInt8]) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: reportSize)
        r.replaceSubrange(0..<min(bytes.count, reportSize), with: bytes.prefix(reportSize))
        return r
    }

    private static func command(_ name: String, _ extra: [UInt8] = []) -> [UInt8] {
        report(prefix + Array(name.utf8) + extra)
    }

    static func wake() -> [UInt8] { command("DIS") }
    static func flush() -> [UInt8] { command("STP") }
    static func sleep() -> [UInt8] { command("HAN") }
    static func keepAlive() -> [UInt8] { command("CONNECT") }
    static func disconnect() -> [UInt8] { command("CLE", [0, 0] + Array("DC".utf8)) }

    static func brightness(_ percent: Int) -> [UInt8] {
        command("LIG", [0, 0, UInt8(min(max(percent, 0), 100))])
    }

    /// Clear one slot, or all slots when `slot` is nil.
    static func clear(slot: UInt8?) -> [UInt8] {
        command("CLE", [0, 0, 0, slot ?? 0xff])
    }

    /// Header report followed by the JPEG split into raw reports.
    static func imageReports(slot: UInt8, jpeg: Data) -> [[UInt8]] {
        let n = jpeg.count
        let header = command("BAT", [UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff),
                                     UInt8(n >> 8 & 0xff), UInt8(n & 0xff), slot])
        let bytes = [UInt8](jpeg)
        let chunks = stride(from: 0, to: n, by: reportSize).map { report(Array(bytes[$0..<min($0 + reportSize, n)])) }
        return [header] + chunks
    }

    /// Boot logo (shown while no host is connected; stored in the device's flash):
    /// header with the byte count, then the raw BGR888 bitmap in raw reports.
    static func bootLogoReports(bgr: Data) -> [[UInt8]] {
        let n = bgr.count
        let header = command("LOG", [UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff),
                                     UInt8(n >> 8 & 0xff), UInt8(n & 0xff), 0x01])
        let bytes = [UInt8](bgr)
        let chunks = stride(from: 0, to: n, by: reportSize).map { report(Array(bytes[$0..<min($0 + reportSize, n)])) }
        return [header] + chunks
    }

    private static let ack: [UInt8] = Array("ACK".utf8) + [0, 0] + Array("OK".utf8) + [0, 0]

    /// Key code of an input report, or nil when the report is not a key event.
    static func parseKeyCode(_ report: [UInt8]) -> UInt8? {
        guard report.count > 9, Array(report[0..<9]) == ack, report[9] != 0 else { return nil }
        return report[9]
    }
}
