import Foundation
import XCTest
@testable import MemPulseCore

final class MemPulseCoreTests: XCTestCase {
    // MARK: - Memory Snapshot Calculation

    func testComputeSnapshotMatchesActivityMonitorMath() {
        // Real-world Apple Silicon 32 GB sample (16 KB pages)
        let pageSize: UInt64 = 16_384
        let totalBytes: UInt64 = 34_359_738_368 // 32 GiB
        let raw = RawVMStats(
            internalPageCount: 1_005_104,
            purgeableCount: 23_015,
            wireCount: 228_949,
            compressorPageCount: 429_542,
            uncompressedPagesInCompressor: 1_245_302,
            externalPageCount: 363_893,
            freeCount: 23_751,
            speculativeCount: 10_104
        )
        let swap = SwapUsage(
            totalBytes: 4_294_967_296,
            usedBytes: 2_676_294_656,
            freeBytes: 1_618_672_640,
            isEncrypted: true
        )

        let snapshot = SystemMemoryReader.computeSnapshot(
            totalBytes: totalBytes,
            pageSize: pageSize,
            vmStats: raw,
            swap: swap,
            memoryStatusLevel: 66,
            pressureLevel: .normal,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )

        XCTAssertEqual(snapshot.appBytes, (1_005_104 - 23_015) * pageSize)
        XCTAssertEqual(snapshot.wiredBytes, 228_949 * pageSize)
        XCTAssertEqual(snapshot.compressedBytes, 429_542 * pageSize)
        XCTAssertEqual(snapshot.cachedFilesBytes, (363_893 + 23_015) * pageSize)
        XCTAssertEqual(snapshot.freeBytes, (23_751 - 10_104) * pageSize)
        XCTAssertEqual(snapshot.usedBytes, snapshot.appBytes + snapshot.wiredBytes + snapshot.compressedBytes)
        XCTAssertEqual(snapshot.availableBytes, totalBytes - snapshot.usedBytes)
        XCTAssertEqual(snapshot.pressurePercent, 34)
        XCTAssertEqual(snapshot.pressureLevel, .normal)
        XCTAssertGreaterThan(snapshot.compressionRatio, 2.8)
        XCTAssertLessThan(snapshot.compressionRatio, 3.0)
    }

    func testComputeSnapshotHandlesPurgeableExceedingInternalSafely() {
        let raw = RawVMStats(
            internalPageCount: 100,
            purgeableCount: 250,
            wireCount: 50,
            compressorPageCount: 0,
            uncompressedPagesInCompressor: 0,
            externalPageCount: 200,
            freeCount: 10,
            speculativeCount: 20
        )

        let snapshot = SystemMemoryReader.computeSnapshot(
            totalBytes: 1_000_000,
            pageSize: 4096,
            vmStats: raw,
            swap: .zero,
            memoryStatusLevel: nil,
            pressureLevel: .warning
        )

        XCTAssertEqual(snapshot.appBytes, 0)
        XCTAssertEqual(snapshot.freeBytes, 10 * 4096)
        XCTAssertEqual(snapshot.pressureLevel, .warning)
        XCTAssertGreaterThanOrEqual(snapshot.pressurePercent, 0)
        XCTAssertLessThanOrEqual(snapshot.pressurePercent, 100)
    }

    func testLiveSystemMemoryReaderProducesValidSnapshot() throws {
        let reader = SystemMemoryReader()
        let snapshot = try reader.readSnapshot()
        XCTAssertGreaterThan(snapshot.totalBytes, 0)
        XCTAssertGreaterThan(snapshot.usedBytes, 0)
        XCTAssertLessThanOrEqual(snapshot.usedBytes, snapshot.totalBytes)
        XCTAssertEqual(snapshot.usedBytes + snapshot.availableBytes, snapshot.totalBytes)
        XCTAssertTrue((0...100).contains(snapshot.pressurePercent))
    }

