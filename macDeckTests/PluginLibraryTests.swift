import XCTest
@testable import macDeck

final class PluginLibraryTests: XCTestCase {
    func testScansValidPluginsAndSkipsBroken() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        let fm = FileManager.default
        func add(_ folder: String, _ manifest: String) throws {
            let d = dir.appendingPathComponent(folder)
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try Data(manifest.utf8).write(to: d.appendingPathComponent("manifest.json"))
        }
        try add("com.b.sdPlugin", #"{"Name":"B","Version":"1","CodePath":"i.html","Actions":[]}"#)
        try add("com.a.sdPlugin", #"{"Name":"A","Version":"1","CodePath":"i.html","Actions":[]}"#)
        try add("broken.sdPlugin", "{nope")
        try add("not-a-plugin", #"{"Name":"X"}"#)
        let lib = PluginLibrary(directory: dir)
        XCTAssertEqual(lib.plugins.map(\.uuid), ["com.a", "com.b"])
        XCTAssertEqual(lib.plugin(uuid: "com.b")?.name, "B")
        try fm.removeItem(at: dir.appendingPathComponent("com.b.sdPlugin"))
        lib.reload()
        XCTAssertEqual(lib.plugins.map(\.uuid), ["com.a"])
    }
}
