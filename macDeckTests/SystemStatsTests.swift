import XCTest
@testable import macDeck

final class SystemStatsTests: XCTestCase {
    func testCPUUsageFromTickDeltas() {
        let a = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let b = CPUTicks(user: 200, system: 100, idle: 1000, nice: 0)
        XCTAssertEqual(SystemStats.cpuUsage(from: a, to: b)!, 50, accuracy: 0.001)
    }

    func testCPUUsageCountsNiceAsBusy() {
        let a = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let b = CPUTicks(user: 10, system: 0, idle: 70, nice: 20)
        XCTAssertEqual(SystemStats.cpuUsage(from: a, to: b)!, 30, accuracy: 0.001)
    }

    func testCPUUsageWithoutElapsedTicksIsUnknown() {
        let a = CPUTicks(user: 5, system: 5, idle: 5, nice: 5)
        XCTAssertNil(SystemStats.cpuUsage(from: a, to: a))
    }

    func testCPUUsageWithCounterGoingBackwardsIsUnknown() {
        let a = CPUTicks(user: 500, system: 50, idle: 850, nice: 0)
        let b = CPUTicks(user: 10, system: 100, idle: 1000, nice: 0)
        XCTAssertNil(SystemStats.cpuUsage(from: a, to: b))
    }

    func testCPUTicksSumAcrossCores() {
        let total = CPUTicks.sum([CPUTicks(user: 1, system: 2, idle: 3, nice: 4), CPUTicks(user: 10, system: 20, idle: 30, nice: 40)])
        XCTAssertEqual(total, CPUTicks(user: 11, system: 22, idle: 33, nice: 44))
    }

    func testMemoryUsageIsAppPlusWiredPlusCompressed() {
        // 16 KiB pages, 1 GiB total = 65536 pages.
        let vm = MemoryPages(internal: 20000, purgeable: 4000, wired: 8000, compressed: 4768)
        // (20000 - 4000 + 8000 + 4768) = 28768 pages of 65536 = 43.896 %.
        XCTAssertEqual(SystemStats.memoryUsage(vm, pageSize: 16384, physicalMemory: 1 << 30), 28768.0 / 65536 * 100, accuracy: 0.001)
    }

    func testMemoryUsageIsClamped() {
        let vm = MemoryPages(internal: 100, purgeable: 200, wired: 0, compressed: 0)
        XCTAssertEqual(SystemStats.memoryUsage(vm, pageSize: 4096, physicalMemory: 4096 * 100), 0)
        let big = MemoryPages(internal: 1000, purgeable: 0, wired: 0, compressed: 0)
        XCTAssertEqual(SystemStats.memoryUsage(big, pageSize: 4096, physicalMemory: 4096 * 100), 100)
        XCTAssertEqual(SystemStats.memoryUsage(big, pageSize: 4096, physicalMemory: 0), 0)
    }

    func testLiveSamplesAreSane() throws {
        let t1 = try XCTUnwrap(SystemStats.sampleCPUTicks())
        XCTAssertGreaterThan(t1.user + t1.system + t1.idle + t1.nice, 0)
        let mem = try XCTUnwrap(SystemStats.sampleMemoryUsage())
        XCTAssertGreaterThan(mem, 0)
        XCTAssertLessThanOrEqual(mem, 100)
    }
}
