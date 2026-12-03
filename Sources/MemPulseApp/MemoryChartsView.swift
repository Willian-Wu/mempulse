import Charts
import MemPulseCore
import SwiftUI

struct MemoryRingGaugeView: View {
    let usedPercent: Double
    let pressurePercent: Int
    let pressureLevel: MemoryPressureLevel

    private var accentColor: Color {
        MemTheme.pressureColor(for: pressureLevel, pressurePercent: pressurePercent)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.09), lineWidth: 9)

            Circle()
                .trim(from: 0, to: CGFloat(min(1.0, max(0.02, usedPercent / 100.0))))
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            accentColor.opacity(0.72),
                            accentColor
                        ]),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360)
                    ),
                    style: StrokeStyle(lineWidth: 9, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.45), value: usedPercent)

            VStack(spacing: 1) {
                Text("\(Int(usedPercent.rounded()))%")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("压力 \(pressurePercent)%")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(accentColor)
                    .monospacedDigit()
            }
        }
        .frame(width: 84, height: 84)
    }
}

struct MemoryBreakdownBarView: View {
    let snapshot: MemorySnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let totalWidth = max(1, geo.size.width)
                HStack(spacing: 1.5) {
                    segment(width: totalWidth * snapshot.appFraction, color: MemTheme.appMemory)
                    segment(width: totalWidth * snapshot.wiredFraction, color: MemTheme.wiredMemory)
                    segment(width: totalWidth * snapshot.compressedFraction, color: MemTheme.compressedMemory)
                    segment(width: totalWidth * snapshot.cachedFraction, color: MemTheme.cachedFiles)
                    Rectangle()
                        .fill(MemTheme.freeMemory)
                        .frame(maxWidth: .infinity)
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)

            HStack(spacing: 0) {
                legendItem(
                    color: MemTheme.appMemory,
                    label: "应用",
                    value: MemoryFormatters.formatCompactGB(snapshot.appBytes)
                )
                Spacer(minLength: 4)
                legendItem(
                    color: MemTheme.wiredMemory,
                    label: "联动",
                    value: MemoryFormatters.formatCompactGB(snapshot.wiredBytes)
                )
                Spacer(minLength: 4)
                legendItem(
                    color: MemTheme.compressedMemory,
                    label: snapshot.compressionRatio > 1.05
                        ? String(format: "压缩 %.1fx", snapshot.compressionRatio)
                        : "压缩",
                    value: MemoryFormatters.formatCompactGB(snapshot.compressedBytes)
                )
                Spacer(minLength: 4)
                legendItem(
                    color: MemTheme.cachedFiles,
                    label: "缓存",
                    value: MemoryFormatters.formatCompactGB(snapshot.cachedFilesBytes)
                )
            }
        }
    }

    @ViewBuilder
    private func segment(width: CGFloat, color: Color) -> some View {
        if width >= 1 {
            Rectangle()
                .fill(color)
                .frame(width: width)
        }
    }

    private func legendItem(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
    }
}

enum HistoryChartMetric: String, CaseIterable, Identifiable {
    case pressure = "内存压力"
    case usage = "占用率"

    var id: String { rawValue }
}

struct MemoryHistoryChartView: View {
    let history: HistoryBuffer
    let pressureLevel: MemoryPressureLevel
    let currentPressure: Int
    @State private var selectedMetric: HistoryChartMetric = .pressure

    private var lineColor: Color {
        switch selectedMetric {
        case .pressure:
            return MemTheme.pressureColor(for: pressureLevel, pressurePercent: currentPressure)
        case .usage:
            return MemTheme.appMemory
        }
    }

    private var peakValue: Double {
        selectedMetric == .pressure ? history.peakPressurePercent : history.peakUsedPercent
    }

    private var avgValue: Double {
        selectedMetric == .pressure ? history.averagePressurePercent : history.averageUsedPercent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(lineColor)
                    Text("实时趋势")
                        .font(.system(size: 12, weight: .semibold))
                }

                Spacer()

                HStack(spacing: 8) {
                    Text("峰值 \(Int(peakValue.rounded()))%")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text("均值 \(Int(avgValue.rounded()))%")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Picker("", selection: $selectedMetric) {
                    ForEach(HistoryChartMetric.allCases) { metric in
                        Text(metric.rawValue).tag(metric)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.mini)
                .frame(width: 116)
            }

            if history.points.count < 2 {
                HStack {
                    Spacer()
                    Text("正在采集趋势数据…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(height: 68)
            } else {
                let indexed = Array(history.points.enumerated())
                Chart(indexed, id: \.element.id) { idx, point in
                    let value = selectedMetric == .pressure ? point.pressurePercent : point.usedPercent
                    AreaMark(
                        x: .value("样本", idx),
                        yStart: .value("基线", 0),
                        yEnd: .value("百分比", value)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [lineColor.opacity(0.32), lineColor.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("样本", idx),
                        y: .value("百分比", value)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .foregroundStyle(lineColor)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(Color.primary.opacity(0.10))
                        AxisValueLabel {
                            if let intVal = value.as(Int.self) {
                                Text("\(intVal)%")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 68)
            }
        }
        .memCard()
    }
}
