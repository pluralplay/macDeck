import XCTest
import SwiftUI
@testable import macDeck

final class ZZSnapshotTests: XCTestCase {
    func testSnapshotEditor() throws {
        guard let out = ProcessInfo.processInfo.environment["MACDECK_SNAP_DIR"] else { throw XCTSkip("snapshot only") }
        var windows: [NSWindow] = []
        var ids = ""
        for style in [KeyStyle.picture, .iconAndText] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
            let store = ProfileStore(directory: dir)
            let pos = KeyPosition(row: 0, col: 0)
            store.update(key: pos, store.key(at: pos)!.switching(to: style))
            let device = DeviceManager()
            let screens = ScreenDataSource(store: store, observeWorkspace: false)
            let view = NSHostingView(rootView: EditorView(store: store, device: device, screens: screens, runAction: { _ in })
                .frame(width: 1000, height: 760))
            view.frame = NSRect(x: 0, y: 0, width: 1000, height: 760)
            let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1000, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = view
            w.orderFrontRegardless()
            windows.append(w)
            ids += "\(style.rawValue) \(w.windowNumber)\n"
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        try ids.write(toFile: out + "/ids.txt", atomically: true, encoding: .utf8)
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        windows.forEach { $0.orderOut(nil) }
    }

    func testSnapshotEditorInFolder() throws {
        guard let out = ProcessInfo.processInfo.environment["MACDECK_SNAP_DIR"] else { throw XCTSkip("snapshot only") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
        let store = ProfileStore(directory: dir)
        let f = store.createFolder(named: "OBS")
        store.update(key: KeyPosition(index: 3), ActionPalette.folderKey(id: f, title: "OBS"))
        store.openFolder(f)
        let sub = store.createFolder(named: "Scenes")
        store.update(key: KeyPosition(index: 2), ActionPalette.folderKey(id: sub, title: "Scenes"))
        store.update(key: KeyPosition(index: 6), KeyConfig(title: "Mic", symbol: "mic.fill", action: .hotkey(Hotkey(keyCode: 0, modifiers: 0))))
        store.openFolder(sub)
        let view = NSHostingView(rootView: EditorView(store: store, device: DeviceManager(), screens: ScreenDataSource(store: store, observeWorkspace: false),
                                                      runAction: { _ in }).frame(width: 1000, height: 760))
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 760)
        let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1000, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = view
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        try "folder \(w.windowNumber)\n".write(toFile: out + "/ids-folder.txt", atomically: true, encoding: .utf8)
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        w.orderOut(nil)
    }

    func testSnapshotEditorMacro() throws {
        guard let out = ProcessInfo.processInfo.environment["MACDECK_SNAP_DIR"] else { throw XCTSkip("snapshot only") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
        let store = ProfileStore(directory: dir)
        let mic = store.key(at: KeyPosition(index: 5))!.id
        store.update(key: KeyPosition(index: 0), KeyConfig(title: "Stream", symbol: "square.stack.3d.down.right.fill",
            action: .multi([.key(mic), .pause(milliseconds: 500), .action(.text("Hello")), .key(UUID())])))
        let view = NSHostingView(rootView: EditorView(store: store, device: DeviceManager(), screens: ScreenDataSource(store: store, observeWorkspace: false),
                                                      runAction: { _ in }).frame(width: 1000, height: 900))
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 900)
        let w = NSWindow(contentRect: NSRect(x: 100, y: 50, width: 1000, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = view
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        try "macro \(w.windowNumber)\n".write(toFile: out + "/ids-macro.txt", atomically: true, encoding: .utf8)
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        w.orderOut(nil)
    }

    func testSnapshotSettings() throws {
        guard let out = ProcessInfo.processInfo.environment["MACDECK_SNAP_DIR"] else { throw XCTSkip("snapshot only") }
        let store = ProfileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)"))
        let size = NSSize(width: 460, height: AppDelegate.settingsHeight)
        let view = NSHostingView(rootView: SettingsView(store: store, device: DeviceManager(), updater: AppUpdater(startingUpdater: false)))
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: 100, y: 100), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = view
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        try "settings \(w.windowNumber) \(Int(view.fittingSize.height))\n".write(toFile: out + "/ids-settings.txt", atomically: true, encoding: .utf8)
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        w.orderOut(nil)
    }

    func testSnapshotColorPicker() throws {
        guard let out = ProcessInfo.processInfo.environment["MACDECK_SNAP_DIR"] else { throw XCTSkip("snapshot only") }
        var color = RGBColor(hex: "#1E90FF")!
        let binding = Binding(get: { color }, set: { color = $0 })
        let view = NSHostingView(rootView: ColorPickerPopover(color: binding).fixedSize())
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: 100, y: 100), size: view.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = view
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        try "color \(w.windowNumber)\n".write(toFile: out + "/ids-color.txt", atomically: true, encoding: .utf8)
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        w.orderOut(nil)
    }
}
