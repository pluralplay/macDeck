import XCTest
@testable import macDeck

final class LocalizationTests: XCTestCase {
    func strings(_ lang: String) throws -> [String: String] {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: lang))
        return try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
    }

    /// Every L("…") literal in the app sources.
    func codeKeys() throws -> Set<String> {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("macDeck")
        let regex = try NSRegularExpression(pattern: #"\bL\("((?:[^"\\]|\\.)+)"\)"#)
        var keys = Set<String>()
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        for case let url as URL in files where url.pathExtension == "swift" {
            let src = try String(contentsOf: url)
            for m in regex.matches(in: src, range: NSRange(src.startIndex..., in: src)) {
                keys.insert(String(src[Range(m.range(at: 1), in: src)!]).replacingOccurrences(of: "\\\"", with: "\""))
            }
        }
        return keys
    }

    func testEnglishAndRussianHaveSameKeys() throws {
        XCTAssertEqual(Set(try strings("en").keys), Set(try strings("ru").keys))
    }

    func testEveryCodeStringIsTranslated() throws {
        let ru = try strings("ru"), en = try strings("en")
        let keys = try codeKeys()
        XCTAssertGreaterThan(keys.count, 20)
        for k in keys.sorted() {
            XCTAssertNotNil(en[k], "missing en: \(k)")
            XCTAssertNotNil(ru[k], "missing ru: \(k)")
        }
    }
}
