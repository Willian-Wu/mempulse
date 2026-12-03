import Darwin
import Foundation
import XCTest
@testable import MemPulseCore

final class SystemTelemetryAndCacheTests: XCTestCase {
    // MARK: - CPU Telemetry

    func testCPUUsageCalculationFromCoreTicks() {
        let prev = [
            CoreTicks(user: 100, system: 50, idle: 850, nice: 0),
            CoreTicks(user: 200, system: 100, idle: 700, nice: 0)
        ]
        // Core 0: +20 user, +10 sys, +70 idle => 30%
        // Core 1: +50 user, +20 sys, +30 idle => 70%
        // Total: 70 user, 30 sys, 100 idle => 50% total (35% user, 15% sys)
        let curr = [
            CoreTicks(user: 120, system: 60, idle: 920, nice: 0),
            CoreTicks(user: 250, system: 120, idle: 730, nice: 0)
        ]

        let snap = SystemCPUReader.computeSnapshot(
            previousTicks: prev,
            currentTicks: curr,
            chipName: "Apple M5",
            loadAverages: (2.5, 2.1, 1.8),
            thermalLevel: .nominal
        )

        XCTAssertEqual(snap.chipName, "Apple M5")
        XCTAssertEqual(snap.coreCount, 2)
        XCTAssertEqual(snap.totalUsagePercent, 50.0, accuracy: 0.01)
        XCTAssertEqual(snap.userUsagePercent, 35.0, accuracy: 0.01)
        XCTAssertEqual(snap.systemUsagePercent, 15.0, accuracy: 0.01)
        XCTAssertEqual(snap.perCoreUsagePercent.count, 2)
        XCTAssertEqual(snap.perCoreUsagePercent[0], 30.0, accuracy: 0.01)
        XCTAssertEqual(snap.perCoreUsagePercent[1], 70.0, accuracy: 0.01)
        XCTAssertEqual(snap.loadAverage1m, 2.5, accuracy: 0.01)
    }

    func testLiveCPUReaderProducesValidPerCoreData() {
        let reader = SystemCPUReader()
        _ = reader.readSnapshot() // baseline ticks
        usleep(40_000)
        let snap = reader.readSnapshot()
        XCTAssertGreaterThan(snap.coreCount, 0)
        XCTAssertEqual(snap.perCoreUsagePercent.count, snap.coreCount)
        XCTAssertFalse(snap.chipName.isEmpty)
        XCTAssertTrue((0...100).contains(snap.totalUsagePercent))
    }

    // MARK: - Network Telemetry

    func testNetworkRateAndWrapAroundDelta() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(2.0)

        let prev = RawNetworkCounters(
            timestamp: t0,
            primaryInterface: "en0",
            localIPAddress: "192.168.1.10",
            rxBytes: 1_000_000,
            txBytes: 500_000
        )
        let curr = RawNetworkCounters(
            timestamp: t1,
            primaryInterface: "en0",
            localIPAddress: "192.168.1.10",
            rxBytes: 3_000_000,
            txBytes: 900_000
        )

        let rates = SystemNetworkReader.computeRates(previous: prev, current: curr)
        XCTAssertEqual(rates.downloadBytesPerSec, 1_000_000, accuracy: 1.0)
        XCTAssertEqual(rates.uploadBytesPerSec, 200_000, accuracy: 1.0)

