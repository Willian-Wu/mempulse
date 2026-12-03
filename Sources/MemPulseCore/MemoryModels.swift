import Foundation

public enum MemoryPressureLevel: Int, Sendable, Codable, Equatable, CaseIterable {
    case normal = 1
    case warning = 2
    case critical = 4

    public init(kernelLevel: Int32) {
        switch kernelLevel {
        case 4...:
            self = .critical
        case 2..<4:
            self = .warning
        default:
            self = .normal
        }
    }

    public var displayName: String {
        switch self {
        case .normal: return "正常"
        case .warning: return "偏高"
        case .critical: return "危急"
        }
    }

    public var shortDescription: String {
        switch self {
        case .normal: return "内存充裕，系统运行流畅"
        case .warning: return "内存压力偏高，建议释放缓存或关闭闲置应用"
        case .critical: return "内存压力危急，系统可能出现卡顿与频繁交换"
        }
    }
}

public struct SwapUsage: Sendable, Equatable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let freeBytes: UInt64
    public let isEncrypted: Bool

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        freeBytes: UInt64,
        isEncrypted: Bool = true
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.freeBytes = freeBytes
        self.isEncrypted = isEncrypted
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public static let zero = SwapUsage(totalBytes: 0, usedBytes: 0, freeBytes: 0, isEncrypted: true)
}

public struct MemorySnapshot: Sendable, Equatable {
    public let timestamp: Date
    public let totalBytes: UInt64
    /// Anonymous app memory (internal - purgeable), matching macOS Activity Monitor.
    public let appBytes: UInt64
    /// Non-pageable kernel & driver wired memory.
    public let wiredBytes: UInt64
    /// Physical RAM occupied by the macOS memory compressor.
    public let compressedBytes: UInt64
    /// Uncompressed size of pages stored inside the compressor.
    public let storedInCompressorBytes: UInt64
    /// File-backed + purgeable cache reclaimable on demand.
    public let cachedFilesBytes: UInt64
    /// Purgeable memory subset.
    public let purgeableBytes: UInt64
    /// Immediately free RAM pages.
    public let freeBytes: UInt64
    /// Activity Monitor's "Memory Used" = App + Wired + Compressed.
    public let usedBytes: UInt64
    /// Reclaimable + Free memory = Total - Used.
    public let availableBytes: UInt64
    public let swap: SwapUsage
    public let pressureLevel: MemoryPressureLevel
    /// System memory pressure percentage (0...100), derived from 100 - kern.memorystatus_level.
    public let pressurePercent: Int

    public init(
        timestamp: Date,
        totalBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        storedInCompressorBytes: UInt64,
        cachedFilesBytes: UInt64,
        purgeableBytes: UInt64,
        freeBytes: UInt64,
        usedBytes: UInt64,
        availableBytes: UInt64,
        swap: SwapUsage,
        pressureLevel: MemoryPressureLevel,
        pressurePercent: Int
    ) {
        self.timestamp = timestamp
        self.totalBytes = totalBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.storedInCompressorBytes = storedInCompressorBytes
        self.cachedFilesBytes = cachedFilesBytes
        self.purgeableBytes = purgeableBytes
        self.freeBytes = freeBytes
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
        self.swap = swap
        self.pressureLevel = pressureLevel
        self.pressurePercent = min(100, max(0, pressurePercent))
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public var usedPercent: Double {
        usedFraction * 100.0
    }

    public var appFraction: Double { fraction(of: appBytes) }
    public var wiredFraction: Double { fraction(of: wiredBytes) }
    public var compressedFraction: Double { fraction(of: compressedBytes) }
    public var cachedFraction: Double { fraction(of: cachedFilesBytes) }
    public var freeFraction: Double {
        let sum = appFraction + wiredFraction + compressedFraction + cachedFraction
        return max(0.0, 1.0 - sum)
    }

    /// Ratio of uncompressed data stored in compressor to physical compressed RAM used.
    public var compressionRatio: Double {
        guard compressedBytes > 0, storedInCompressorBytes > 0 else { return 1.0 }
        return Double(storedInCompressorBytes) / Double(compressedBytes)
    }

    private func fraction(of bytes: UInt64) -> Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(bytes) / Double(totalBytes)))
    }
}

