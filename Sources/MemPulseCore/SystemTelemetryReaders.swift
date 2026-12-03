import Darwin
import Foundation
import IOKit
import IOKit.ps

// MARK: - CPU Telemetry Reader

public final class SystemCPUReader: @unchecked Sendable {
    private let lock = NSLock()
    private var previousTicks: [CoreTicks] = []
    private let cachedChipName: String

    public init() {
        self.cachedChipName = Self.readChipBrandString()
    }

    public func readSnapshot() -> CPUSnapshot {
        let currentTicks = readPerCoreTicks()
        let loadAvg = readLoadAverages()
        let thermal = ThermalLevel(processThermalState: ProcessInfo.processInfo.thermalState)

        lock.lock()
        let prev = previousTicks
        previousTicks = currentTicks
        lock.unlock()

        return Self.computeSnapshot(
            previousTicks: prev,
            currentTicks: currentTicks,
            chipName: cachedChipName,
            loadAverages: loadAvg,
            thermalLevel: thermal,
            timestamp: Date()
        )
    }

    public static func computeSnapshot(
        previousTicks: [CoreTicks],
        currentTicks: [CoreTicks],
        chipName: String,
        loadAverages: (Double, Double, Double),
        thermalLevel: ThermalLevel,
        timestamp: Date = Date()
    ) -> CPUSnapshot {
        let coreCount = currentTicks.count
        guard coreCount > 0, previousTicks.count == coreCount else {
            return CPUSnapshot(
                timestamp: timestamp,
                chipName: chipName,
                coreCount: max(coreCount, ProcessInfo.processInfo.processorCount),
                totalUsagePercent: 0,
                userUsagePercent: 0,
                systemUsagePercent: 0,
                perCoreUsagePercent: Array(repeating: 0, count: coreCount),
                loadAverage1m: loadAverages.0,
                loadAverage5m: loadAverages.1,
                loadAverage15m: loadAverages.2,
                thermalLevel: thermalLevel
            )
        }

        var sumUser: UInt64 = 0
        var sumSystem: UInt64 = 0
        var sumTotal: UInt64 = 0
        var perCore: [Double] = []
        perCore.reserveCapacity(coreCount)

        for i in 0..<coreCount {
            let p = previousTicks[i]
            let c = currentTicks[i]
            let dUser = c.user >= p.user ? (c.user - p.user) : 0
            let dNice = c.nice >= p.nice ? (c.nice - p.nice) : 0
            let dSys = c.system >= p.system ? (c.system - p.system) : 0
            let dIdle = c.idle >= p.idle ? (c.idle - p.idle) : 0
            let dTotal = dUser &+ dNice &+ dSys &+ dIdle

            sumUser &+= (dUser &+ dNice)
            sumSystem &+= dSys
            sumTotal &+= dTotal

            if dTotal > 0 {
                let active = dUser &+ dNice &+ dSys
                perCore.append(Double(active) / Double(dTotal) * 100.0)
            } else {
                perCore.append(0)
            }
        }

        let userPct = sumTotal > 0 ? (Double(sumUser) / Double(sumTotal) * 100.0) : 0
        let sysPct = sumTotal > 0 ? (Double(sumSystem) / Double(sumTotal) * 100.0) : 0
        let totalPct = min(100.0, userPct + sysPct)

        return CPUSnapshot(
            timestamp: timestamp,
            chipName: chipName,
            coreCount: coreCount,
            totalUsagePercent: totalPct,
            userUsagePercent: userPct,
            systemUsagePercent: sysPct,
            perCoreUsagePercent: perCore,
            loadAverage1m: loadAverages.0,
            loadAverage5m: loadAverages.1,
            loadAverage15m: loadAverages.2,
            thermalLevel: thermalLevel
        )
    }

    private func readPerCoreTicks() -> [CoreTicks] {
        let hostPort = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, hostPort) }

        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            hostPort,
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &numCpuInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo, cpuCount > 0 else {
            return []
        }
        defer {
            let byteSize = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), byteSize)
        }

        let stride = Int(CPU_STATE_MAX)
        var ticks: [CoreTicks] = []
        ticks.reserveCapacity(Int(cpuCount))
        for core in 0..<Int(cpuCount) {
            let base = core * stride
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            ticks.append(CoreTicks(user: user, system: system, idle: idle, nice: nice))
        }
        return ticks
    }

    private func readLoadAverages() -> (Double, Double, Double) {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            return (loads[0], loads[1], loads[2])
        }
        return (0, 0, 0)
    }

    private static func readChipBrandString() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else {
            return "Apple Silicon"
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else {
            return "Apple Silicon"
        }
        let str = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return str.isEmpty ? "Apple Silicon" : str
    }
}

// MARK: - Network Telemetry Reader

public final class SystemNetworkReader: @unchecked Sendable {
    private let lock = NSLock()
    private var previousCounters: RawNetworkCounters?
    private var baselineRxBytes: UInt64?
    private var baselineTxBytes: UInt64?
    private var accumulatedRxBytes: UInt64 = 0
    private var accumulatedTxBytes: UInt64 = 0

    public init() {}

