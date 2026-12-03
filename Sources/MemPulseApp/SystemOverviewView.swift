import Charts
import MemPulseCore
import SwiftUI

struct SystemOverviewView: View {
    @ObservedObject var store: MemPulseStore
    var onOpenCacheCleaner: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let telemetry = store.telemetry {
                    cpuCard(telemetry.cpu)
                    networkCard(telemetry.network)
                    diskCard(telemetry.disk)
                    if let battery = telemetry.battery {
                        batteryCard(battery)
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在采集硬件与系统遥测…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
            }
            .padding(12)
        }
    }

    // MARK: - CPU Card

    private func cpuCard(_ cpu: CPUSnapshot) -> some View {
        let thermalColor = colorForThermal(cpu.thermalLevel)
        let usageColor = colorForCPUUsage(cpu.totalUsagePercent)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "cpu.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(usageColor)
                Text(cpu.chipName)
                    .font(.system(size: 12, weight: .semibold))
                Text("\(cpu.coreCount) 核")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 4) {
                    Circle()
                        .fill(thermalColor)
                        .frame(width: 6, height: 6)
                    Text(cpu.thermalLevel.displayName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(thermalColor)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(thermalColor.opacity(0.14)))
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "%.1f%%", cpu.totalUsagePercent))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(usageColor)
                    HStack(spacing: 8) {
                        Text(String(format: "用户 %.0f%%", cpu.userUsagePercent))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Text(String(format: "系统 %.0f%%", cpu.systemUsagePercent))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .frame(width: 112, alignment: .leading)

                // Per-core live mini equalizer bars
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(cpu.perCoreUsagePercent.enumerated()), id: \.offset) { idx, pct in
                            VStack(spacing: 0) {
                                GeometryReader { geo in
                                    let h = max(3, geo.size.height * CGFloat(min(1.0, pct / 100.0)))
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                                            .fill(Color.primary.opacity(0.08))
                                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                                            .fill(colorForCPUUsage(pct))
                                            .frame(height: h)
                                    }
                                }
                            }
                            .help("核心 \(idx + 1): \(Int(pct.rounded()))%")
                        }
                    }
                    .frame(height: 30)

                    HStack {
                        Text(String(
                            format: "负载 %.2f / %.2f / %.2f",
                            cpu.loadAverage1m,
                            cpu.loadAverage5m,
                            cpu.loadAverage15m
                        ))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }

            if store.telemetryHistory.points.count >= 2 {
                let indexed = Array(store.telemetryHistory.points.enumerated())
                Chart(indexed, id: \.element.id) { idx, pt in
                    AreaMark(
                        x: .value("样本", idx),
                        yStart: .value("基线", 0),
                        yEnd: .value("CPU", pt.cpuUsagePercent)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [usageColor.opacity(0.28), usageColor.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    LineMark(
                        x: .value("样本", idx),
                        y: .value("CPU", pt.cpuUsagePercent)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round))
                    .foregroundStyle(usageColor)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 50, 100]) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(Color.primary.opacity(0.10))
                        AxisValueLabel {
                            if let v = val.as(Int.self) {
                                Text("\(v)%")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 52)
            }
        }
        .memCard()
    }

    // MARK: - Network Card

    private func networkCard(_ net: NetworkSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "network")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MemTheme.cachedFiles)
                Text("实时网络")
                    .font(.system(size: 12, weight: .semibold))
                Text(net.primaryInterface)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))

                Spacer()

                if let ip = net.localIPAddress {
                    Text(ip)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            HStack(spacing: 8) {
                rateTile(
                    icon: "arrow.down.circle.fill",
                    color: MemTheme.cachedFiles,
                    title: "下载速率",
                    rate: MemoryFormatters.formatNetworkRate(net.downloadBytesPerSec),
                    sessionTotal: "本次 \(MemoryFormatters.formatBytes(net.sessionRxBytes))"
                )
                rateTile(
                    icon: "arrow.up.circle.fill",
                    color: MemTheme.appMemory,
                    title: "上传速率",
                    rate: MemoryFormatters.formatNetworkRate(net.uploadBytesPerSec),
                    sessionTotal: "本次 \(MemoryFormatters.formatBytes(net.sessionTxBytes))"
                )
            }

            if store.telemetryHistory.points.count >= 2 {
                let indexed = Array(store.telemetryHistory.points.enumerated())
                let maxRate = max(
                    1024.0 * 10,
                    store.telemetryHistory.points.map { max($0.downloadBytesPerSec, $0.uploadBytesPerSec) }.max() ?? 10240
                )
                Chart(indexed, id: \.element.id) { idx, pt in
                    LineMark(
                        x: .value("样本", idx),
                        y: .value("下载", pt.downloadBytesPerSec),
                        series: .value("方向", "下载")
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round))
                    .foregroundStyle(MemTheme.cachedFiles)

                    LineMark(
                        x: .value("样本", idx),
                        y: .value("上传", pt.uploadBytesPerSec),
                        series: .value("方向", "上传")
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .foregroundStyle(MemTheme.appMemory.opacity(0.85))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...(maxRate * 1.15))
                .frame(height: 40)
            }
        }
        .memCard()
    }

    private func rateTile(
        icon: String,
        color: Color,
        title: String,
        rate: String,
        sessionTotal: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(rate)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(sessionTotal)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    // MARK: - Disk Card

    private func diskCard(_ disk: DiskSnapshot) -> some View {
        let barColor: Color = disk.usedPercent >= 88
            ? .red
            : (disk.usedPercent >= 75 ? .orange : MemTheme.appMemory)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(barColor)
                Text("磁盘 · \(disk.volumeName)")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)

                Spacer()

                Button(action: onOpenCacheCleaner) {
                    HStack(spacing: 3) {
                        Text("清理缓存")
                            .font(.system(size: 10.5, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundStyle(MemTheme.appMemory)
                }
                .buttonStyle(.plain)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(6, geo.size.width * CGFloat(disk.usedFraction)))
                }
            }
            .frame(height: 7)

            HStack {
                Text("已用 \(MemoryFormatters.formatBytes(disk.usedBytes)) / \(MemoryFormatters.formatBytes(disk.totalBytes))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text("可用 \(MemoryFormatters.formatBytes(disk.availableBytes))")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .memCard()
    }

    // MARK: - Battery Card

    private func batteryCard(_ battery: BatterySnapshot) -> some View {
        let batColor: Color = battery.isCharging
            ? .green
            : (battery.percentage <= 20 ? .red : (battery.percentage <= 35 ? .orange : MemTheme.cachedFiles))

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: battery.isCharging ? "battery.100.bolt" : "battery.75")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(batColor)
                Text("电池与功耗")
                    .font(.system(size: 12, weight: .semibold))

                Text(battery.statusDescription)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(batColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(batColor.opacity(0.13)))

                Spacer()

                Text("\(battery.percentage)%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }

            HStack(spacing: 6) {
                miniChip(
                    label: "健康度",
                    value: battery.healthPercent.map { "\($0)%" } ?? "--"
                )
                miniChip(
                    label: "循环",
                    value: battery.cycleCount.map { "\($0) 次" } ?? "--"
                )
                miniChip(
                    label: "温度",
                    value: battery.temperatureCelsius.map { String(format: "%.1f°C", $0) } ?? "--"
                )
                miniChip(
                    label: "功耗",
                    value: battery.powerWatts.map { String(format: "%.1f W", $0) } ?? "--"
                )
            }

            if let remaining = battery.formattedTimeRemaining {
                Text(battery.isCharging ? "预计充满还需：\(remaining)" : "预计剩余续航：\(remaining)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .memCard()
    }

    private func miniChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    // MARK: - Helpers

    private func colorForCPUUsage(_ pct: Double) -> Color {
        if pct >= 80 {
            return Color(red: 0.94, green: 0.27, blue: 0.27)
        } else if pct >= 55 {
            return Color(red: 0.96, green: 0.62, blue: 0.04)
        }
        return MemTheme.appMemory
    }

    private func colorForThermal(_ level: ThermalLevel) -> Color {
        switch level {
        case .nominal: return Color(red: 0.13, green: 0.77, blue: 0.45)
        case .fair: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .serious: return Color(red: 0.95, green: 0.45, blue: 0.20)
        case .critical: return Color(red: 0.94, green: 0.27, blue: 0.27)
        }
    }
}