public struct ProcessMemoryItem: Identifiable, Sendable, Equatable {
    public var id: pid_t { pid }
    public let pid: pid_t
    public let ppid: pid_t
    public let uid: uid_t
    public let name: String
    public let executablePath: String
    /// Physical memory footprint (`ri_phys_footprint`), matching Activity Monitor.
    public let footprintBytes: UInt64
    /// True when `proc_pid_rusage` was unavailable and resident size was used as fallback.
    public let isEstimatedResident: Bool
    public let isProtected: Bool

    public init(
        pid: pid_t,
        ppid: pid_t,
        uid: uid_t,
        name: String,
        executablePath: String,
        footprintBytes: UInt64,
        isEstimatedResident: Bool = false,
        isProtected: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.executablePath = executablePath
        self.footprintBytes = footprintBytes
        self.isEstimatedResident = isEstimatedResident
        self.isProtected = isProtected
    }
}

public struct AppMemoryGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let bundlePath: String?
    public let bundleIdentifier: String?
    public let primaryPID: pid_t
    public let totalFootprintBytes: UInt64
    public let processes: [ProcessMemoryItem]
    public let isProtected: Bool
    public let isGUIApp: Bool

    public init(
        id: String,
        displayName: String,
        bundlePath: String?,
        bundleIdentifier: String?,
        primaryPID: pid_t,
        totalFootprintBytes: UInt64,
        processes: [ProcessMemoryItem],
        isProtected: Bool,
        isGUIApp: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.primaryPID = primaryPID
        self.totalFootprintBytes = totalFootprintBytes
        self.processes = processes
        self.isProtected = isProtected
        self.isGUIApp = isGUIApp
    }

    public var processCount: Int {
        processes.count
    }
}

public struct HistoryPoint: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let usedPercent: Double
    public let pressurePercent: Double
    public let usedBytes: UInt64
    public let compressedBytes: UInt64
    public let swapUsedBytes: UInt64

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        usedPercent: Double,
        pressurePercent: Double,
        usedBytes: UInt64,
        compressedBytes: UInt64,
        swapUsedBytes: UInt64
    ) {
        self.id = id
        self.timestamp = timestamp
        self.usedPercent = usedPercent
        self.pressurePercent = pressurePercent
        self.usedBytes = usedBytes
        self.compressedBytes = compressedBytes
        self.swapUsedBytes = swapUsedBytes
    }

    public init(snapshot: MemorySnapshot) {
        self.init(
            timestamp: snapshot.timestamp,
            usedPercent: snapshot.usedPercent,
            pressurePercent: Double(snapshot.pressurePercent),
            usedBytes: snapshot.usedBytes,
            compressedBytes: snapshot.compressedBytes,
            swapUsedBytes: snapshot.swap.usedBytes
        )
    }
}

public struct OptimizationResult: Sendable, Equatable {
    public let timestamp: Date
    public let before: MemorySnapshot
    public let after: MemorySnapshot
    public let durationSeconds: TimeInterval
    public let usedPasswordlessSudo: Bool

    public init(
        timestamp: Date = Date(),
        before: MemorySnapshot,
        after: MemorySnapshot,
        durationSeconds: TimeInterval,
        usedPasswordlessSudo: Bool
    ) {
        self.timestamp = timestamp
        self.before = before
        self.after = after
        self.durationSeconds = durationSeconds
        self.usedPasswordlessSudo = usedPasswordlessSudo
    }

