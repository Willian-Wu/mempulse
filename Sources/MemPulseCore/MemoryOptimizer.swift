import AppKit
import Darwin
import Foundation

public enum OptimizationError: Error, LocalizedError, Equatable {
    case alreadyInProgress
    case userCancelled
    case requiresPrivileges
    case audioActiveGuard(AudioActivityState)
    case commandFailed(String)
    case protectedTarget(String)
    case processTerminationFailed(pid_t, Int32)

    public var errorDescription: String? {
        switch self {
        case .alreadyInProgress:
            return "正在释放内存中，请稍候"
        case .userCancelled:
            return "已取消管理员授权"
        case .requiresPrivileges:
            return "自动释放需要配置免密 sudo purge 权限"
        case .audioActiveGuard(let activity):
            return "检测到\(activity.summaryDescription)正在运行，已阻止 purge 以防爆音或断麦"
        case .commandFailed(let msg):
            return msg.isEmpty ? "执行 purge 失败" : "释放失败：\(msg)"
        case .protectedTarget(let name):
            return "\(name) 属于系统关键进程，已禁止结束"
        case .processTerminationFailed(let pid, let code):
            return "无法结束进程 \(pid) (errno=\(code))"
        }
    }
}

public protocol PurgeExecuting: Sendable {
    func canRunPasswordlessPurge() async -> Bool
    /// Executes `/usr/sbin/purge`. Returns `true` if passwordless sudo was used.
    func runPurge(allowInteractiveAuth: Bool) async throws -> Bool
}

public struct SystemPurgeExecutor: PurgeExecuting {
    public init() {}

    public func canRunPasswordlessPurge() async -> Bool {
        let result = await runProcess(
            executablePath: "/usr/bin/sudo",
            arguments: ["-n", "-l", "/usr/sbin/purge"]
        )
        return result.exitCode == 0
    }

    public func runPurge(allowInteractiveAuth: Bool) async throws -> Bool {
        // 1. Try passwordless sudo first (zero popup when user configured sudoers).
        let sudoResult = await runProcess(
            executablePath: "/usr/bin/sudo",
            arguments: ["-n", "/usr/sbin/purge"]
        )
        if sudoResult.exitCode == 0 {
            return true
        }

        guard allowInteractiveAuth else {
            throw OptimizationError.requiresPrivileges
        }

        // 2. Fall back to native macOS administrator authorization dialog (supports Touch ID / password).
        let osascriptResult = await runProcess(
            executablePath: "/usr/bin/osascript",
            arguments: [
                "-e",
                #"do shell script "/usr/sbin/purge" with administrator privileges"#
            ]
        )

        if osascriptResult.exitCode == 0 {
            return false
        }

        let stderr = osascriptResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if stderr.contains("-128") || stderr.localizedCaseInsensitiveContains("User canceled") {
            throw OptimizationError.userCancelled
        }
        throw OptimizationError.commandFailed(stderr)
    }

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private func runProcess(executablePath: String, arguments: [String]) async -> ProcessOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                    process.waitUntilExit()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    continuation.resume(
                        returning: ProcessOutput(
                            exitCode: process.terminationStatus,
                            stdout: String(data: outData, encoding: .utf8) ?? "",
                            stderr: String(data: errData, encoding: .utf8) ?? ""
                        )
                    )
                } catch {
                    continuation.resume(
                        returning: ProcessOutput(
                            exitCode: -1,
                            stdout: "",
                            stderr: error.localizedDescription
                        )
                    )
                }
            }
        }
    }
}