    public func readSnapshot() -> NetworkSnapshot {
        let current = collectRawCounters()

        lock.lock()
        let prev = previousCounters
        previousCounters = current
        if baselineRxBytes == nil {
            baselineRxBytes = current.rxBytes
            baselineTxBytes = current.txBytes
        }
        let delta = Self.computeRates(previous: prev, current: current)
        if let prev {
            accumulatedRxBytes &+= Self.counterDelta(previous: prev.rxBytes, current: current.rxBytes)
            accumulatedTxBytes &+= Self.counterDelta(previous: prev.txBytes, current: current.txBytes)
        }
        let totalRx = accumulatedRxBytes
        let totalTx = accumulatedTxBytes
        lock.unlock()

        return NetworkSnapshot(
            timestamp: current.timestamp,
            primaryInterface: current.primaryInterface ?? "离线",
            localIPAddress: current.localIPAddress,
            downloadBytesPerSec: delta.downloadBytesPerSec,
            uploadBytesPerSec: delta.uploadBytesPerSec,
            sessionRxBytes: totalRx,
            sessionTxBytes: totalTx
        )
    }

    public static func computeRates(
        previous: RawNetworkCounters?,
        current: RawNetworkCounters
    ) -> (downloadBytesPerSec: Double, uploadBytesPerSec: Double) {
        guard let prev = previous else { return (0, 0) }
        let elapsed = current.timestamp.timeIntervalSince(prev.timestamp)
        guard elapsed > 0.05 else { return (0, 0) }

        let dRx = counterDelta(previous: prev.rxBytes, current: current.rxBytes)
        let dTx = counterDelta(previous: prev.txBytes, current: current.txBytes)
        return (Double(dRx) / elapsed, Double(dTx) / elapsed)
    }

    /// Safely handles 32-bit `if_data` counter wrap-around.
    public static func counterDelta(previous: UInt64, current: UInt64) -> UInt64 {
        if current >= previous {
            return current - previous
        }
        let wrap32: UInt64 = UInt64(UInt32.max) + 1
        if previous < wrap32 && current < wrap32 {
            return (wrap32 - previous) + current
        }
        return 0
    }

    public static func isPhysicalTrafficInterface(_ name: String, flags: UInt32) -> Bool {
        let isUp = (flags & UInt32(IFF_UP)) != 0
        let isRunning = (flags & UInt32(IFF_RUNNING)) != 0
        let isLoopback = (flags & UInt32(IFF_LOOPBACK)) != 0
        guard isUp, isRunning, !isLoopback else { return false }
        // Count physical Wi-Fi/Ethernet (`en*`) and thunderbolt/bridge interfaces;
        // exclude virtual tunnels (`utun*`) and peer-to-peer (`awdl*`, `llw*`, `anpi*`) to avoid double counting.
        return name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }

    private func collectRawCounters() -> RawNetworkCounters {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return RawNetworkCounters(primaryInterface: nil, localIPAddress: nil, rxBytes: 0, txBytes: 0)
        }
        defer { freeifaddrs(first) }

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0
        var ipv4ByInterface: [String: String] = [:]
        var activeInterfaces: [String] = []

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor?.pointee {
            let name = String(cString: ifa.ifa_name)
            let flags = ifa.ifa_flags

            if let addr = ifa.ifa_addr {
                let family = Int32(addr.pointee.sa_family)
                if family == AF_LINK,
                   Self.isPhysicalTrafficInterface(name, flags: flags),
                   let dataPtr = ifa.ifa_data {
                    let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    totalRx &+= UInt64(ifData.ifi_ibytes)
                    totalTx &+= UInt64(ifData.ifi_obytes)
                    if !activeInterfaces.contains(name) {
                        activeInterfaces.append(name)
                    }
                } else if family == AF_INET,
                          Self.isPhysicalTrafficInterface(name, flags: flags) {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(
                        addr,
                        socklen_t(addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    ) == 0 {
                        let ip = String(cString: hostname)
                        if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                            ipv4ByInterface[name] = ip
                        }
                    }
                }
            }
            cursor = ifa.ifa_next
        }

        // Prefer interface that has a real non-link-local IPv4 address (typically en0 Wi-Fi / Ethernet).
        let primary = activeInterfaces.first(where: { ipv4ByInterface[$0] != nil }) ?? activeInterfaces.first
        let localIP = primary.flatMap { ipv4ByInterface[$0] }

        return RawNetworkCounters(
            timestamp: Date(),
            primaryInterface: primary,
            localIPAddress: localIP,
            rxBytes: totalRx,
            txBytes: totalTx
        )
    }
}

// MARK: - Disk & Battery Telemetry Readers

public struct SystemDiskReader: Sendable {
    public init() {}

    public func readRootDiskSnapshot() -> DiskSnapshot {
        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]

        guard let values = try? rootURL.resourceValues(forKeys: keys) else {
            return DiskSnapshot(volumeName: "Macintosh HD", totalBytes: 0, availableBytes: 0)
        }

