import AppKit
import IOKit.hid

/// Finds, opens and talks to the Stream Dock. All public API is main-thread; HID writes run on a serial queue.
final class DeviceManager: ObservableObject {
    enum State: Equatable {
        case disconnected
        case blockedByVendorApp
        case connected(name: String)
    }

    static let vendorBundleID = "com.mirabox.streamdock"

    @Published private(set) var state: State = .disconnected
    var onKeyPress: ((KeyPosition) -> Void)?
    var onConnect: (() -> Void)?

    private(set) var model: DeviceModel = .streamDock293S
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let queue = DispatchQueue(label: "macDeck.hid")
    private var current: HIDDevice?
    private var pendingDevice: IOHIDDevice?
    private var keepAlive: Timer?
    private var observers: [NSObjectProtocol] = []

    var isConnected: Bool { if case .connected = state { return true } else { return false } }

    func start() {
        let matches = DeviceModel.all.map { [kIOHIDVendorIDKey: $0.vendorID, kIOHIDProductIDKey: $0.productID] as [String: Any] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<DeviceManager>.fromOpaque(ctx!).takeUnretainedValue().deviceAppeared(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<DeviceManager>.fromOpaque(ctx!).takeUnretainedValue().deviceRemoved(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))

        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard Self.isVendor(n) else { return }
            self?.vendorAppLaunched()
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard Self.isVendor(n) else { return }
            // Give the vendor app a moment to release the device.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.retryPending() }
        })
    }

    static var isVendorAppRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: vendorBundleID).isEmpty
    }

    private static func isVendor(_ n: Notification) -> Bool {
        (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == vendorBundleID
    }

    static func quitVendorApp() {
        NSRunningApplication.runningApplications(withBundleIdentifier: vendorBundleID).forEach { $0.terminate() }
    }

    // MARK: - Connection lifecycle

    private func deviceAppeared(_ device: IOHIDDevice) {
        guard current == nil else { return }
        pendingDevice = device
        if Self.isVendorAppRunning {
            state = .blockedByVendorApp
            return
        }
        open(device)
    }

    private func open(_ device: IOHIDDevice) {
        let vid = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
        let pid = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        guard let model = DeviceModel.all.first(where: { $0.vendorID == vid && $0.productID == pid }) else { return }
        let dev = HIDDevice(device: device, model: model)
        let r = dev.open()
        guard r == kIOReturnSuccess else {
            NSLog("macDeck: cannot open device 0x%08x", r)
            state = Self.isVendorAppRunning ? .blockedByVendorApp : .disconnected
            return
        }
        dev.onReport = { [weak self] report in
            guard let self = self, let code = MiraboxProtocol.parseKeyCode(report),
                  let pos = self.model.position(forKeyCode: code) else { return }
            self.onKeyPress?(pos)
        }
        self.model = model
        current = dev
        pendingDevice = nil
        state = .connected(name: model.name)
        send([MiraboxProtocol.wake()])
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.send([MiraboxProtocol.keepAlive()]) }
        RunLoop.main.add(timer, forMode: .common)
        keepAlive = timer
        onConnect?()
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        if pendingDevice === device { pendingDevice = nil }
        guard let cur = current, cur.device === device else { return }
        teardown()
        state = .disconnected
    }

    private func teardown() {
        keepAlive?.invalidate(); keepAlive = nil
        if let cur = current { queue.sync { cur.close() } }
        current = nil
    }

    private func vendorAppLaunched() {
        guard let cur = current else { return }
        pendingDevice = cur.device
        teardown()
        state = .blockedByVendorApp
    }

    private func retryPending() {
        guard current == nil else { return }
        if Self.isVendorAppRunning { state = .blockedByVendorApp; return }
        if let dev = pendingDevice { open(dev) } else if state == .blockedByVendorApp { state = .disconnected }
    }

    // MARK: - Output

    private func send(_ reports: [[UInt8]]) {
        guard let dev = current else { return }
        queue.async { for r in reports where !dev.write(r) { break } }
    }

    func setKey(_ pos: KeyPosition, jpeg: Data) {
        send(MiraboxProtocol.imageReports(slot: model.slot(for: pos), jpeg: jpeg))
    }

    func setScreen(_ index: Int, jpeg: Data) {
        send(MiraboxProtocol.imageReports(slot: model.screenSlot(index), jpeg: jpeg))
    }

    func clearAll() { send([MiraboxProtocol.clear(slot: nil)]) }
    func flush() { send([MiraboxProtocol.flush()]) }
    func setBrightness(_ percent: Int) { send([MiraboxProtocol.brightness(percent)]) }

    /// Writes the boot logo into the device's flash, then redraws the current page.
    func uploadBootLogo(_ bgr: Data, progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) {
        guard let dev = current else { completion(false); return }
        let reports = MiraboxProtocol.bootLogoReports(bgr: bgr)
        queue.async { [weak self] in
            var ok = true
            for (i, r) in reports.enumerated() {
                if !dev.write(r) { ok = false; break }
                if i % 64 == 0 { let p = Double(i) / Double(reports.count); DispatchQueue.main.async { progress(p) } }
            }
            // The device acknowledges after storing; give it a moment before drawing keys again.
            Thread.sleep(forTimeInterval: 1.0)
            dev.write(MiraboxProtocol.wake())
            DispatchQueue.main.async {
                progress(1)
                completion(ok)
                if ok { self?.onConnect?() }
            }
        }
    }

    /// Shows the stored boot logo for a few seconds, then returns to the current page.
    func previewBootLogo(seconds: TimeInterval = 4) {
        guard isConnected else { return }
        send([MiraboxProtocol.clear(slot: nil), MiraboxProtocol.disconnect()])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self = self, self.isConnected else { return }
            self.send([MiraboxProtocol.wake()])
            self.onConnect?()
        }
    }

    /// Blanks the device and hands it back to its idle logo. Blocks until written.
    func shutdown() {
        guard let dev = current else { return }
        keepAlive?.invalidate()
        queue.sync {
            dev.write(MiraboxProtocol.clear(slot: nil))
            dev.write(MiraboxProtocol.disconnect())
        }
        teardown()
        state = .disconnected
    }
}