    func testLiveProcessScannerReturnsAggregatedGroups() {
        let scanner = SystemProcessScanner(minimumFootprintBytes: 512 * 1024)
        let groups = scanner.scanAppGroups(runningApps: [])
        XCTAssertFalse(groups.isEmpty, "Expected at least one running process group")
        // Verify sorted descending by total footprint
        for idx in 1..<groups.count {
            XCTAssertGreaterThanOrEqual(
                groups[idx - 1].totalFootprintBytes,
                groups[idx].totalFootprintBytes
            )
        }
    }

    // MARK: - App Bundle Grouping

    func testOutermostAppBundlePathHandlesNestedHelpers() {
        XCTAssertEqual(
            AppBundleGrouper.outermostAppBundlePath(
                from: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/158/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
            ),
            "/Applications/Google Chrome.app"
        )

        XCTAssertEqual(
            AppBundleGrouper.outermostAppBundlePath(
                from: "/Applications/WeChat.app/Contents/MacOS/WeChatAppEx.app/Contents/MacOS/WeChatAppEx"
            ),
            "/Applications/WeChat.app"
        )

        XCTAssertEqual(
            AppBundleGrouper.outermostAppBundlePath(
                from: "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend"
            ),
            "/Applications/Xcode.app"
        )

        XCTAssertNil(AppBundleGrouper.outermostAppBundlePath(from: "/usr/local/bin/node"))
        XCTAssertNil(AppBundleGrouper.outermostAppBundlePath(from: ""))
    }

    func testAppBundleGrouperAggregatesHelpersAndProtectsSystemApps() throws {
        let mb: UInt64 = 1024 * 1024
        let processes: [RawProcessInfo] = [
            RawProcessInfo(
                pid: 100, ppid: 1, uid: 501,
                name: "Google Chrome",
                executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                footprintBytes: 300 * mb
            ),
            RawProcessInfo(
                pid: 101, ppid: 100, uid: 501,
                name: "Google Chrome Helper (Renderer)",
                executablePath: "/Applications/Google Chrome.app/Contents/Frameworks/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
                footprintBytes: 450 * mb
            ),
            RawProcessInfo(
                pid: 200, ppid: 1, uid: 501,
                name: "Finder",
                executablePath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
                footprintBytes: 120 * mb
            ),
            RawProcessInfo(
                pid: 300, ppid: 1, uid: 501,
                name: "node",
                executablePath: "/usr/local/bin/node",
                footprintBytes: 210 * mb
            ),
            RawProcessInfo(
                pid: 301, ppid: 300, uid: 501,
                name: "node",
                executablePath: "/usr/local/bin/node",
                footprintBytes: 90 * mb
            ),
            RawProcessInfo(
                pid: 999, ppid: 1, uid: 501,
                name: "MemPulse",
                executablePath: "/Applications/MemPulse.app/Contents/MacOS/MemPulse",
                footprintBytes: 25 * mb
            ),
            RawProcessInfo(
                pid: 400, ppid: 1, uid: 88,
                name: "WindowServer",
                executablePath: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer",
                footprintBytes: 600 * mb
            )
        ]

        let runningApps: [RunningAppMetadata] = [
            RunningAppMetadata(
                pid: 100,
                localizedName: "Google Chrome",
                bundlePath: "/Applications/Google Chrome.app",
                bundleIdentifier: "com.google.Chrome",
                isRegularApp: true
            ),
            RunningAppMetadata(
                pid: 200,
                localizedName: "访达",
                bundlePath: "/System/Library/CoreServices/Finder.app",
                bundleIdentifier: "com.apple.finder",
                isRegularApp: true
            )
        ]

        let groups = AppBundleGrouper.group(
            processes: processes,
            runningApps: runningApps,
            currentPID: 999
        )

        XCTAssertEqual(groups.count, 5)

        // Chrome should be #1 with 750 MB total across 2 processes
        XCTAssertEqual(groups[0].displayName, "Google Chrome")
        XCTAssertEqual(groups[0].totalFootprintBytes, 750 * mb)
        XCTAssertEqual(groups[0].processCount, 2)
        XCTAssertEqual(groups[0].primaryPID, 100)
        XCTAssertFalse(groups[0].isProtected)
        XCTAssertTrue(groups[0].isGUIApp)
        // Child processes sorted descending
        XCTAssertEqual(groups[0].processes.first?.pid, 101)

        // WindowServer is #2 (600 MB) and MUST be protected (uid < 500 + name)
        XCTAssertEqual(groups[1].displayName, "WindowServer")
        XCTAssertTrue(groups[1].isProtected)

        // node aggregated (300 MB) and not protected
        XCTAssertEqual(groups[2].displayName, "node")
        XCTAssertEqual(groups[2].totalFootprintBytes, 300 * mb)
        XCTAssertEqual(groups[2].processCount, 2)
        XCTAssertFalse(groups[2].isProtected)

        // Finder is protected via bundle ID
        let finder = try XCTUnwrap(groups.first(where: { $0.bundleIdentifier == "com.apple.finder" }))
        XCTAssertTrue(finder.isProtected)

        // Self process (MemPulse) is protected
        let selfGroup = try XCTUnwrap(groups.first(where: { $0.primaryPID == 999 }))
        XCTAssertTrue(selfGroup.isProtected)
    }