        let name = values.volumeName ?? "Macintosh HD"
        let total = UInt64(max(0, values.volumeTotalCapacity ?? 0))
        let available: UInt64
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            available = UInt64(important)
        } else {
            available = UInt64(max(0, values.volumeAvailableCapacity ?? 0))
        }

        return DiskSnapshot(volumeName: name, totalBytes: total, availableBytes: available)
    }
}

public struct SystemBatteryReader: Sendable {
    public init() {}

    public func readSnapshot() -> BatterySnapshot? {
        guard let psInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let psList = IOPSCopyPowerSourcesList(psInfo)?.takeRetainedValue() as? [CFTypeRef],
              !psList.isEmpty else {
            return nil
        }

        var percentage: Int?
        var isCharging = false
        var isPluggedIn = false
        var timeRemaining: Int?

        for source in psList {
            guard let desc = IOPSGetPowerSourceDescription(psInfo, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            if let type = desc[kIOPSTypeKey as String] as? String,
               type != (kIOPSInternalBatteryType as String) {
                continue
            }
            let currentCap = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
            if maxCap > 0 {
                percentage = Int((Double(currentCap) / Double(maxCap) * 100.0).rounded())
            }
            isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            if let powerState = desc[kIOPSPowerSourceStateKey as String] as? String {
                isPluggedIn = (powerState == (kIOPSACPowerValue as String))
            }
            if isCharging {
                if let ttf = desc[kIOPSTimeToFullChargeKey as String] as? Int, ttf > 0 {
                    timeRemaining = ttf
                }
            } else if !isPluggedIn {
                if let tte = desc[kIOPSTimeToEmptyKey as String] as? Int, tte > 0 {
                    timeRemaining = tte
                }
            }
            break
        }

        guard let pct = percentage else { return nil }

        let smart = readSmartBatteryDetails()
        return BatterySnapshot(
            percentage: pct,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            timeRemainingMinutes: timeRemaining ?? smart.timeRemainingMinutes,
            cycleCount: smart.cycleCount,
            healthPercent: smart.healthPercent,
            temperatureCelsius: smart.temperatureCelsius,
            powerWatts: smart.powerWatts
        )
    }

    public static func parseSmartBatteryTemperature(rawValue: Int) -> Double? {
        guard rawValue > 0 else { return nil }
        // Apple Silicon SmartBattery reports centi-degrees Celsius (e.g. 3014 -> 30.14 C).
        // Some older Intel models report tenths of Kelvin (e.g. 3032 -> 30.05 C).
        if rawValue >= 500 && rawValue <= 10000 {
            let asCentiC = Double(rawValue) / 100.0
            if asCentiC >= 5.0 && asCentiC <= 85.0 {
                return asCentiC
            }
        }
        let asDeciK = Double(rawValue) / 10.0 - 273.15
        if asDeciK >= 5.0 && asDeciK <= 85.0 {
            return asDeciK
        }
        return nil
    }

    private struct SmartDetails {
        var cycleCount: Int?
        var healthPercent: Int?
        var temperatureCelsius: Double?
        var powerWatts: Double?
        var timeRemainingMinutes: Int?
    }

    private func readSmartBatteryDetails() -> SmartDetails {
        var details = SmartDetails()
        guard let matching = IOServiceMatching("AppleSmartBattery") else { return details }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return details }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return details
        }

        if let cycles = props["CycleCount"] as? Int {
            details.cycleCount = cycles
        }

        let designCap = (props["DesignCapacity"] as? NSNumber)?.doubleValue ?? 0
        let rawMaxCap = (props["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
            ?? (props["NominalChargeCapacity"] as? NSNumber)?.doubleValue
            ?? 0
        if designCap > 0 && rawMaxCap > 0 {
            let health = Int((rawMaxCap / designCap * 100.0).rounded())
            details.healthPercent = min(100, max(1, health))
        }

        if let rawTemp = props["Temperature"] as? Int {
            details.temperatureCelsius = Self.parseSmartBatteryTemperature(rawValue: rawTemp)
        }

        if let voltageMV = (props["Voltage"] as? NSNumber)?.doubleValue,
           let rawAmpNum = props["InstantAmperage"] as? NSNumber {
            // InstantAmperage is signed 64-bit in mA (negative when discharging).
            let signedMA = Int64(bitPattern: rawAmpNum.uint64Value)
            let watts = abs(voltageMV / 1000.0 * Double(signedMA) / 1000.0)
            if watts >= 0.1 && watts < 200.0 {
                details.powerWatts = watts
            }
        }

        if let rem = props["TimeRemaining"] as? Int, rem > 0, rem < 65535 {
            details.timeRemainingMinutes = rem
        }

        return details
    }
}

public final class SystemTelemetryReader: @unchecked Sendable {
    private let cpuReader = SystemCPUReader()
    private let networkReader = SystemNetworkReader()
    private let diskReader = SystemDiskReader()
    private let batteryReader = SystemBatteryReader()

    public init() {}

    public func readSnapshot() -> SystemTelemetrySnapshot {
        SystemTelemetrySnapshot(
            cpu: cpuReader.readSnapshot(),
            network: networkReader.readSnapshot(),
            disk: diskReader.readRootDiskSnapshot(),
            battery: batteryReader.readSnapshot()
        )
    }
}
