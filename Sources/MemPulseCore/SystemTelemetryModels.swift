import Foundation

// MARK: - CPU Telemetry

public enum ThermalLevel: String, Sendable, Equatable, Codable {
    case nominal
    case fair
    case serious
    case critical

    public init(processThermalState: ProcessInfo.ThermalState) {
        switch processThermalState {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    public var displayName: String {
        switch self {
        case .nominal: return "温度正常"
        case .fair: return "略微偏温"
        case .serious: return "机身较热"
        case .critical: return "过热降频"
        }
    }
}

public struct CoreTicks: Sendable, Equatable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    public var total: UInt64 {
        user &+ system &+ idle &+ nice
    }
}

public struct CPUSnapshot: Sendable, Equatable {
    public let timestamp: Date
    public let chipName: String
    public let coreCount: Int
    public let totalUsagePercent: Double
    public let userUsagePercent: Double
    public let systemUsagePercent: Double
    public let perCoreUsagePercent: [Double]
    public let loadAverage1m: Double
    public let loadAverage5m: Double
    public let loadAverage15m: Double
    public let thermalLevel: ThermalLevel

    public init(
        timestamp: Date = Date(),
        chipName: String,
        coreCount: Int,
        totalUsagePercent: Double,
        userUsagePercent: Double,
        systemUsagePercent: Double,
        perCoreUsagePercent: [Double],
        loadAverage1m: Double,
        loadAverage5m: Double,
        loadAverage15m: Double,
        thermalLevel: ThermalLevel
    ) {
        self.timestamp = timestamp
        self.chipName = chipName
        self.coreCount = coreCount
        self.totalUsagePercent = min(100, max(0, totalUsagePercent))
        self.userUsagePercent = min(100, max(0, userUsagePercent))
        self.systemUsagePercent = min(100, max(0, systemUsagePercent))
        self.perCoreUsagePercent = perCoreUsagePercent.map { min(100, max(0, $0)) }
        self.loadAverage1m = loadAverage1m
        self.loadAverage5m = loadAverage5m
        self.loadAverage15m = loadAverage15m
        self.thermalLevel = thermalLevel
    }
}

// MARK: - Network Telemetry

public struct RawNetworkCounters: Sendable, Equatable {
    public let timestamp: Date
    public let primaryInterface: String?
    public let localIPAddress: String?
    public let rxBytes: UInt64
    public let txBytes: UInt64

    public init(
        timestamp: Date = Date(),
        primaryInterface: String?,
        localIPAddress: String?,
        rxBytes: UInt64,
        txBytes: UInt64
    ) {
        self.timestamp = timestamp
        self.primaryInterface = primaryInterface
        self.localIPAddress = localIPAddress
        self.rxBytes = rxBytes
        self.txBytes = txBytes
    }
}

public struct NetworkSnapshot: Sendable, Equatable {
    public let timestamp: Date
    public let primaryInterface: String
    public let localIPAddress: String?
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double
    public let sessionRxBytes: UInt64
    public let sessionTxBytes: UInt64

    public init(
        timestamp: Date = Date(),
        primaryInterface: String,
        localIPAddress: String?,
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double,
        sessionRxBytes: UInt64,
        sessionTxBytes: UInt64
    ) {
        self.timestamp = timestamp
        self.primaryInterface = primaryInterface
        self.localIPAddress = localIPAddress
        self.downloadBytesPerSec = max(0, downloadBytesPerSec)
        self.uploadBytesPerSec = max(0, uploadBytesPerSec)
        self.sessionRxBytes = sessionRxBytes
        self.sessionTxBytes = sessionTxBytes
    }
}

// MARK: - Disk & Battery Telemetry

public struct DiskSnapshot: Sendable, Equatable {
    public let volumeName: String
    public let totalBytes: UInt64
    public let availableBytes: UInt64
    public let usedBytes: UInt64

    public init(volumeName: String, totalBytes: UInt64, availableBytes: UInt64) {
        self.volumeName = volumeName
        self.totalBytes = totalBytes
        self.availableBytes = min(totalBytes, availableBytes)
        self.usedBytes = totalBytes >= self.availableBytes ? (totalBytes - self.availableBytes) : 0
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public var usedPercent: Double {
        usedFraction * 100.0
    }
}

public struct BatterySnapshot: Sendable, Equatable {
    public let percentage: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let timeRemainingMinutes: Int?
    public let cycleCount: Int?
    public let healthPercent: Int?
    public let temperatureCelsius: Double?
    public let powerWatts: Double?