    // MARK: - History Buffer

    func testHistoryBufferRespectsCapacityAndComputesStats() {
        var buffer = HistoryBuffer(capacity: 3)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<5 {
            buffer.append(
                HistoryPoint(
                    timestamp: base.addingTimeInterval(Double(i * 2)),
                    usedPercent: Double(50 + i * 10),
                    pressurePercent: Double(20 + i * 10),
                    usedBytes: UInt64(i) * 1_000_000,
                    compressedBytes: 0,
                    swapUsedBytes: 0
                )
            )
        }

        XCTAssertEqual(buffer.points.count, 3)
        // Kept last 3: usedPercent = 70, 80, 90
        XCTAssertEqual(buffer.points.first?.usedPercent, 70)
        XCTAssertEqual(buffer.points.last?.usedPercent, 90)
        XCTAssertEqual(buffer.peakUsedPercent, 90)
        XCTAssertEqual(buffer.averageUsedPercent, 80, accuracy: 0.001)
        XCTAssertEqual(buffer.peakPressurePercent, 60)
    }

    // MARK: - AutoGuard Evaluator

    func testAutoGuardEvaluatorThresholdAndCooldown() {
        let now = Date(timeIntervalSince1970: 1_700_001_000)
        let settings = AutoGuardSettings(
            isEnabled: true,
            pressureThresholdPercent: 75,
            triggerOnSystemWarning: true,
            cooldownMinutes: 10,
            mode: .notifyOnly
        )

        let normalLow = makeSnapshot(pressurePercent: 45, pressureLevel: .normal, cachedGB: 4)
        XCTAssertEqual(
            AutoGuardEvaluator.evaluate(snapshot: normalLow, settings: settings, lastTriggerDate: nil, now: now),
            .none
        )

        let highPressure = makeSnapshot(pressurePercent: 80, pressureLevel: .normal, cachedGB: 4)
        if case .trigger(let reason) = AutoGuardEvaluator.evaluate(
            snapshot: highPressure,
            settings: settings,
            lastTriggerDate: nil,
            now: now
        ) {
            XCTAssertTrue(reason.contains("80%"))
        } else {
            XCTFail("Expected trigger at 80% pressure")
        }

        // Within cooldown window (5 mins ago < 10 mins)
        let recent = now.addingTimeInterval(-300)
        XCTAssertEqual(
            AutoGuardEvaluator.evaluate(snapshot: highPressure, settings: settings, lastTriggerDate: recent, now: now),
            .none
        )

        // Past cooldown window (11 mins ago > 10 mins)
        let expired = now.addingTimeInterval(-660)
        if case .trigger = AutoGuardEvaluator.evaluate(
            snapshot: highPressure,
            settings: settings,
            lastTriggerDate: expired,
            now: now
        ) {
            // Expected
        } else {
            XCTFail("Expected trigger after cooldown expires")
        }

        // System warning triggers even if percentage is below threshold
        let systemWarn = makeSnapshot(pressurePercent: 60, pressureLevel: .warning, cachedGB: 4)
        if case .trigger(let reason) = AutoGuardEvaluator.evaluate(
            snapshot: systemWarn,
            settings: settings,
            lastTriggerDate: nil,
            now: now
        ) {
            XCTAssertTrue(reason.contains("偏高"))
        } else {
            XCTFail("Expected trigger on system warning level")
        }

        // Disabled never triggers
        var disabled = settings
        disabled.isEnabled = false
        XCTAssertEqual(
            AutoGuardEvaluator.evaluate(snapshot: highPressure, settings: disabled, lastTriggerDate: nil, now: now),
            .none
        )
    }

