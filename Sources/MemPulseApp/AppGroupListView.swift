import AppKit
import MemPulseCore
import SwiftUI

struct AppGroupListView: View {
    @ObservedObject var store: MemPulseStore
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var showAllApps = false
    @State private var expandedGroupIDs: Set<String> = []
    @State private var confirmForceQuitGroup: AppMemoryGroup?

    private var filteredGroups: [AppMemoryGroup] {
        let base = store.appGroups
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return base
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.filter { group in
            group.displayName.localizedCaseInsensitiveContains(query)
                || group.processes.contains(where: { $0.name.localizedCaseInsensitiveContains(query) })
        }
    }

    private var displayedGroups: [AppMemoryGroup] {
        if showAllApps || !searchText.isEmpty {
            return filteredGroups
        }
        return Array(filteredGroups.prefix(8))
    }

    private var maxGroupFootprint: UInt64 {
        max(1, store.appGroups.first?.totalFootprintBytes ?? 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MemTheme.appMemory)
                Text("高占用应用")
                    .font(.system(size: 12, weight: .semibold))

                Text("按 Footprint 聚合")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)

                Spacer()

                if store.isScanningProcesses {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSearch.toggle()
                        if !showSearch { searchText = "" }
                    }
                } label: {
                    Image(systemName: showSearch ? "xmark.circle.fill" : "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("筛选应用或子进程")
            }

            if showSearch {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    TextField("搜索应用或进程名…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }

            if let target = confirmForceQuitGroup {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                    Text("确认强制结束「\(target.displayName)」？未保存数据可能丢失")
                        .font(.system(size: 11))
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("取消") {
                        confirmForceQuitGroup = nil
                    }
                    .controlSize(.mini)
                    Button("强退") {
                        let chosen = target
                        confirmForceQuitGroup = nil
                        Task { await store.terminateGroup(chosen, force: true) }
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.red.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.25), lineWidth: 0.75)
                )
            }

            if displayedGroups.isEmpty {
                HStack {
                    Spacer()
                    Text(searchText.isEmpty ? "正在扫描活跃进程…" : "未找到匹配的应用")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 18)
                    Spacer()
                }
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(displayedGroups) { group in
                        AppGroupRowView(
                            group: group,
                            relativeFraction: Double(group.totalFootprintBytes) / Double(maxGroupFootprint),
                            isExpanded: expandedGroupIDs.contains(group.id),
                            onToggleExpand: {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    if expandedGroupIDs.contains(group.id) {
                                        expandedGroupIDs.remove(group.id)
                                    } else {
                                        expandedGroupIDs.insert(group.id)
                                    }
                                }
                            },
                            onGracefulQuit: {
                                Task { await store.terminateGroup(group, force: false) }
                            },
                            onRequestForceQuit: {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    confirmForceQuitGroup = group
                                }
                            },
                            onTerminateChild: { item, force in
                                Task { await store.terminateProcess(item, force: force) }
                            }
                        )
                    }
                }

                if searchText.isEmpty && filteredGroups.count > 8 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showAllApps.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Spacer()
                            Text(showAllApps ? "收起列表" : "查看全部 \(filteredGroups.count) 个应用")
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: showAllApps ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                            Spacer()
                        }
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .memCard()
    }
}

private struct AppGroupRowView: View {
    let group: AppMemoryGroup
    let relativeFraction: Double
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onGracefulQuit: () -> Void
    let onRequestForceQuit: () -> Void
    let onTerminateChild: (ProcessMemoryItem, Bool) -> Void

    @State private var isHovered = false

    private var barColor: Color {
        if group.totalFootprintBytes >= 2 * 1024 * 1024 * 1024 {
            return Color(red: 0.94, green: 0.36, blue: 0.26)
        } else if group.totalFootprintBytes >= 768 * 1024 * 1024 {
            return Color(red: 0.96, green: 0.62, blue: 0.04)
        }
        return MemTheme.appMemory
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: onToggleExpand) {
                    HStack(spacing: 8) {
                        Image(nsImage: AppIconCache.shared.icon(for: group.bundlePath))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 22, height: 22)

                        VStack(alignment: .leading, spacing: 2.5) {
                            HStack(spacing: 5) {
                                Text(group.displayName)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                if group.processCount > 1 {
                                    Text("\(group.processCount)")
                                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule().fill(Color.primary.opacity(0.08))
                                        )
                                }

                                if group.isProtected {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary.opacity(0.75))
                                        .help("系统关键进程，已禁止误操作结束")
                                }
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(barColor.opacity(0.85))
                                        .frame(width: max(4, geo.size.width * CGFloat(min(1, max(0.02, relativeFraction)))))
                                }
                            }
                            .frame(height: 3.5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Text(MemoryFormatters.formatBytes(group.totalFootprintBytes))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(minWidth: 58, alignment: .trailing)

                if !group.isProtected {
                    HStack(spacing: 4) {
                        Button(action: onGracefulQuit) {
                            Image(systemName: "power")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.primary.opacity(isHovered ? 0.10 : 0.05))
                                )
                        }
                        .buttonStyle(.plain)
                        .help("优雅退出 \(group.displayName)")

                        Button(action: onRequestForceQuit) {
                            Image(systemName: "bolt.slash.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.red.opacity(isHovered ? 0.95 : 0.65))
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.red.opacity(isHovered ? 0.14 : 0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .help("强制结束 \(group.displayName)")
                    }
                } else {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .frame(width: 44, alignment: .trailing)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.055) : Color.clear)
            )
            .onHover { hovering in
                isHovered = hovering
            }

            if isExpanded {
                VStack(spacing: 3) {
                    ForEach(group.processes.prefix(12)) { child in
                        HStack(spacing: 6) {
                            Text("PID \(child.pid)")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .leading)

                            Text(child.name)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer(minLength: 4)

                            Text(MemoryFormatters.formatBytes(child.footprintBytes))
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            if !child.isProtected {
                                Button {
                                    onTerminateChild(child, false)
                                } label: {
                                    Image(systemName: "xmark.circle")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("单独结束子进程 PID \(child.pid)")
                            }
                        }
                        .padding(.leading, 32)
                        .padding(.trailing, 8)
                        .padding(.vertical, 2)
                    }
                    if group.processes.count > 12 {
                        Text("其余 \(group.processes.count - 12) 个轻量进程已折叠")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 1)
                    }
                }
                .padding(.bottom, 5)
            }
        }
    }
}
