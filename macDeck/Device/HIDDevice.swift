import Foundation
import IOKit.hid

/// One opened HID device. Writes are synchronous: call them from the manager's serial queue.
final class HIDDevice {
    let device: IOHIDDevice
    let model: DeviceModel
    var onReport: (([UInt8]) -> Void)?
    private let inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: MiraboxProtocol.reportSize)

    init(device: IOHIDDevice, model: DeviceModel) {
        self.device = device
        self.model = model
    }

    deinit { inputBuffer.deallocate() }

    var serialNumber: String? { IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String }

    func open() -> IOReturn {
        let r = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard r == kIOReturnSuccess else { return r }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, inputBuffer, MiraboxProtocol.reportSize, { ctx, _, _, _, _, report, length in
            guard let ctx = ctx else { return }
            let me = Unmanaged<HIDDevice>.fromOpaque(ctx).takeUnretainedValue()
            me.onReport?(Array(UnsafeBufferPointer(start: report, count: length)))
        }, ctx)
        return r
    }

    func close() {
        IOHIDDeviceRegisterInputReportCallback(device, inputBuffer, MiraboxProtocol.reportSize, nil, nil)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    @discardableResult
    func write(_ report: [UInt8]) -> Bool {
        let r = report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count)
        }
        if r != kIOReturnSuccess { NSLog("macDeck: HID write failed 0x%08x", r) }
        return r == kIOReturnSuccess
    }
}
