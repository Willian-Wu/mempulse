import AppKit
import MemPulseCore
import SwiftUI

enum PopoverTab: String, CaseIterable, Identifiable {
    case memory = "内存"
    case system = "系统"
    case cleaner = "清理"
    case settings = "设置"

    var id: String { rawValue }

    static let primaryTabs: [PopoverTab] = [.memory, .system, .cleaner]

    var systemImage: String {
        switch self {
        case .memory: return "memorychip"
        case .system: return "cpu"
        case .cleaner: return "trash"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct DashboardPopoverView: View {
    @ObservedObject var store: MemPulseStore
    var isStandaloneWindow: Bool = false
    @State private var activeTab: PopoverTab = .memory
    @State private var lastPrimaryTab: PopoverTab = .memory

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.6)
            tabBar
            Divider().opacity(0.45)

            if let banner = store.statusBanner {
                bannerView(banner)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            Group {
                switch activeTab {
                case .memory:
                    monitorContent
                case .system:
                    SystemOverviewView(store: store) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeTab = .cleaner
                            lastPrimaryTab = .cleaner
                        }
                    }
                case .cleaner:
                    CacheCleanerView(store: store)
                case .settings:
                    SettingsView(store: store)
                        .padding(.top, 10)
                }
            }
        }
        .frame(
            minWidth: isStandaloneWindow ? 400 : 400,
            idealWidth: isStandaloneWindow ? 420 : 400,
            maxWidth: isStandaloneWindow ? .infinity : 400,
            minHeight: isStandaloneWindow ? 520 : 610,
            idealHeight: isStandaloneWindow ? 640 : 610,
            maxHeight: isStandaloneWindow ? .infinity : 610
        )
        .animation(.easeInOut(duration: 0.2), value: store.statusBanner)
        .animation(.easeInOut(duration: 0.2), value: store.pendingAudioPurgeWarning)
        .onAppear {
            if isStandaloneWindow {
                store.isWindowVisible = true
            } else {
                store.isPopoverVisible = true
            }
        }
        .onDisappear {
            if isStandaloneWindow {
                store.isWindowVisible = false
            } else {
                store.isPopoverVisible = false
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "memorychip.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(
                        store.snapshot.map {
                            MemTheme.pressureColor(for: $0.pressureLevel, pressurePercent: $0.pressurePercent)
                        } ?? MemTheme.appMemory
                    )
                Text("MemPulse")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
            }

            if let snap = store.snapshot {
                let badgeColor = MemTheme.pressureColor(for: snap.pressureLevel, pressurePercent: snap.pressurePercent)
                HStack(spacing: 4) {
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 6, height: 6)
                    Text("压力\(snap.pressureLevel.displayName)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(badgeColor)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule().fill(badgeColor.opacity(0.14))
                )
            }

            Spacer()

            HStack(spacing: 4) {
                if isStandaloneWindow {
                    headerIconButton(
                        systemImage: store.isWindowPinnedOnTop ? "pin.fill" : "pin",
                        helpText: store.isWindowPinnedOnTop ? "取消窗口置顶" : "窗口置顶（悬浮在其他应用上方）",
                        isActive: store.isWindowPinnedOnTop
                    ) {
                        store.toggleWindowPinnedOnTop()
                    }
                } else {
                    headerIconButton(
                        systemImage: "macwindow",
                        helpText: "以独立窗口打开",
                        isActive: false
                    ) {
                        DashboardWindowController.shared.show(store: store)
                    }
                }

                headerIconButton(
                    systemImage: activeTab == .settings ? "gauge.with.dots.needle.67percent" : "slider.horizontal.3",
                    helpText: activeTab == .settings ? "返回监控面板" : "设置与自动守护",
                    isActive: activeTab == .settings
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if activeTab == .settings {
                            activeTab = lastPrimaryTab
                        } else {
                            lastPrimaryTab = activeTab
                            activeTab = .settings
                        }
                    }
                }

                headerIconButton(
                    systemImage: "arrow.clockwise",
                    helpText: "立即刷新内存与进程列表",
                    isActive: false
                ) {
                    Task { await store.refreshAll(includeProcesses: true) }
                }

