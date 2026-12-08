import Darwin
import Foundation

/// Cumulative CPU ticks (summed over all cores) since boot.
struct CPUTicks: Equatable {
    var user: UInt64
    var system: UInt64
    var idle: UInt64
    var nice: UInt64

    static func sum(_ cores: [CPUTicks]) -> CPUTicks {
        cores.reduce(CPUTicks(user: 0, system: 0, idle: 0, nice: 0)) {
            CPUTicks(user: $0.user + $1.user, system: $0.system + $1.system, idle: $0.idle + $1.idle, nice: $0.nice + $1.nice)
        }
    }
}

/// The page counts from `vm_statistics64` that make up "Memory Used" in Activity Monitor.
struct MemoryPages: Equatable {
    var `internal`: UInt64
    var purgeable: UInt64
    var wired: UInt64
    var compressed: UInt64
}

enum SystemStats {
    /// Total CPU usage in percent between two samples; nil when no time passed or counters went backwards.
    static func cpuUsage(from a: CPUTicks, to b: CPUTicks) -> Double? {
        guard b.user >= a.user, b.system >= a.system, b.idle >= a.idle, b.nice >= a.nice else { return nil }
        let busy = Double((b.user - a.user) + (b.system - a.system) + (b.nice - a.nice))
        let total = busy + Double(b.idle - a.idle)
        guard total > 0 else { return nil }
        return busy / total * 100
    }

    /// Used RAM in percent: app memory (internal − purgeable) + wired + compressed, like Activity Monitor.
    static func memoryUsage(_ vm: MemoryPages, pageSize: UInt64, physicalMemory: UInt64) -> Double {
        guard physicalMemory > 0 else { return 0 }
        let app = vm.internal > vm.purgeable ? vm.internal - vm.purgeable : 0
        let used = Double(app + vm.wired + vm.compressed) * Double(pageSize)
        return min(max(used / Double(physicalMemory) * 100, 0), 100)
    }

    // MARK: - Live samples

    static func sampleCPUTicks() -> CPUTicks? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info = info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        let cores = (0..<Int(cpuCount)).map { cpu -> CPUTicks in
            func tick(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[cpu * stride + Int(state)])) }
            return CPUTicks(user: tick(CPU_STATE_USER), system: tick(CPU_STATE_SYSTEM),
                            idle: tick(CPU_STATE_IDLE), nice: tick(CPU_STATE_NICE))
        }
        return CPUTicks.sum(cores)
    }

    static func sampleMemoryUsage() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        let pages = MemoryPages(internal: UInt64(stats.internal_page_count), purgeable: UInt64(stats.purgeable_count),
                                wired: UInt64(stats.wire_count), compressed: UInt64(stats.compressor_page_count))
        return memoryUsage(pages, pageSize: UInt64(pageSize), physicalMemory: ProcessInfo.processInfo.physicalMemory)
    }
}