    /// Positive means disk/file cache shrunk after purge.
    public var cachedReleasedBytes: Int64 {
        Int64(clamping: before.cachedFilesBytes) - Int64(clamping: after.cachedFilesBytes)
    }

    /// Positive means available RAM increased.
    public var availableGainBytes: Int64 {
        Int64(clamping: after.availableBytes) - Int64(clamping: before.availableBytes)
    }

    /// Positive means immediately free RAM increased.
    public var freeGainBytes: Int64 {
        Int64(clamping: after.freeBytes) - Int64(clamping: before.freeBytes)
    }

    /// Positive means memory pressure percentage dropped.
    public var pressureDrop: Int {
        before.pressurePercent - after.pressurePercent
    }

    /// Best human-readable reclaimed bytes summary (non-negative).
    public var reclaimedSummaryBytes: UInt64 {
        let best = max(cachedReleasedBytes, max(freeGainBytes, availableGainBytes))
        return best > 0 ? UInt64(best) : 0
    }
}

public enum MenuBarDisplayStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case usedPercent
    case pressurePercent
    case availableGB
    case iconOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .usedPercent: return "已用百分比 (如 74%)"
        case .pressurePercent: return "内存压力 (如 34%)"
        case .availableGB: return "可用内存 (如 6.9G)"
        case .iconOnly: return "仅显示状态图标"
        }
    }
}

public enum AutoGuardMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case notifyOnly
    case notifyAndAutoPurge

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .notifyOnly: return "仅发送提醒"
        case .notifyAndAutoPurge: return "提醒并自动免密 purge"
        }
    }
}

public struct AutoGuardSettings: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var pressureThresholdPercent: Int
    public var triggerOnSystemWarning: Bool
    public var cooldownMinutes: Int
    public var mode: AutoGuardMode

    public init(
        isEnabled: Bool = true,
        pressureThresholdPercent: Int = 75,
        triggerOnSystemWarning: Bool = true,
        cooldownMinutes: Int = 10,
        mode: AutoGuardMode = .notifyOnly
    ) {
        self.isEnabled = isEnabled
        self.pressureThresholdPercent = min(95, max(50, pressureThresholdPercent))
        self.triggerOnSystemWarning = triggerOnSystemWarning
        self.cooldownMinutes = max(1, cooldownMinutes)
        self.mode = mode
    }
}

public enum MemoryFormatters {
    private static let kib: Double = 1024.0
    private static let mib: Double = 1024.0 * 1024.0
    private static let gib: Double = 1024.0 * 1024.0 * 1024.0
    private static let tib: Double = 1024.0 * 1024.0 * 1024.0 * 1024.0

    public static func formatBytes(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= tib {
            return String(format: "%.2f TB", value / tib)
        } else if value >= gib {
            return String(format: "%.2f GB", value / gib)
        } else if value >= mib {
            if value >= 100 * mib {
                return String(format: "%.0f MB", value / mib)
            }
            return String(format: "%.1f MB", value / mib)
        } else if value >= kib {
            return String(format: "%.0f KB", value / kib)
        } else {
            return "\(bytes) B"
        }
    }

    public static func formatCompactGB(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / gib
        if gb >= 10 {
            return String(format: "%.1fG", gb)
        } else if gb >= 1 {
            return String(format: "%.1fG", gb)
        } else {
            let mb = Double(bytes) / mib
            return String(format: "%.0fM", mb)
        }
    }

    public static func formatSignedBytes(_ delta: Int64) -> String {
        if delta == 0 {
            return "0 MB"
        }
        let sign = delta > 0 ? "+" : "-"
        let magnitude = delta == Int64.min ? UInt64(Int64.max) + 1 : UInt64(abs(delta))
        return "\(sign)\(formatBytes(magnitude))"
    }

    public static func formatPercent(_ value: Double, decimals: Int = 0) -> String {
        let clamped = min(100.0, max(0.0, value))
        return String(format: "%.\(decimals)f%%", clamped)
    }
}