                headerIconButton(
                    systemImage: "power",
                    helpText: "退出 MemPulse",
                    isActive: false
                ) {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(PopoverTab.primaryTabs) { tab in
                let isSelected = (activeTab == tab)
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        activeTab = tab
                        lastPrimaryTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 11, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        if tab == .system, let cpu = store.telemetry?.cpu {
                            Text("\(Int(cpu.totalUsagePercent.rounded()))%")
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? MemTheme.appMemory : .secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? MemTheme.appMemory.opacity(0.16) : Color.clear)
                    )
                    .foregroundStyle(isSelected ? MemTheme.appMemory : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func headerIconButton(
        systemImage: String,
        helpText: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isActive ? MemTheme.appMemory : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isActive ? MemTheme.appMemory.opacity(0.15) : Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    // MARK: - Monitor Content

    private var monitorContent: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let snap = store.snapshot {
                    heroMemoryCard(snap)
                    actionBarCard(snap)
                    if let activeAudio = store.pendingAudioPurgeWarning {
                        audioPurgeWarningCard(activeAudio)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    MemoryHistoryChartView(
                        history: store.history,
                        pressureLevel: snap.pressureLevel,
                        currentPressure: snap.pressurePercent
                    )
                    AppGroupListView(store: store)
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在读取系统内存状态…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
            }
            .padding(12)
        }
    }

    private func heroMemoryCard(_ snap: MemorySnapshot) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                MemoryRingGaugeView(
                    usedPercent: snap.usedPercent,
                    pressurePercent: snap.pressurePercent,
                    pressureLevel: snap.pressureLevel
                )

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        metricTile(
                            title: "已用内存",
                            value: MemoryFormatters.formatBytes(snap.usedBytes),
                            subtitle: "共 \(MemoryFormatters.formatCompactGB(snap.totalBytes))"
                        )
                        metricTile(
                            title: "可用空间",
                            value: MemoryFormatters.formatBytes(snap.availableBytes),
                            subtitle: "空闲 \(MemoryFormatters.formatCompactGB(snap.freeBytes))"
                        )
                    }

                    HStack(spacing: 8) {
                        metricTile(
                            title: "磁盘缓存",
                            value: MemoryFormatters.formatBytes(snap.cachedFilesBytes),
                            subtitle: "可按需回收"
                        )
                        metricTile(
                            title: "Swap 交换",
                            value: MemoryFormatters.formatBytes(snap.swap.usedBytes),
                            subtitle: snap.swap.totalBytes > 0
                                ? "总额 \(MemoryFormatters.formatCompactGB(snap.swap.totalBytes))"
                                : "未使用交换",
                            highlightColor: snap.swap.usedBytes >= 2 * 1024 * 1024 * 1024
                                ? MemTheme.swapAccent
                                : nil
                        )
                    }
                }
            }

            MemoryBreakdownBarView(snapshot: snap)
        }
        .memCard()
    }

    private func metricTile(
        title: String,
        value: String,
        subtitle: String,
        highlightColor: Color? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(highlightColor ?? .primary)
                .monospacedDigit()
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func actionBarCard(_ snap: MemorySnapshot) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await store.triggerManualPurge() }
            } label: {
                HStack(spacing: 6) {
                    if store.isOptimizing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: store.audioActivity.hasActiveAudio ? "waveform.badge.exclamationmark" : "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(
                        store.isOptimizing
                            ? "正在释放缓存…"
                            : (store.audioActivity.hasActiveAudio ? "一键释放缓存 (音频使用中)" : "一键释放缓存 (purge)")
                    )
                    .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .tint(store.audioActivity.hasActiveAudio ? .orange : MemTheme.appMemory)
            .disabled(store.isOptimizing)
            .help(
                store.audioActivity.hasActiveAudio
                    ? "检测到\(store.audioActivity.summaryDescription)正在运行，执行 purge 可能导致爆音或断麦"
                    : (store.canRunPasswordlessPurge
                        ? "已配置免密，将立即清理系统非活跃磁盘缓存"
                        : "将弹出 macOS 管理员授权窗口执行 /usr/sbin/purge")
            )

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    activeTab = .settings
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.autoGuardSettings.isEnabled ? "shield.fill" : "shield.slash")
                        .font(.system(size: 11))
                        .foregroundStyle(store.autoGuardSettings.isEnabled ? Color.green : .secondary)
                    Text(
                        store.autoGuardSettings.isEnabled
                            ? "≥\(store.autoGuardSettings.pressureThresholdPercent)%"
                            : "已关闭"
                    )
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }
            .buttonStyle(.plain)
            .help("配置自动阈值守护与免密释放")
        }
    }

    private func audioPurgeWarningCard(_ activity: AudioActivityState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "waveform.badge.exclamationmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text("音频/麦克风保护已拦截 purge")
                        .font(.system(size: 12, weight: .semibold))
                    Text("检测到\(activity.summaryDescription)正在运行。系统 `purge` 会瞬间清空内核文件缓存并引发实时音频线程缺页卡顿，可能导致爆音、炸麦或通话断麦。建议改用下方应用列表关闭闲置高占用进程。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                Spacer()
                Button("取消（推荐）") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        store.pendingAudioPurgeWarning = nil
                    }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(MemTheme.appMemory)

                Button("仍要执行 purge") {
                    Task { await store.triggerManualPurge(forceDespiteActiveAudio: true) }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .tint(.orange)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.85)
        )
    }

    // MARK: - Banner

    private func bannerView(_ banner: StatusBanner) -> some View {
        let tint: Color = switch banner.kind {
        case .success: .green
        case .info: MemTheme.appMemory
        case .warning: .orange
        case .error: .red
        }
        let icon: String = switch banner.kind {
        case .success: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }

        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(tint)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 11.5, weight: .semibold))
                if let detail = banner.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 4)

            Button {
                store.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 0.75)
        )
    }
}
