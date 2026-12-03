import Darwin
import Foundation

public struct RawProcessInfo: Sendable, Equatable {
    public let pid: pid_t
    public let ppid: pid_t
    public let uid: uid_t
    public let name: String
    public let executablePath: String
    public let footprintBytes: UInt64
    public let isEstimatedResident: Bool

    public init(
        pid: pid_t,
        ppid: pid_t,
        uid: uid_t,
        name: String,
        executablePath: String,
        footprintBytes: UInt64,
        isEstimatedResident: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.executablePath = executablePath
        self.footprintBytes = footprintBytes
        self.isEstimatedResident = isEstimatedResident
    }
}

public struct RunningAppMetadata: Sendable, Equatable {
    public let pid: pid_t
    public let localizedName: String
    public let bundlePath: String?
    public let bundleIdentifier: String?
    public let isRegularApp: Bool

    public init(
        pid: pid_t,
        localizedName: String,
        bundlePath: String?,
        bundleIdentifier: String?,
        isRegularApp: Bool
    ) {
        self.pid = pid
        self.localizedName = localizedName
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.isRegularApp = isRegularApp
    }
}

public protocol ProcessScanning: Sendable {
    func scanAppGroups(runningApps: [RunningAppMetadata]) -> [AppMemoryGroup]
}

public enum AppBundleGrouper {
    /// Core macOS processes and bundle identifiers that must never be casually terminated.
    public static let protectedProcessNames: Set<String> = [
        "kernel_task",
        "launchd",
        "WindowServer",
        "loginwindow",
        "Finder",
        "Dock",
        "SystemUIServer",
        "ControlCenter",
        "NotificationCenter",
        "CoreServicesUIAgent",
        "UserEventAgent",
        "cfprefsd",
        "distnoted",
        "mds",
        "mds_stores",
        "logd",
        "opendirectoryd",
        "securityd",
        "trustd",
        "tccd",
        "coreaudiod",
        "bluetoothd",
        "airportd",
        "runningboardd",
        "launchservicesd",
        "Spotlight",
        "UniversalControl",
        "AirPlayUIAgent",
        "MemPulse"
    ]