    // MARK: - MemoryOptimizer Orchestration

    func testMemoryOptimizerCalculatesBeforeAndAfterDeltas() async throws {
        let before = makeSnapshot(pressurePercent: 52, pressureLevel: .normal, cachedGB: 6.0, freeGB: 0.5)
        let after = makeSnapshot(pressurePercent: 34, pressureLevel: .normal, cachedGB: 2.0, freeGB: 4.5)

        let reader = SequenceMemoryReader(snapshots: [before, after])
        let executor = MockPurgeExecutor(passwordless: true, shouldFail: nil)
        let optimizer = MemoryOptimizer(
            memoryReader: reader,
            purgeExecutor: executor,
            audioDetector: MockAudioActivityDetector(state: .idle),
            settleDelayNanoseconds: 0
        )

        let result = try await optimizer.optimize(allowInteractiveAuth: true)
        XCTAssertTrue(result.usedPasswordlessSudo)
        XCTAssertEqual(result.pressureDrop, 18)
        XCTAssertEqual(result.cachedReleasedBytes, Int64(4 * 1024 * 1024 * 1024))
        XCTAssertEqual(result.freeGainBytes, Int64(4 * 1024 * 1024 * 1024))
        XCTAssertEqual(result.reclaimedSummaryBytes, UInt64(4 * 1024 * 1024 * 1024))
    }

