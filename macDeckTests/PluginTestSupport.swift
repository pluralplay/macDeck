import Foundation
import XCTest
@testable import macDeck

/// Builds plugin folders and archives for installer/catalog tests.
final class PluginFixtures {
    let root: URL
    private let fm = FileManager.default

    init() {
        root = fm.temporaryDirectory.appendingPathComponent("plugin-fixtures-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func cleanUp() { try? fm.removeItem(at: root) }

    func dir(_ name: String) -> URL {
        let d = root.appendingPathComponent(name, isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// A `<uuid>.sdPlugin` folder with a manifest and the given extra files.
    @discardableResult
    func plugin(_ uuid: String, in parent: URL? = nil, name: String = "Test", version: String = "1.0",
                platforms: [String] = ["mac", "windows"], codePath: String = "index.html",
                codeKey: String = "CodePath", files: [String: String] = [:]) throws -> URL {
        let folder = (parent ?? dir("src-\(UUID().uuidString)")).appendingPathComponent("\(uuid).sdPlugin", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var manifest: [String: Any] = ["Name": name, "Version": version, "Author": "Tester", codeKey: codePath,
                                       "Actions": [["UUID": "\(uuid).action", "Name": "Act"]]]
        if !platforms.isEmpty { manifest["OS"] = platforms.map { ["Platform": $0, "MinimumVersion": "10"] } }
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        var all = files
        if all[codePath] == nil { all[codePath] = "<html></html>" }
        for (path, content) in all {
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url)
        }
        return folder
    }

    /// Zips a folder with `ditto -c -k --keepParent`, like the Stream Deck packager does.
    func zip(_ folder: URL, as fileName: String) throws -> URL {
        let out = dir("archives").appendingPathComponent(fileName)
        try? fm.removeItem(at: out)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", folder.path, out.path]
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return out
    }

    /// A stored (uncompressed) zip with arbitrary entry names, e.g. `../escape.txt`.
    func rawZip(_ entries: [(String, String)], as fileName: String) throws -> URL {
        var out = Data(), central = Data()
        func u16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        func u32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        for (name, text) in entries {
            let nameData = Data(name.utf8), body = Data(text.utf8), crc = crc32(body)
            let offset = UInt32(out.count), size = UInt32(body.count)
            let local: [Data] = [u32(0x04034b50), u16(20), u16(0), u16(0), u16(0), u16(0), u32(crc),
                                 u32(size), u32(size), u16(nameData.count), u16(0), nameData, body]
            local.forEach { out.append($0) }
            let header: [Data] = [u32(0x02014b50), u16(0x031E), u16(20), u16(0), u16(0), u16(0), u16(0), u32(crc),
                                  u32(size), u32(size), u16(nameData.count), u16(0), u16(0),
                                  u16(0), u16(0), u32(0o100644 << 16), u32(offset), nameData]
            header.forEach { central.append($0) }
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        let end: [Data] = [u32(0x06054b50), u16(0), u16(0), u16(entries.count), u16(entries.count),
                           u32(UInt32(central.count)), u32(cdOffset), u16(0)]
        end.forEach { out.append($0) }
        let url = dir("archives").appendingPathComponent(fileName)
        try out.write(to: url)
        return url
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }
}

/// Serves canned HTTP responses to a `URLSession` so catalog tests run offline.
final class StubURLProtocol: URLProtocol {
    struct Response { var status: Int; var headers: [String: String] = [:]; var body: Data }
    private static let lock = NSLock()
    private static var responses: [String: Response] = [:]
    private static var log: [String] = []

    static func set(_ url: String, status: Int = 200, headers: [String: String] = [:], body: Data) {
        lock.lock(); defer { lock.unlock() }
        responses[url] = Response(status: status, headers: headers, body: body)
    }

    static func reset() { lock.lock(); responses = [:]; log = []; lock.unlock() }
    static var requested: [String] { lock.lock(); defer { lock.unlock() }; return log }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let key = request.url?.absoluteString ?? ""
        Self.lock.lock()
        Self.log.append(key)
        let r = Self.responses[key] ?? Response(status: 404, body: Data("not found".utf8))
        Self.lock.unlock()
        let http = HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: r.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