    public static let protectedBundleIdentifiers: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.loginwindow",
        "com.apple.Spotlight",
        "com.apple.universalcontrol",
        "com.mempulse.app"
    ]

    /// Extracts the outermost `.app` bundle path from an executable path.
    /// Example:
    /// `/Applications/Google Chrome.app/Contents/Frameworks/.../Google Chrome Helper.app/Contents/MacOS/...`
    /// -> `/Applications/Google Chrome.app`
    public static func outermostAppBundlePath(from executablePath: String) -> String? {
        guard !executablePath.isEmpty else { return nil }
        let normalized = executablePath.hasPrefix("/") ? executablePath : "/" + executablePath
        let components = normalized.split(separator: "/", omittingEmptySubsequences: true)
        var built = ""
        for component in components {
            built += "/\(component)"
            if component.hasSuffix(".app") {
                return built
            }
        }
        return nil
    }

    /// Derives a friendly display name from an `.app` bundle path if no localized app name is available.
    public static func bundleDisplayName(from bundlePath: String) -> String {
        let last = URL(fileURLWithPath: bundlePath).lastPathComponent
        if last.hasSuffix(".app") {
            return String(last.dropLast(4))
        }
        return last
    }

    public static func isProtectedProcess(
        pid: pid_t,
        uid: uid_t,
        name: String,
        bundleIdentifier: String?,
        currentPID: pid_t
    ) -> Bool {
        if pid <= 1 || pid == currentPID {
            return true
        }
        // System/root accounts (uid < 500 on macOS) are protected from casual termination.
        if uid < 500 {
            return true
        }
        if protectedProcessNames.contains(name) {
            return true
        }
        if let bundleID = bundleIdentifier, protectedBundleIdentifiers.contains(bundleID) {
            return true
        }
        return false
    }

    /// Groups raw processes by outermost `.app` bundle (merging Chrome/WeChat/Electron/Xcode helpers),
    /// or by process name for standalone CLI/daemon processes.
    public static func group(
        processes: [RawProcessInfo],
        runningApps: [RunningAppMetadata],
        currentPID: pid_t = getpid(),
        minimumFootprintBytes: UInt64 = 1024 * 1024 // 1 MB threshold to keep list focused
    ) -> [AppMemoryGroup] {
        var runningByPID: [pid_t: RunningAppMetadata] = [:]
        var runningByBundlePath: [String: RunningAppMetadata] = [:]
        for app in runningApps {
            runningByPID[app.pid] = app
            if let path = app.bundlePath {
                if let existing = runningByBundlePath[path] {
                    if app.isRegularApp && !existing.isRegularApp {
                        runningByBundlePath[path] = app
                    }
                } else {
                    runningByBundlePath[path] = app
                }
            }
        }

        struct Bucket {
            var id: String
            var displayName: String
            var bundlePath: String?
            var bundleIdentifier: String?
            var runningAppPID: pid_t?
            var isGUIApp: Bool
            var items: [ProcessMemoryItem]
        }

        var buckets: [String: Bucket] = [:]

        for proc in processes {
            guard proc.pid > 0, proc.footprintBytes > 0 else { continue }

            let directRunning = runningByPID[proc.pid]
            let resolvedBundlePath = outermostAppBundlePath(from: proc.executablePath)
                ?? directRunning?.bundlePath.flatMap { outermostAppBundlePath(from: $0) ?? $0 }

            let bundleRunning = resolvedBundlePath.flatMap { runningByBundlePath[$0] }
            let matchedRunning = bundleRunning ?? directRunning

            let bundleIdentifier = matchedRunning?.bundleIdentifier
            let displayName: String
            let groupID: String

            if let bundlePath = resolvedBundlePath {
                groupID = "bundle:\(bundlePath)"
                if let locName = matchedRunning?.localizedName, !locName.isEmpty {
                    displayName = locName
                } else {
                    displayName = bundleDisplayName(from: bundlePath)
                }
            } else {
                let fallbackName = proc.name.isEmpty
                    ? URL(fileURLWithPath: proc.executablePath).lastPathComponent
                    : proc.name
                let cleanName = fallbackName.isEmpty ? "PID \(proc.pid)" : fallbackName
                groupID = "proc:\(cleanName)"
                displayName = cleanName
            }

            let procProtected = isProtectedProcess(
                pid: proc.pid,
                uid: proc.uid,
                name: proc.name,
                bundleIdentifier: bundleIdentifier,
                currentPID: currentPID
            ) || protectedProcessNames.contains(displayName)

            let item = ProcessMemoryItem(
                pid: proc.pid,
                ppid: proc.ppid,
                uid: proc.uid,
                name: proc.name.isEmpty ? displayName : proc.name,
                executablePath: proc.executablePath,
                footprintBytes: proc.footprintBytes,
                isEstimatedResident: proc.isEstimatedResident,
                isProtected: procProtected
            )

            if var existing = buckets[groupID] {
                existing.items.append(item)
                if existing.runningAppPID == nil, let rpid = matchedRunning?.pid {
                    existing.runningAppPID = rpid
                }
                if existing.bundleIdentifier == nil, let bid = bundleIdentifier {
                    existing.bundleIdentifier = bid
                }
                if matchedRunning?.isRegularApp == true {
                    existing.isGUIApp = true
                }
                buckets[groupID] = existing
            } else {
                buckets[groupID] = Bucket(
                    id: groupID,
                    displayName: displayName,
                    bundlePath: resolvedBundlePath,
                    bundleIdentifier: bundleIdentifier,
                    runningAppPID: matchedRunning?.pid,
                    isGUIApp: matchedRunning?.isRegularApp ?? (resolvedBundlePath != nil),
                    items: [item]
                )
            }
        }

        var groups: [AppMemoryGroup] = []
        groups.reserveCapacity(buckets.count)

        for bucket in buckets.values {
            let sortedItems = bucket.items.sorted { lhs, rhs in
                if lhs.footprintBytes != rhs.footprintBytes {
                    return lhs.footprintBytes > rhs.footprintBytes
                }
                return lhs.pid < rhs.pid
            }

            let totalFootprint = sortedItems.reduce(UInt64(0)) { $0 &+ $1.footprintBytes }
            guard totalFootprint >= minimumFootprintBytes else { continue }

            let primaryPID = bucket.runningAppPID ?? sortedItems.first?.pid ?? 0
            let isProtected = sortedItems.contains(where: { $0.isProtected })
                || protectedProcessNames.contains(bucket.displayName)
                || (bucket.bundleIdentifier.map { protectedBundleIdentifiers.contains($0) } ?? false)

            groups.append(
                AppMemoryGroup(
                    id: bucket.id,
                    displayName: bucket.displayName,
                    bundlePath: bucket.bundlePath,
                    bundleIdentifier: bucket.bundleIdentifier,
                    primaryPID: primaryPID,
                    totalFootprintBytes: totalFootprint,
                    processes: sortedItems,
                    isProtected: isProtected,
                    isGUIApp: bucket.isGUIApp
                )
            )
        }

        return groups.sorted { lhs, rhs in
            if lhs.totalFootprintBytes != rhs.totalFootprintBytes {
                return lhs.totalFootprintBytes > rhs.totalFootprintBytes
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }
}

public struct SystemProcessScanner: ProcessScanning {
    private let minimumFootprintBytes: UInt64

    public init(minimumFootprintBytes: UInt64 = 1024 * 1024) {
        self.minimumFootprintBytes = minimumFootprintBytes
    }

    public func scanAppGroups(runningApps: [RunningAppMetadata]) -> [AppMemoryGroup] {
        let rawProcesses = collectRawProcesses()
        return AppBundleGrouper.group(
            processes: rawProcesses,
            runningApps: runningApps,
            currentPID: getpid(),
            minimumFootprintBytes: minimumFootprintBytes
        )
    }

    public func collectRawProcesses() -> [RawProcessInfo] {
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }

        let capacity = Int(estimatedCount) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let bufferSize = Int32(capacity * MemoryLayout<pid_t>.size)
        // NOTE: Darwin's proc_listallpids returns the NUMBER OF PIDS, not bytes.
        let actualCount = Int(proc_listallpids(&pids, bufferSize))
        guard actualCount > 0 else { return [] }

        let count = min(actualCount, capacity)
        var results: [RawProcessInfo] = []
        results.reserveCapacity(count)

        var pathBuffer = [CChar](repeating: 0, count: 4096)

        for index in 0..<count {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var footprint: UInt64 = 0
            var isEstimatedResident = false

            var rusage = rusage_info_v4()
            let rusageResult = withUnsafeMutablePointer(to: &rusage) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rusagePtr)
                }
            }

            if rusageResult == 0 {
                footprint = rusage.ri_phys_footprint
            } else {
                var taskInfo = proc_taskinfo()
                let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
                let ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize)
                if ret == taskInfoSize {
                    footprint = taskInfo.pti_resident_size
                    isEstimatedResident = true
                } else {
                    continue
                }
            }

            guard footprint > 0 else { continue }

            var bsdInfo = proc_bsdinfo()
            let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
            let bsdRet = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize)

            let ppid: pid_t = bsdRet == bsdSize ? pid_t(bsdInfo.pbi_ppid) : 0
            let uid: uid_t = bsdRet == bsdSize ? bsdInfo.pbi_uid : 0

            pathBuffer[0] = 0
            let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let executablePath = pathLen > 0 ? String(cString: pathBuffer) : ""

            let processName: String
            if bsdRet == bsdSize {
                let nameFromBSD = withUnsafePointer(to: &bsdInfo.pbi_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) * 2) {
                        String(cString: $0)
                    }
                }
                if !nameFromBSD.isEmpty {
                    processName = nameFromBSD
                } else {
                    processName = withUnsafePointer(to: &bsdInfo.pbi_comm) { ptr in
                        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) {
                            String(cString: $0)
                        }
                    }
                }
            } else if !executablePath.isEmpty {
                processName = URL(fileURLWithPath: executablePath).lastPathComponent
            } else {
                processName = "PID \(pid)"
            }

            results.append(
                RawProcessInfo(
                    pid: pid,
                    ppid: ppid,
                    uid: uid,
                    name: processName,
                    executablePath: executablePath,
                    footprintBytes: footprint,
                    isEstimatedResident: isEstimatedResident
                )
            )
        }

        return results
    }
}