    public init(
        percentage: Int,
        isCharging: Bool,
        isPluggedIn: Bool,
        timeRemainingMinutes: Int?,
        cycleCount: Int?,
        healthPercent: Int?,
        temperatureCelsius: Double?,
        powerWatts: Double?
    ) {
        self.percentage = min(100, max(0, percentage))
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.timeRemainingMinutes = timeRemainingMinutes
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
        self.temperatureCelsius = temperatureCelsius
        self.powerWatts = powerWatts
    }

    public var statusDescription: String {
        if isCharging {
            return "正在充电"
        } else if isPluggedIn {
            return percentage >= 99 ? "已充满（电源供电）" : "电源供电（暂未充电）"
        } else {
            return "电池供电"
        }
    }

    public var formattedTimeRemaining: String? {
        guard let mins = timeRemainingMinutes, mins > 0, mins < 60 * 48 else { return nil }
        let hours = mins / 60
        let rem = mins % 60
        if hours > 0 {
            return "\(hours) 小时 \(rem) 分钟"
        }
        return "\(rem) 分钟"
    }
}

public struct SystemTelemetrySnapshot: Sendable, Equatable {
    public let cpu: CPUSnapshot
    public let network: NetworkSnapshot
    public let disk: DiskSnapshot
    public let battery: BatterySnapshot?

    public init(
        cpu: CPUSnapshot,
        network: NetworkSnapshot,
        disk: DiskSnapshot,
        battery: BatterySnapshot?
    ) {
        self.cpu = cpu
        self.network = network
        self.disk = disk
        self.battery = battery
    }
}

public struct TelemetryHistoryPoint: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let cpuUsagePercent: Double
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        cpuUsagePercent: Double,
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double
    ) {
        self.id = id
        self.timestamp = timestamp
        self.cpuUsagePercent = cpuUsagePercent
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
    }
}

public struct TelemetryHistoryBuffer: Sendable, Equatable {
    public let capacity: Int
    public private(set) var points: [TelemetryHistoryPoint]

    public init(capacity: Int = 60) {
        self.capacity = max(2, capacity)
        self.points = []
        self.points.reserveCapacity(self.capacity)
    }

    public mutating func append(_ point: TelemetryHistoryPoint) {
        points.append(point)
        if points.count > capacity {
            points.removeFirst(points.count - capacity)
        }
    }

    public var peakCPUPercent: Double {
        points.map(\.cpuUsagePercent).max() ?? 0
    }

    public var peakDownloadBytesPerSec: Double {
        points.map(\.downloadBytesPerSec).max() ?? 0
    }
}

// MARK: - Menu Bar Multi-Metric Configuration

public struct MenuBarMetricsConfig: Codable, Sendable, Equatable {
    public var showMemory: Bool
    public var showCPU: Bool
    public var showNetwork: Bool

    public init(showMemory: Bool = true, showCPU: Bool = false, showNetwork: Bool = false) {
        self.showMemory = showMemory
        self.showCPU = showCPU
        self.showNetwork = showNetwork
    }
}

// MARK: - Rate Formatters

public extension MemoryFormatters {
    static func formatNetworkRate(_ bytesPerSec: Double) -> String {
        let rate = max(0, bytesPerSec)
        let kib = 1024.0
        let mib = 1024.0 * 1024.0
        let gib = 1024.0 * 1024.0 * 1024.0
        if rate >= gib {
            return String(format: "%.2f GB/s", rate / gib)
        } else if rate >= mib {
            if rate >= 10 * mib {
                return String(format: "%.1f MB/s", rate / mib)
            }
            return String(format: "%.2f MB/s", rate / mib)
        } else if rate >= kib {
            if rate >= 100 * kib {
                return String(format: "%.0f KB/s", rate / kib)
            }
            return String(format: "%.1f KB/s", rate / kib)
        } else {
            return String(format: "%.0f B/s", rate)
        }
    }

    static func formatCompactNetworkRate(_ bytesPerSec: Double) -> String {
        let rate = max(0, bytesPerSec)
        let kib = 1024.0
        let mib = 1024.0 * 1024.0
        if rate >= mib {
            return String(format: "%.1fM", rate / mib)
        } else if rate >= kib {
            return String(format: "%.0fK", rate / kib)
        } else {
            return "0K"
        }
    }
}