public actor MemoryOptimizer {
    private let memoryReader: any MemoryReading
    private let purgeExecutor: any PurgeExecuting
    private let audioDetector: any AudioActivityDetecting
    private let settleDelayNanoseconds: UInt64
    private var isRunning = false

    public init(
        memoryReader: any MemoryReading = SystemMemoryReader(),
        purgeExecutor: any PurgeExecuting = SystemPurgeExecutor(),
        audioDetector: any AudioActivityDetecting = SystemAudioActivityDetector(),
        settleDelayNanoseconds: UInt64 = 350_000_000
    ) {
        self.memoryReader = memoryReader
        self.purgeExecutor = purgeExecutor
        self.audioDetector = audioDetector
        self.settleDelayNanoseconds = settleDelayNanoseconds
    }

    public func canRunPasswordlessPurge() async -> Bool {
        await purgeExecutor.canRunPasswordlessPurge()
    }

    public func currentAudioActivity() -> AudioActivityState {
        audioDetector.currentActivity()
    }

    public func optimize(
        allowInteractiveAuth: Bool,
        forceDespiteActiveAudio: Bool = false
    ) async throws -> OptimizationResult {
        guard !isRunning else {
            throw OptimizationError.alreadyInProgress
        }

        if !forceDespiteActiveAudio {
            let activity = audioDetector.currentActivity()
            if activity.hasActiveAudio {
                throw OptimizationError.audioActiveGuard(activity)
            }
        }

        isRunning = true
        defer { isRunning = false }

        let start = Date()
        let before = try memoryReader.readSnapshot()
        let usedPasswordless = try await purgeExecutor.runPurge(allowInteractiveAuth: allowInteractiveAuth)

        if settleDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: settleDelayNanoseconds)
        }

        let after = try memoryReader.readSnapshot()
        let duration = Date().timeIntervalSince(start)

        return OptimizationResult(
            timestamp: Date(),
            before: before,
            after: after,
            durationSeconds: duration,
            usedPasswordlessSudo: usedPasswordless
        )
    }
}

public enum AutoGuardDecision: Sendable, Equatable {
    case none
    case trigger(reason: String)
}

public enum AutoGuardEvaluator {
    public static func evaluate(
        snapshot: MemorySnapshot,
        settings: AutoGuardSettings,
        lastTriggerDate: Date?,
        now: Date = Date()
    ) -> AutoGuardDecision {
        guard settings.isEnabled else { return .none }

        if let last = lastTriggerDate {
            let cooldownSeconds = TimeInterval(settings.cooldownMinutes * 60)
            if now.timeIntervalSince(last) < cooldownSeconds {
                return .none
            }
        }

        if settings.triggerOnSystemWarning && snapshot.pressureLevel != .normal {
            return .trigger(
                reason: "系统内存压力进入「\(snapshot.pressureLevel.displayName)」状态（当前压力 \(snapshot.pressurePercent)%）"
            )
        }

        if snapshot.pressurePercent >= settings.pressureThresholdPercent {
            return .trigger(
                reason: "内存压力达到 \(snapshot.pressurePercent)%（超过设定阈值 \(settings.pressureThresholdPercent)%）"
            )
        }

        return .none
    }
}

public enum ProcessTerminator {
    public static func terminateGroup(_ group: AppMemoryGroup, force: Bool) throws {
        guard !group.isProtected else {
            throw OptimizationError.protectedTarget(group.displayName)
        }

        let currentUID = getuid()
        let selfPID = getpid()

        // Prefer NSRunningApplication termination for GUI apps so they can save state cleanly.
        if let app = NSRunningApplication(processIdentifier: group.primaryPID),
           group.primaryPID != selfPID {
            let succeeded = force ? app.forceTerminate() : app.terminate()
            if succeeded && !force {
                return
            }
        }

        // Send POSIX signal to remaining non-protected user-owned processes in this group.
        let signal: Int32 = force ? SIGKILL : SIGTERM
        var lastError: (pid_t, Int32)?
        var signaledAny = false

        for item in group.processes {
            guard !item.isProtected, item.pid != selfPID, item.uid == currentUID else { continue }
            if kill(item.pid, signal) == 0 {
                signaledAny = true
            } else {
                let err = errno
                if err != ESRCH {
                    lastError = (item.pid, err)
                }
            }
        }

        if !signaledAny, let (pid, err) = lastError {
            throw OptimizationError.processTerminationFailed(pid, err)
        }
    }

    public static func terminateProcess(_ item: ProcessMemoryItem, force: Bool) throws {
        guard !item.isProtected else {
            throw OptimizationError.protectedTarget(item.name)
        }
        guard item.pid != getpid() else {
            throw OptimizationError.protectedTarget(item.name)
        }
        guard item.uid == getuid() else {
            throw OptimizationError.processTerminationFailed(item.pid, EPERM)
        }

        let signal: Int32 = force ? SIGKILL : SIGTERM
        if kill(item.pid, signal) != 0 {
            let err = errno
            if err != ESRCH {
                throw OptimizationError.processTerminationFailed(item.pid, err)
            }
        }
    }
}
