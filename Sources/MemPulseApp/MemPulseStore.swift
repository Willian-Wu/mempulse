import AppKit
import Combine
import Foundation
import MemPulseCore
import SwiftUI

struct StatusBanner: Identifiable, Equatable {
    enum Kind: Equatable {
        case success
        case info
        case warning
        case error
    }

    let id = UUID()
    let kind: Kind
    let title: String
    let detail: String?
}

@MainActor
final class MemPulseStore: ObservableObject {
    // MARK: - Live Telemetry
    @Published private(set) var snapshot: MemorySnapshot?
    @Published private(set) var history = HistoryBuffer(capacity: 60)
    @Published private(set) var telemetry: SystemTelemetrySnapshot?
    @Published private(set) var telemetryHistory = TelemetryHistoryBuffer(capacity: 60)
    @Published private(set) var appGroups: [AppMemoryGroup] = []
    @Published private(set) var isScanningProcesses = false
    @Published private(set) var isOptimizing = false
    @Published private(set) var lastOptimization: OptimizationResult?
    @Published private(set) var audioActivity: AudioActivityState = .idle
    @Published var pendingAudioPurgeWarning: AudioActivityState?
    @Published var isWindowPinnedOnTop = false
    @Published var statusBanner: StatusBanner?

    // MARK: - Safe Cache Cleaner State
    @Published private(set) var cacheItems: [ScannedCacheItem] = []
    @Published var selectedCacheIDs: Set<String> = []
    @Published private(set) var isScanningCaches = false
    @Published private(set) var isCleaningCaches = false
    @Published private(set) var lastCacheScanDate: Date?

    // MARK: - Capabilities & Settings
    @Published private(set) var canRunPasswordlessPurge = false
    @Published private(set) var launchAtLoginEnabled = false
    @Published var refreshIntervalSeconds: Double {
        didSet {
            UserDefaults.standard.set(refreshIntervalSeconds, forKey: Keys.refreshInterval)
            restartPollingLoop()
        }
    }
    @Published var menuBarStyle: MenuBarDisplayStyle {
        didSet {
            UserDefaults.standard.set(menuBarStyle.rawValue, forKey: Keys.menuBarStyle)
        }
    }
    @Published var menuBarMetrics: MenuBarMetricsConfig {
        didSet {
            if let data = try? JSONEncoder().encode(menuBarMetrics) {
                UserDefaults.standard.set(data, forKey: Keys.menuBarMetrics)
            }
        }
    }
    @Published var autoGuardSettings: AutoGuardSettings {
        didSet {
            if let data = try? JSONEncoder().encode(autoGuardSettings) {
                UserDefaults.standard.set(data, forKey: Keys.autoGuardSettings)
            }
            if autoGuardSettings.isEnabled {
                NotificationService.shared.requestAuthorizationIfNeeded()
            }
        }
    }

    @Published var isPopoverVisible = false {
        didSet {
            if isDashboardVisible && !wasDashboardVisible(popover: oldValue, window: isWindowVisible) {
                Task { await refreshAll(includeProcesses: true) }
            }
        }
    }

    @Published var isWindowVisible = false {
        didSet {
            if isDashboardVisible && !wasDashboardVisible(popover: isPopoverVisible, window: oldValue) {
                Task { await refreshAll(includeProcesses: true) }
            }
        }
    }

    var isDashboardVisible: Bool {
        isPopoverVisible || isWindowVisible
    }

    private func wasDashboardVisible(popover: Bool, window: Bool) -> Bool {
        popover || window
    }

    // MARK: - Dependencies
    private let memoryReader: SystemMemoryReader
    private let telemetryReader: SystemTelemetryReader
    private let processScanner: SystemProcessScanner
    private let optimizer: MemoryOptimizer
    private let cacheCleaner: CacheCleaner
    private let launchAgentManager: LaunchAgentManager

    private var pollingTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private var lastAutoGuardTriggerDate: Date?
    private var tickCount = 0