        // 32-bit counter wrap-around
        let wrapped = SystemNetworkReader.counterDelta(
            previous: UInt64(UInt32.max) - 99,
            current: 200
        )
        XCTAssertEqual(wrapped, 300)
    }

    func testNetworkInterfaceFilteringExcludesVirtualAndLoopback() {
        let upRunning = UInt32(IFF_UP | IFF_RUNNING)
        XCTAssertTrue(SystemNetworkReader.isPhysicalTrafficInterface("en0", flags: upRunning))
        XCTAssertTrue(SystemNetworkReader.isPhysicalTrafficInterface("en7", flags: upRunning))
        XCTAssertFalse(SystemNetworkReader.isPhysicalTrafficInterface("lo0", flags: upRunning | UInt32(IFF_LOOPBACK)))
        XCTAssertFalse(SystemNetworkReader.isPhysicalTrafficInterface("utun3", flags: upRunning))
        XCTAssertFalse(SystemNetworkReader.isPhysicalTrafficInterface("awdl0", flags: upRunning))
        XCTAssertFalse(SystemNetworkReader.isPhysicalTrafficInterface("en0", flags: UInt32(IFF_UP))) // not running
    }

    func testNetworkRateFormatters() {
        XCTAssertEqual(MemoryFormatters.formatNetworkRate(512), "512 B/s")
        XCTAssertEqual(MemoryFormatters.formatNetworkRate(25.5 * 1024), "25.5 KB/s")
        XCTAssertEqual(MemoryFormatters.formatNetworkRate(240 * 1024), "240 KB/s")
        XCTAssertEqual(MemoryFormatters.formatNetworkRate(2.5 * 1024 * 1024), "2.50 MB/s")
        XCTAssertEqual(MemoryFormatters.formatCompactNetworkRate(1.5 * 1024 * 1024), "1.5M")
        XCTAssertEqual(MemoryFormatters.formatCompactNetworkRate(84 * 1024), "84K")
    }

    // MARK: - Disk & Battery Telemetry

    func testLiveDiskAndBatteryReaders() {
        let disk = SystemDiskReader().readRootDiskSnapshot()
        XCTAssertGreaterThan(disk.totalBytes, 0)
        XCTAssertLessThanOrEqual(disk.usedBytes, disk.totalBytes)
        XCTAssertFalse(disk.volumeName.isEmpty)

        // On laptop Macs battery is present; on desktops nil is allowed.
        if let battery = SystemBatteryReader().readSnapshot() {
            XCTAssertTrue((0...100).contains(battery.percentage))
            if let health = battery.healthPercent {
                XCTAssertTrue((1...100).contains(health))
            }
        }

        let parsedTemp = SystemBatteryReader.parseSmartBatteryTemperature(rawValue: 3014)
        XCTAssertNotNil(parsedTemp)
        XCTAssertEqual(parsedTemp ?? 0, 30.14, accuracy: 0.01)
        XCTAssertNil(SystemBatteryReader.parseSmartBatteryTemperature(rawValue: 0))
    }

    // MARK: - Safe Cache Cleaner

    func testCacheCleanerScansAndCleansSafelyInTempSandbox() throws {
        let fm = FileManager.default
        let fakeHome = fm.temporaryDirectory
            .appendingPathComponent("MemPulseCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: fakeHome) }

        let cacheA = fakeHome.appendingPathComponent("Library/Caches/TestToolA", isDirectory: true)
        let cacheB = fakeHome.appendingPathComponent("Library/Caches/TestToolB", isDirectory: true)
        let nestedDir = cacheA.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheB, withIntermediateDirectories: true)

        try Data(repeating: 0xAB, count: 64 * 1024).write(to: nestedDir.appendingPathComponent("blob.bin"))
        try Data(repeating: 0xCD, count: 16 * 1024).write(to: cacheB.appendingPathComponent("small.bin"))

        let specs = [
            CacheTargetSpec(id: "a", name: "Tool A", category: .developer, detail: "A", relativePath: "Library/Caches/TestToolA"),
            CacheTargetSpec(id: "b", name: "Tool B", category: .browser, detail: "B", relativePath: "Library/Caches/TestToolB"),
            CacheTargetSpec(id: "missing", name: "Missing", category: .system, detail: "M", relativePath: "Library/Caches/DoesNotExist")
        ]

        let cleaner = CacheCleaner(homeDirectory: fakeHome, specs: specs)
        let scanned = cleaner.scanAll()

        XCTAssertEqual(scanned.count, 2)
        // Sorted descending by size
        XCTAssertEqual(scanned[0].id, "a")
        XCTAssertEqual(scanned[1].id, "b")
        XCTAssertGreaterThan(scanned[0].sizeBytes, scanned[1].sizeBytes)

        // Safety checks reject top-level or out-of-home paths
        XCTAssertFalse(cleaner.isSafeTargetDirectory(fakeHome.path, insideHome: fakeHome.path))
        XCTAssertFalse(cleaner.isSafeTargetDirectory(fakeHome.appendingPathComponent("Library/Caches").path, insideHome: fakeHome.path))
        XCTAssertFalse(cleaner.isSafeTargetDirectory("/tmp/outside", insideHome: fakeHome.path))
        XCTAssertTrue(cleaner.isSafeTargetDirectory(cacheA.path, insideHome: fakeHome.path))

        // Clean only Tool A
        let result = cleaner.clean(items: [scanned[0]])
        XCTAssertGreaterThan(result.freedBytes, 0)
        XCTAssertEqual(result.cleanedTargetsCount, 1)
        XCTAssertGreaterThanOrEqual(result.removedEntriesCount, 1)
        // Target directory itself remains intact, just emptied; Tool B untouched
        XCTAssertTrue(fm.fileExists(atPath: cacheA.path))
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: cacheA.path))?.count, 0)
        XCTAssertTrue(fm.fileExists(atPath: cacheB.appendingPathComponent("small.bin").path))
    }
}