    func testMemoryOptimizerPropagatesCancellationError() async {
        let snap = makeSnapshot(pressurePercent: 50, pressureLevel: .normal, cachedGB: 3.0)
        let reader = SequenceMemoryReader(snapshots: [snap])
        let executor = MockPurgeExecutor(passwordless: false, shouldFail: .userCancelled)
        let optimizer = MemoryOptimizer(
            memoryReader: reader,
            purgeExecutor: executor,
            audioDetector: MockAudioActivityDetector(state: .idle),
            settleDelayNanoseconds: 0
        )

        do {
            _ = try await optimizer.optimize(allowInteractiveAuth: true)
            XCTFail("Expected userCancelled error")
        } catch let error as OptimizationError {
            XCTAssertEqual(error, .userCancelled)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testMemoryOptimizerBlocksPurgeWhenAudioOrMicIsActiveUnlessForced() async throws {
        let before = makeSnapshot(pressurePercent: 55, pressureLevel: .normal, cachedGB: 4.0)
        let after = makeSnapshot(pressurePercent: 35, pressureLevel: .normal, cachedGB: 1.5)
        let activeAudio = AudioActivityState(
            activeInputDevices: ["MacBook Pro麦克风"],
            activeOutputDevices: ["MacBook Pro扬声器"]
        )

        let reader = SequenceMemoryReader(snapshots: [before, after])
        let executor = MockPurgeExecutor(passwordless: true, shouldFail: nil)
        let optimizer = MemoryOptimizer(
            memoryReader: reader,
            purgeExecutor: executor,
            audioDetector: MockAudioActivityDetector(state: activeAudio),
            settleDelayNanoseconds: 0
        )

        // Default call must be blocked to prevent CoreAudio overload / mic glitch
        do {
            _ = try await optimizer.optimize(allowInteractiveAuth: true, forceDespiteActiveAudio: false)
            XCTFail("Expected audioActiveGuard error")
        } catch let error as OptimizationError {
            XCTAssertEqual(error, .audioActiveGuard(activeAudio))
        }

        // Explicit force override proceeds
        let result = try await optimizer.optimize(allowInteractiveAuth: true, forceDespiteActiveAudio: true)
        XCTAssertEqual(result.pressureDrop, 20)
    }

    func testLiveAudioActivityDetectorRunsCleanly() {
        let detector = SystemAudioActivityDetector()
        let state = detector.currentActivity()
        XCTAssertFalse(state.summaryDescription.isEmpty)
    }

    // MARK: - Formatters & LaunchAgentManager

    func testMemoryFormatters() {
        let gb: UInt64 = 1024 * 1024 * 1024
        let mb: UInt64 = 1024 * 1024
        XCTAssertEqual(MemoryFormatters.formatBytes(2 * gb + 512 * mb), "2.50 GB")
        XCTAssertEqual(MemoryFormatters.formatBytes(256 * mb), "256 MB")
        XCTAssertEqual(MemoryFormatters.formatBytes(48 * mb + 512 * 1024), "48.5 MB")
        XCTAssertEqual(MemoryFormatters.formatCompactGB(6 * gb + 900 * mb), "6.9G")
        XCTAssertEqual(MemoryFormatters.formatSignedBytes(Int64(gb)), "+1.00 GB")
        XCTAssertEqual(MemoryFormatters.formatSignedBytes(-Int64(512 * mb)), "-512 MB")
    }

    func testLaunchAgentManagerWriteAndRemove() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MemPulseTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = LaunchAgentManager(
            label: "com.mempulse.test",
            launchAgentsDirectory: tempDir
        )
        XCTAssertFalse(manager.isEnabled)

        try manager.setEnabled(true, executablePath: "/Applications/MemPulse.app/Contents/MacOS/MemPulse")
        XCTAssertTrue(manager.isEnabled)

        let data = try Data(contentsOf: manager.plistURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["Label"] as? String, "com.mempulse.test")
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(
            plist["ProgramArguments"] as? [String],
            ["/Applications/MemPulse.app/Contents/MacOS/MemPulse", "--background"]
        )

        try manager.setEnabled(false, executablePath: "/Applications/MemPulse.app/Contents/MacOS/MemPulse")
        XCTAssertFalse(manager.isEnabled)
    }

    // MARK: - Helpers

    private func makeSnapshot(
        pressurePercent: Int,
        pressureLevel: MemoryPressureLevel,
        cachedGB: Double,
        freeGB: Double = 1.0
    ) -> MemorySnapshot {
        let gb: Double = 1024 * 1024 * 1024
        let total = UInt64(16 * gb)
        let cached = UInt64(cachedGB * gb)
        let free = UInt64(freeGB * gb)
        let used = total > (cached + free) ? (total - cached - free) : 0
        return MemorySnapshot(
            timestamp: Date(),
            totalBytes: total,
            appBytes: used / 2,
            wiredBytes: used / 4,
            compressedBytes: used - (used / 2) - (used / 4),
            storedInCompressorBytes: used / 2,
            cachedFilesBytes: cached,
            purgeableBytes: cached / 4,
            freeBytes: free,
            usedBytes: used,
            availableBytes: total - used,
            swap: .zero,
            pressureLevel: pressureLevel,
            pressurePercent: pressurePercent
        )
    }
}

private final class SequenceMemoryReader: MemoryReading, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [MemorySnapshot]
    private var index = 0

    init(snapshots: [MemorySnapshot]) {
        self.snapshots = snapshots
    }

    func readSnapshot() throws -> MemorySnapshot {
        lock.lock()
        defer { lock.unlock() }
        let snap = snapshots[min(index, snapshots.count - 1)]
        index += 1
        return snap
    }
}

private struct MockPurgeExecutor: PurgeExecuting {
    let passwordless: Bool
    let shouldFail: OptimizationError?

    func canRunPasswordlessPurge() async -> Bool {
        passwordless
    }

    func runPurge(allowInteractiveAuth: Bool) async throws -> Bool {
        if let err = shouldFail {
            throw err
        }
        return passwordless
    }
}

private struct MockAudioActivityDetector: AudioActivityDetecting {
    let state: AudioActivityState

    func currentActivity() -> AudioActivityState {
        state
    }
}