    private enum Keys {
        static let refreshInterval = "mempulse.refreshIntervalSeconds"
        static let menuBarStyle = "mempulse.menuBarStyle"
        static let menuBarMetrics = "mempulse.menuBarMetrics"
        static let autoGuardSettings = "mempulse.autoGuardSettings"
    }

    static let sudoersInstallCommand =
        #"echo '%admin ALL=(ALL) NOPASSWD: /usr/sbin/purge' | sudo tee /etc/sudoers.d/mempulse-purge && sudo chmod 440 /etc/sudoers.d/mempulse-purge"#

    init(
        memoryReader: SystemMemoryReader = SystemMemoryReader(),
        telemetryReader: SystemTelemetryReader = SystemTelemetryReader(),
        processScanner: SystemProcessScanner = SystemProcessScanner(),
        optimizer: MemoryOptimizer = MemoryOptimizer(),
        cacheCleaner: CacheCleaner = CacheCleaner(),
        launchAgentManager: LaunchAgentManager = LaunchAgentManager()
    ) {
        self.memoryReader = memoryReader
        self.telemetryReader = telemetryReader
        self.processScanner = processScanner
        self.optimizer = optimizer
        self.cacheCleaner = cacheCleaner
        self.launchAgentManager = launchAgentManager

        let savedInterval = UserDefaults.standard.double(forKey: Keys.refreshInterval)
        self.refreshIntervalSeconds = savedInterval >= 1 ? savedInterval : 2.0

        if let rawStyle = UserDefaults.standard.string(forKey: Keys.menuBarStyle),
           let parsedStyle = MenuBarDisplayStyle(rawValue: rawStyle) {
            self.menuBarStyle = parsedStyle
        } else {
            self.menuBarStyle = .usedPercent
        }

        if let metricsData = UserDefaults.standard.data(forKey: Keys.menuBarMetrics),
           let decodedMetrics = try? JSONDecoder().decode(MenuBarMetricsConfig.self, from: metricsData) {
            self.menuBarMetrics = decodedMetrics
        } else {
            self.menuBarMetrics = MenuBarMetricsConfig()
        }

        if let data = UserDefaults.standard.data(forKey: Keys.autoGuardSettings),
           let decoded = try? JSONDecoder().decode(AutoGuardSettings.self, from: data) {
            self.autoGuardSettings = decoded
        } else {
            self.autoGuardSettings = AutoGuardSettings()
        }

        self.launchAtLoginEnabled = launchAgentManager.isEnabled

        start()
    }

