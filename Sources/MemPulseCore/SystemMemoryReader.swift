import Darwin
import Foundation

public struct RawVMStats: Sendable, Equatable {
    public let internalPageCount: UInt64
    public let purgeableCount: UInt64
    public let wireCount: UInt64
    public let compressorPageCount: UInt64
    public let uncompressedPagesInCompressor: UInt64
    public let externalPageCount: UInt64
    public let freeCount: UInt64
    public let speculativeCount: UInt64

    public init(
        internalPageCount: UInt64,
        purgeableCount: UInt64,
        wireCount: UInt64,
        compressorPageCount: UInt64,
        uncompressedPagesInCompressor: UInt64,
        externalPageCount: UInt64,
        freeCount: UInt64,
        speculativeCount: UInt64
    ) {
        self.internalPageCount = internalPageCount
        self.purgeableCount = purgeableCount
        self.wireCount = wireCount
        self.compressorPageCount = compressorPageCount
        self.uncompressedPagesInCompressor = uncompressedPagesInCompressor
        self.externalPageCount = externalPageCount
        self.freeCount = freeCount
        self.speculativeCount = speculativeCount
    }
}

public protocol MemoryReading: Sendable {
    func readSnapshot() throws -> MemorySnapshot
}

public enum MemoryReaderError: Error, LocalizedError, Equatable {
    case hostStatisticsFailed(kern_return_t)
    case totalMemoryUnavailable

    public var errorDescription: String? {
        switch self {
        case .hostStatisticsFailed(let code):
            return "无法读取内核内存统计信息 (kern_return_t=\(code))"
        case .totalMemoryUnavailable:
            return "无法读取系统总物理内存大小"
        }
    }
}

public struct SystemMemoryReader: MemoryReading {
    public init() {}

    public func readSnapshot() throws -> MemorySnapshot {
        let totalBytes = try readTotalPhysicalMemory()
        let (vmStats, pageSize) = try readVMStatistics()
        let swap = readSwapUsage()
        let memoryStatusLevel = readInt32Sysctl("kern.memorystatus_level")
        let pressureKernelLevel = readInt32Sysctl("kern.memorystatus_vm_pressure_level") ?? 1

        return Self.computeSnapshot(
            totalBytes: totalBytes,
            pageSize: pageSize,
            vmStats: vmStats,
            swap: swap,
            memoryStatusLevel: memoryStatusLevel,
            pressureLevel: MemoryPressureLevel(kernelLevel: pressureKernelLevel),
            timestamp: Date()
        )
    }

    /// Pure deterministic calculation matching macOS Activity Monitor formulas.
    public static func computeSnapshot(
        totalBytes: UInt64,
        pageSize: UInt64,
        vmStats: RawVMStats,
        swap: SwapUsage,
        memoryStatusLevel: Int32?,
        pressureLevel: MemoryPressureLevel,
        timestamp: Date = Date()
    ) -> MemorySnapshot {
        let appPages = vmStats.internalPageCount >= vmStats.purgeableCount
            ? (vmStats.internalPageCount - vmStats.purgeableCount)
            : 0

        let appBytes = appPages &* pageSize
        let wiredBytes = vmStats.wireCount &* pageSize
        let compressedBytes = vmStats.compressorPageCount &* pageSize
        let storedInCompressorBytes = vmStats.uncompressedPagesInCompressor &* pageSize
        let purgeableBytes = vmStats.purgeableCount &* pageSize
        let cachedFilesBytes = (vmStats.externalPageCount &+ vmStats.purgeableCount) &* pageSize

        // In XNU vm_statistics64, free_count includes speculative_count.
        let pureFreePages = vmStats.freeCount >= vmStats.speculativeCount
            ? (vmStats.freeCount - vmStats.speculativeCount)
            : vmStats.freeCount
        let freeBytes = pureFreePages &* pageSize

        let rawUsed = appBytes &+ wiredBytes &+ compressedBytes
        let usedBytes = min(totalBytes, rawUsed)
        let availableBytes = totalBytes >= usedBytes ? (totalBytes - usedBytes) : 0

        let pressurePercent: Int
        if let level = memoryStatusLevel {
            pressurePercent = min(100, max(0, 100 - Int(level)))
        } else if totalBytes > 0 {
            let weighted = Double(usedBytes) + Double(swap.usedBytes) * 0.35
            pressurePercent = min(100, max(0, Int((weighted / Double(totalBytes) * 100.0).rounded())))
        } else {
            pressurePercent = 0
        }

        return MemorySnapshot(
            timestamp: timestamp,
            totalBytes: totalBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            storedInCompressorBytes: storedInCompressorBytes,
            cachedFilesBytes: cachedFilesBytes,
            purgeableBytes: purgeableBytes,
            freeBytes: freeBytes,
            usedBytes: usedBytes,
            availableBytes: availableBytes,
            swap: swap,
            pressureLevel: pressureLevel,
            pressurePercent: pressurePercent
        )
    }

    private func readTotalPhysicalMemory() throws -> UInt64 {
        var memsize: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &memsize, &size, nil, 0) == 0, memsize > 0 else {
            throw MemoryReaderError.totalMemoryUnavailable
        }
        return memsize
    }

    private func readVMStatistics() throws -> (RawVMStats, UInt64) {
        let hostPort = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, hostPort) }

        var pageSize: vm_size_t = 0
        let pageKR = host_page_size(hostPort, &pageSize)
        let effectivePageSize: UInt64 = (pageKR == KERN_SUCCESS && pageSize > 0)
            ? UInt64(pageSize)
            : UInt64(vm_kernel_page_size)

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            throw MemoryReaderError.hostStatisticsFailed(kr)
        }

        let raw = RawVMStats(
            internalPageCount: UInt64(vmStats.internal_page_count),
            purgeableCount: UInt64(vmStats.purgeable_count),
            wireCount: UInt64(vmStats.wire_count),
            compressorPageCount: UInt64(vmStats.compressor_page_count),
            uncompressedPagesInCompressor: UInt64(vmStats.total_uncompressed_pages_in_compressor),
            externalPageCount: UInt64(vmStats.external_page_count),
            freeCount: UInt64(vmStats.free_count),
            speculativeCount: UInt64(vmStats.speculative_count)
        )
        return (raw, effectivePageSize)
    }

    private func readSwapUsage() -> SwapUsage {
        var xsw = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &xsw, &size, nil, 0) == 0 else {
            return .zero
        }
        return SwapUsage(
            totalBytes: xsw.xsu_total,
            usedBytes: xsw.xsu_used,
            freeBytes: xsw.xsu_avail,
            isEncrypted: xsw.xsu_encrypted != 0
        )
    }

    private func readInt32Sysctl(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else {
            return nil
        }
        return value
    }
}
