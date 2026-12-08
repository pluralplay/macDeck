import XCTest
@testable import macDeck

final class ScreenWidgetsTests: XCTestCase {
    let icons = URL(fileURLWithPath: "/tmp/icons")
    let utc = TimeZone(identifier: "UTC")!

    /// 2026-12-09 (a Wednesday) at the given UTC time.
    func date(_ h: Int, _ m: Int) -> Date {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 9; c.hour = h; c.minute = m
        var cal = Calendar(identifier: .gregorian); cal.timeZone = utc
        return cal.date(from: c)!
    }

    func ctx(_ locale: String = "en_US", now: Date? = nil, page: Int = 0, pages: Int = 1, name: String = "Main",
             cpu: Double? = nil, memory: Double? = nil, app: String? = nil) -> ScreenContext {
        ScreenContext(now: now ?? date(9, 5), locale: Locale(identifier: locale), timeZone: utc,
                      pageIndex: page, pageCount: pages, pageName: name, cpu: cpu, memory: memory,
                      frontmostAppPath: app, iconsDirectory: icons)
    }

    func testTimeIsAlways24Hour() {
        XCTAssertEqual(ScreenWidgets.content(.time, ctx("en_US", now: date(9, 5))), .lines(["09:05"]))
        XCTAssertEqual(ScreenWidgets.content(.time, ctx("en_US", now: date(21, 30))), .lines(["21:30"]))
        XCTAssertEqual(ScreenWidgets.content(.time, ctx("ru_RU", now: date(0, 0))), .lines(["00:00"]))
    }

    func testDateIsWeekdayThenDayAndMonth() {
        XCTAssertEqual(ScreenWidgets.content(.date, ctx("ru_RU")), .lines(["Ср", "9 дек."]))
        XCTAssertEqual(ScreenWidgets.content(.date, ctx("en_US")), .lines(["Wed", "Dec 9"]))
    }

    func testPageShowsNumberAndName() {
        XCTAssertEqual(ScreenWidgets.content(.page, ctx(page: 1, pages: 3, name: "Code")), .page(counter: "2/3", name: "Code"))
        XCTAssertEqual(ScreenWidgets.content(.page, ctx(page: 2, pages: 3, name: "")),
                       .page(counter: "3/3", name: String(format: L("Page %d"), 3)))
    }

    func testGauges() {
        XCTAssertEqual(ScreenWidgets.content(.cpu, ctx(cpu: 37.6)), .gauge(label: L("CPU"), value: "38%", fraction: 0.376))
        XCTAssertEqual(ScreenWidgets.content(.cpu, ctx(cpu: nil)), .gauge(label: L("CPU"), value: "—", fraction: nil))
        XCTAssertEqual(ScreenWidgets.content(.memory, ctx(memory: 50)), .gauge(label: L("RAM"), value: "50%", fraction: 0.5))
    }

    func testTextPictureAndBlank() {
        XCTAssertEqual(ScreenWidgets.content(.text("Hello"), ctx()), .text("Hello"))
        XCTAssertEqual(ScreenWidgets.content(.text("  "), ctx()), .blank)
        XCTAssertEqual(ScreenWidgets.content(.picture(file: "a.png"), ctx()), .picture(icons.appendingPathComponent("a.png")))
        XCTAssertEqual(ScreenWidgets.content(.picture(file: ""), ctx()), .blank)
        XCTAssertEqual(ScreenWidgets.content(.none, ctx()), .blank)
    }

    func testCurrentApp() {
        XCTAssertEqual(ScreenWidgets.content(.currentApp, ctx(app: "/Applications/Safari.app")), .appIcon(path: "/Applications/Safari.app"))
        XCTAssertEqual(ScreenWidgets.content(.currentApp, ctx(app: nil)), .blank)
    }

    func testWidgetAtIndexDefaultsToNone() {
        XCTAssertEqual(ScreenWidgets.widget(at: 1, in: [.time, .cpu]), .cpu)
        XCTAssertEqual(ScreenWidgets.widget(at: 2, in: [.time, .cpu]), ScreenWidget.none)
    }

    func testWhatTheScreensNeed() {
        XCTAssertTrue(ScreenWidgets.needsStats([.time, .cpu]))
        XCTAssertTrue(ScreenWidgets.needsStats([.memory]))
        XCTAssertFalse(ScreenWidgets.needsStats(Profile.defaultScreens))
        // Only the screens the device has count.
        XCTAssertFalse(ScreenWidgets.needsStats([.time, .date, .page, .cpu], screenCount: 3))
        XCTAssertTrue(ScreenWidgets.needsFrontmostApp([.currentApp]))
        XCTAssertFalse(ScreenWidgets.needsFrontmostApp([.cpu]))
    }

    func testWidgetKinds() {
        XCTAssertEqual(ScreenWidgetKind(.text("x")), .text)
        XCTAssertEqual(ScreenWidgetKind(.picture(file: "a")), .picture)
        XCTAssertEqual(ScreenWidgetKind.text.defaultWidget, .text(""))
        XCTAssertNil(ScreenWidgetKind.picture.defaultWidget.pictureFile)
        for k in ScreenWidgetKind.allCases {
            XCTAssertEqual(ScreenWidgetKind(k.defaultWidget), k)
            XCTAssertFalse(k.title.isEmpty)
        }
    }
}