    func start() {
        Task {
            await checkPasswordlessPurgeCapability()
            await refreshAll(includeProcesses: true)
        }
        restartPollingLoop()
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func restartPollingLoop() {
        pollingTask?.cancel()
        let interval = max(1.0, refreshIntervalSeconds)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self else { break }
                self.tickCount += 1
                // Full process scan runs every tick when popover or main window is open,
                // or every 15 ticks in background to keep CPU overhead near 0%.
                let shouldScanProcesses = self.isDashboardVisible || (self.tickCount % 15 == 0)
                await self.refreshAll(includeProcesses: shouldScanProcesses)
            }
        }
    }

    func refreshAll(includeProcesses: Bool) async {
        let reader = self.memoryReader
        let sysReader = self.telemetryReader
        let (snapshotResult, sysTelemetry): (Result<MemorySnapshot, Error>, SystemTelemetrySnapshot) = await Task.detached(priority: .utility) {
            let memResult = Result { try reader.readSnapshot() }
            let sysSnap = sysReader.readSnapshot()
            return (memResult, sysSnap)
        }.value

        self.telemetry = sysTelemetry
        self.telemetryHistory.append(
            TelemetryHistoryPoint(
                timestamp: sysTelemetry.cpu.timestamp,
                cpuUsagePercent: sysTelemetry.cpu.totalUsagePercent,
                downloadBytesPerSec: sysTelemetry.network.downloadBytesPerSec,
                uploadBytesPerSec: sysTelemetry.network.uploadBytesPerSec
            )
        )

        switch snapshotResult {
        case .success(let newSnapshot):
            self.snapshot = newSnapshot
            self.history.append(snapshot: newSnapshot)
            self.audioActivity = await optimizer.currentAudioActivity()
            await evaluateAutoGuard(with: newSnapshot)
        case .failure(let error):
            showBanner(
                kind: .error,
                title: "读取内存数据失败",
                detail: error.localizedDescription,
                autoDismissSeconds: 5
            )
        }

        if includeProcesses && !isScanningProcesses {
            await refreshProcesses()
        }
    }

    func refreshProcesses() async {
        guard !isScanningProcesses else { return }
        isScanningProcesses = true
        defer { isScanningProcesses = false }

        let runningApps = captureRunningAppsMetadata()
        let scanner = self.processScanner
        let groups = await Task.detached(priority: .utility) {
            scanner.scanAppGroups(runningApps: runningApps)
        }.value

        self.appGroups = groups
    }

    private func captureRunningAppsMetadata() -> [RunningAppMetadata] {
        NSWorkspace.shared.runningApplications.map { app in
            RunningAppMetadata(
                pid: app.processIdentifier,
                localizedName: app.localizedName ?? "",
                bundlePath: app.bundleURL?.path,
                bundleIdentifier: app.bundleIdentifier,
                isRegularApp: app.activationPolicy == .regular
            )
        }
    }

    func toggleWindowPinnedOnTop() {
        isWindowPinnedOnTop.toggle()
        DashboardWindowController.shared.setPinnedOnTop(isWindowPinnedOnTop)
    }

    // MARK: - Safe Cache Cleaner

    func scanCaches() async {
        guard !isScanningCaches else { return }
        isScanningCaches = true
        defer { isScanningCaches = false }

        let cleaner = self.cacheCleaner
        let items = await Task.detached(priority: .utility) {
            cleaner.scanAll()
        }.value

        self.cacheItems = items
        let firstScan = (self.lastCacheScanDate == nil)
        self.lastCacheScanDate = Date()

        if firstScan {
            self.selectedCacheIDs = Set(items.filter(\.spec.defaultSelected).map(\.id))
        } else {
            let validIDs = Set(items.map(\.id))
            self.selectedCacheIDs = self.selectedCacheIDs.intersection(validIDs)
        }
    }

    func cleanSelectedCaches() async {
        guard !isCleaningCaches else { return }
        let targets = cacheItems.filter { selectedCacheIDs.contains($0.id) }
        guard !targets.isEmpty else { return }

        isCleaningCaches = true
        defer { isCleaningCaches = false }

        let cleaner = self.cacheCleaner
        let result = await Task.detached(priority: .userInitiated) {
            cleaner.clean(items: targets)
        }.value

        let freedStr = MemoryFormatters.formatBytes(result.freedBytes)
        let skippedNote = result.skippedEntriesCount > 0 ? "（跳过 \(result.skippedEntriesCount) 个正在占用的文件）" : ""
        showBanner(
            kind: .success,
            title: "缓存清理完成 · 释放 \(freedStr)",
            detail: "已清理 \(result.cleanedTargetsCount) 类目录共 \(result.removedEntriesCount) 项\(skippedNote)",
            autoDismissSeconds: 7
        )

        await scanCaches()
        await refreshAll(includeProcesses: false)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Memory Optimization

    func triggerManualPurge(forceDespiteActiveAudio: Bool = false) async {
        guard !isOptimizing else { return }
        let wasWindowOpen = DashboardWindowController.shared.isWindowOpen
        pendingAudioPurgeWarning = nil
        isOptimizing = true
        defer {
            isOptimizing = false
            if wasWindowOpen {
                DashboardWindowController.shared.bringToFrontIfOpen()
            }
        }

        do {
            let result = try await optimizer.optimize(
                allowInteractiveAuth: true,
                forceDespiteActiveAudio: forceDespiteActiveAudio
            )
            self.lastOptimization = result
            self.snapshot = result.after
            self.history.append(snapshot: result.after)

            let cacheSummary: String
            if result.cachedReleasedBytes > 0 {
                cacheSummary = "缓存释放 \(MemoryFormatters.formatBytes(UInt64(result.cachedReleasedBytes)))"
            } else if result.freeGainBytes > 0 {
                cacheSummary = "新增空闲 \(MemoryFormatters.formatBytes(UInt64(result.freeGainBytes)))"
            } else {
                cacheSummary = "系统缓存已刷新"
            }

            let pressureSummary = "压力 \(result.before.pressurePercent)% → \(result.after.pressurePercent)%"
            let timeStr = String(format: "%.1fs", result.durationSeconds)

            showBanner(
                kind: .success,
                title: "内存缓存已优化",
                detail: "\(cacheSummary) · \(pressureSummary) · 耗时 \(timeStr)",
                autoDismissSeconds: 8
            )

            await refreshProcesses()
        } catch let error as OptimizationError {
            switch error {
            case .audioActiveGuard(let activity):
                self.audioActivity = activity
                self.pendingAudioPurgeWarning = activity
            case .userCancelled:
                showBanner(kind: .info, title: "已取消释放", detail: "未授予管理员权限", autoDismissSeconds: 4)
            default:
                showBanner(kind: .error, title: "释放未完成", detail: error.localizedDescription, autoDismissSeconds: 6)
            }
        } catch {
            showBanner(kind: .error, title: "释放失败", detail: error.localizedDescription, autoDismissSeconds: 6)
        }
    }

    func checkPasswordlessPurgeCapability() async {
        canRunPasswordlessPurge = await optimizer.canRunPasswordlessPurge()
    }

    func copySudoersCommand() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(Self.sudoersInstallCommand, forType: .string)
        showBanner(
            kind: .info,
            title: "已复制配置命令到剪贴板",
            detail: "在终端粘贴执行后，点击「重新检测」即可启用自动免密 purge",
            autoDismissSeconds: 6
        )
    }

    // MARK: - Process Termination

    func terminateGroup(_ group: AppMemoryGroup, force: Bool) async {
        do {
            try ProcessTerminator.terminateGroup(group, force: force)
            let actionLabel = force ? "已强制结束" : "已发送退出请求"
            showBanner(
                kind: .success,
                title: "\(actionLabel)：\(group.displayName)",
                detail: "预计可回收约 \(MemoryFormatters.formatBytes(group.totalFootprintBytes))",
                autoDismissSeconds: 5
            )
            // Wait briefly for OS to reclaim pages before refreshing telemetry.
            try? await Task.sleep(nanoseconds: 650_000_000)
            await refreshAll(includeProcesses: true)
        } catch {
            showBanner(
                kind: .error,
                title: "无法结束 \(group.displayName)",
                detail: error.localizedDescription,
                autoDismissSeconds: 5
            )
        }
    }

    func terminateProcess(_ item: ProcessMemoryItem, force: Bool) async {
        do {
            try ProcessTerminator.terminateProcess(item, force: force)
            showBanner(
                kind: .success,
                title: "已结束子进程 \(item.name) (PID \(item.pid))",
                detail: "占用约 \(MemoryFormatters.formatBytes(item.footprintBytes))",
                autoDismissSeconds: 4
            )
            try? await Task.sleep(nanoseconds: 500_000_000)
            await refreshAll(includeProcesses: true)
        } catch {
            showBanner(
                kind: .error,
                title: "无法结束进程 \(item.pid)",
                detail: error.localizedDescription,
                autoDismissSeconds: 5
            )
        }
    }

    // MARK: - Auto-Guard

    private func evaluateAutoGuard(with snapshot: MemorySnapshot) async {
        let now = Date()
        let decision = AutoGuardEvaluator.evaluate(
            snapshot: snapshot,
            settings: autoGuardSettings,
            lastTriggerDate: lastAutoGuardTriggerDate,
            now: now
        )

        guard case .trigger(let reason) = decision else { return }
        lastAutoGuardTriggerDate = now

        switch autoGuardSettings.mode {
        case .notifyOnly:
            NotificationService.shared.send(
                title: "MemPulse 内存压力提醒",
                body: "\(reason)。可点击菜单栏图标查看高占用应用或释放缓存。"
            )
            showBanner(kind: .warning, title: "自动守护已触发", detail: reason, autoDismissSeconds: 10)

        case .notifyAndAutoPurge:
            guard !isOptimizing else { return }
            isOptimizing = true
            defer { isOptimizing = false }
            do {
                let result = try await optimizer.optimize(
                    allowInteractiveAuth: false,
                    forceDespiteActiveAudio: false
                )
                self.lastOptimization = result
                self.snapshot = result.after
                self.history.append(snapshot: result.after)
                let reclaimed = MemoryFormatters.formatBytes(result.reclaimedSummaryBytes)
                NotificationService.shared.send(
                    title: "MemPulse 已自动释放缓存",
                    body: "\(reason)。已刷新缓存约 \(reclaimed)，当前压力 \(result.after.pressurePercent)%。"
                )
                showBanner(
                    kind: .success,
                    title: "自动守护已执行 purge",
                    detail: "压力 \(result.before.pressurePercent)% → \(result.after.pressurePercent)%",
                    autoDismissSeconds: 8
                )
            } catch OptimizationError.audioActiveGuard(let activity) {
                NotificationService.shared.send(
                    title: "MemPulse 内存压力偏高（音频保护中）",
                    body: "\(reason)。检测到\(activity.summaryDescription)活跃，已跳过自动 purge 以防爆音断麦。"
                )
                showBanner(
                    kind: .warning,
                    title: "已跳过自动 purge（音频保护）",
                    detail: "检测到\(activity.summaryDescription)运行中，建议手动关闭闲置高占用应用",
                    autoDismissSeconds: 8
                )
            } catch {
                NotificationService.shared.send(
                    title: "MemPulse 内存压力偏高",
                    body: "\(reason)。免密 purge 尚未配置，请手动点击菜单栏释放。"
                )
                showBanner(
                    kind: .warning,
                    title: "自动守护提醒",
                    detail: "\(reason)（未配置免密 purge）",
                    autoDismissSeconds: 8
                )
            }
        }
    }

    // MARK: - Launch at Login

    func setLaunchAtLogin(_ enabled: Bool) {
        let executablePath = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ""
        guard !executablePath.isEmpty else { return }
        do {
            try launchAgentManager.setEnabled(enabled, executablePath: executablePath)
            launchAtLoginEnabled = launchAgentManager.isEnabled
            showBanner(
                kind: .info,
                title: enabled ? "已开启登录时自动启动" : "已关闭登录时自动启动",
                detail: nil,
                autoDismissSeconds: 3
            )
        } catch {
            launchAtLoginEnabled = launchAgentManager.isEnabled
            showBanner(
                kind: .error,
                title: "更新开机自启失败",
                detail: error.localizedDescription,
                autoDismissSeconds: 5
            )
        }
    }

    // MARK: - Status Banner Helper

    func showBanner(kind: StatusBanner.Kind, title: String, detail: String?, autoDismissSeconds: Double?) {
        bannerDismissTask?.cancel()
        statusBanner = StatusBanner(kind: kind, title: title, detail: detail)
        if let seconds = autoDismissSeconds {
            bannerDismissTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.statusBanner = nil
            }
        }
    }

    func dismissBanner() {
        bannerDismissTask?.cancel()
        statusBanner = nil
    }
}
