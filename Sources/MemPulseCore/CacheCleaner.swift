import Foundation

public enum CacheCategory: String, CaseIterable, Sendable, Codable, Identifiable {
    case developer
    case browser
    case system

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .developer: return "开发构建缓存"
        case .browser: return "浏览器静态缓存"
        case .system: return "日志与临时文件"
        }
    }
}

public struct CacheTargetSpec: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let category: CacheCategory
    public let detail: String
    public let relativePath: String
    public let defaultSelected: Bool

    public init(
        id: String,
        name: String,
        category: CacheCategory,
        detail: String,
        relativePath: String,
        defaultSelected: Bool = true
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.detail = detail
        self.relativePath = relativePath
        self.defaultSelected = defaultSelected
    }
}

public struct ScannedCacheItem: Identifiable, Sendable, Equatable {
    public var id: String { spec.id }
    public let spec: CacheTargetSpec
    public let directoryURL: URL
    public let sizeBytes: UInt64
    public let fileCount: Int
    public let exists: Bool

    public init(
        spec: CacheTargetSpec,
        directoryURL: URL,
        sizeBytes: UInt64,
        fileCount: Int,
        exists: Bool
    ) {
        self.spec = spec
        self.directoryURL = directoryURL
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.exists = exists
    }
}

public struct CacheCleanResult: Sendable, Equatable {
    public let freedBytes: UInt64
    public let cleanedTargetsCount: Int
    public let removedEntriesCount: Int
    public let skippedEntriesCount: Int

    public init(
        freedBytes: UInt64,
        cleanedTargetsCount: Int,
        removedEntriesCount: Int,
        skippedEntriesCount: Int
    ) {
        self.freedBytes = freedBytes
        self.cleanedTargetsCount = cleanedTargetsCount
        self.removedEntriesCount = removedEntriesCount
        self.skippedEntriesCount = skippedEntriesCount
    }
}

public struct CacheCleaner: Sendable {
    public let homeDirectory: URL
    public let specs: [CacheTargetSpec]

    public static let defaultSpecs: [CacheTargetSpec] = [
        CacheTargetSpec(
            id: "xcode-deriveddata",
            name: "Xcode DerivedData",
            category: .developer,
            detail: "Xcode 编译中间产物与索引（下次构建自动重建）",
            relativePath: "Library/Developer/Xcode/DerivedData",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "coresimulator-caches",
            name: "Xcode 模拟器缓存",
            category: .developer,
            detail: "iOS/macOS 模拟器运行时缓存",
            relativePath: "Library/Developer/CoreSimulator/Caches",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "homebrew-cache",
            name: "Homebrew 下载缓存",
            category: .developer,
            detail: "brew 安装包历史压缩包缓存",
            relativePath: "Library/Caches/Homebrew",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "npm-cache",
            name: "npm 依赖缓存",
            category: .developer,
            detail: "~/.npm/_cacache 本地包缓存",
            relativePath: ".npm/_cacache",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "pnpm-cache",
            name: "pnpm 缓存",
            category: .developer,
            detail: "pnpm 元数据与临时缓存",
            relativePath: "Library/Caches/pnpm",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "yarn-cache",
            name: "Yarn 缓存",
            category: .developer,
            detail: "Yarn 包管理器本地缓存",
            relativePath: "Library/Caches/Yarn",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "pip-cache",
            name: "Python pip 缓存",
            category: .developer,
            detail: "pip wheel 与 HTTP 下载缓存",
            relativePath: "Library/Caches/pip",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "uv-cache",
            name: "Python uv 缓存",
            category: .developer,
            detail: "uv 包管理器本地缓存",
            relativePath: "Library/Caches/uv",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "swiftpm-cache",
            name: "SwiftPM 缓存",
            category: .developer,
            detail: "Swift Package Manager 依赖仓库缓存",
            relativePath: "Library/Caches/org.swift.swiftpm",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "cocoapods-cache",
            name: "CocoaPods 缓存",
            category: .developer,
            detail: "CocoaPods podspecs 与下载包缓存",
            relativePath: "Library/Caches/CocoaPods",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "chrome-cache",
            name: "Google Chrome 缓存",
            category: .browser,
            detail: "仅清理网页静态资源缓存，不碰登录态、书签和插件",
            relativePath: "Library/Caches/Google/Chrome",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "safari-cache",
            name: "Safari 缓存",
            category: .browser,
            detail: "仅清理网页缓存，保留历史与登录状态",
            relativePath: "Library/Caches/com.apple.Safari",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "edge-cache",
            name: "Microsoft Edge 缓存",
            category: .browser,
            detail: "仅清理网页静态资源缓存，保留账户与扩展",
            relativePath: "Library/Caches/Microsoft Edge",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "arc-cache",
            name: "Arc 浏览器缓存",
            category: .browser,
            detail: "仅清理网页静态资源缓存，保留空间与登录态",
            relativePath: "Library/Caches/company.thebrowser.Browser",
            defaultSelected: true
        ),
        CacheTargetSpec(
            id: "user-logs",
            name: "用户应用日志",
            category: .system,
            detail: "~/Library/Logs 历史运行与诊断日志",
            relativePath: "Library/Logs",
            defaultSelected: false
        )
    ]

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        specs: [CacheTargetSpec] = CacheCleaner.defaultSpecs
    ) {
        self.homeDirectory = homeDirectory
        self.specs = specs
    }

    public func scanAll() -> [ScannedCacheItem] {
        let fm = FileManager.default
        var results: [ScannedCacheItem] = []
        results.reserveCapacity(specs.count)

        for spec in specs {
            let dirURL = homeDirectory.appendingPathComponent(spec.relativePath, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let (bytes, files) = measureDirectory(at: dirURL)
            if bytes > 0 || files > 0 {
                results.append(
                    ScannedCacheItem(
                        spec: spec,
                        directoryURL: dirURL,
                        sizeBytes: bytes,
                        fileCount: files,
                        exists: true
                    )
                )
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.spec.name < rhs.spec.name
        }
    }

    public func clean(items: [ScannedCacheItem]) -> CacheCleanResult {
        let fm = FileManager.default
        let resolvedHome = homeDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        var totalFreed: UInt64 = 0
        var cleanedTargets = 0
        var removedCount = 0
        var skippedCount = 0

        for item in items {
            let targetURL = item.directoryURL.resolvingSymlinksInPath().standardizedFileURL
            guard isSafeTargetDirectory(targetURL.path, insideHome: resolvedHome) else {
                skippedCount += 1
                continue
            }

            let (beforeBytes, _) = measureDirectory(at: targetURL)
            guard let children = try? fm.contentsOfDirectory(
                at: targetURL,
                includingPropertiesForKeys: nil,
                options: []
            ) else {
                skippedCount += 1
                continue
            }

            var targetRemovedAny = false
            for child in children {
                let resolvedChild = child.resolvingSymlinksInPath().standardizedFileURL
                guard resolvedChild.path.hasPrefix(targetURL.path + "/") else {
                    skippedCount += 1
                    continue
                }
                do {
                    try fm.removeItem(at: child)
                    removedCount += 1
                    targetRemovedAny = true
                } catch {
                    // File may be held open by a running app; skip safely.
                    skippedCount += 1
                }
            }

            let (afterBytes, _) = measureDirectory(at: targetURL)
            if beforeBytes > afterBytes {
                totalFreed &+= (beforeBytes - afterBytes)
            }
            if targetRemovedAny {
                cleanedTargets += 1
            }
        }

        return CacheCleanResult(
            freedBytes: totalFreed,
            cleanedTargetsCount: cleanedTargets,
            removedEntriesCount: removedCount,
            skippedEntriesCount: skippedCount
        )
    }

    public func isSafeTargetDirectory(_ targetPath: String, insideHome homePath: String) -> Bool {
        let cleanHome = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        let cleanTarget = targetPath.hasSuffix("/") ? String(targetPath.dropLast()) : targetPath
        guard cleanTarget.hasPrefix(cleanHome + "/") else { return false }

        let relative = String(cleanTarget.dropFirst(cleanHome.count + 1))
        // Never allow deleting top-level user directories like Library, Library/Caches, Desktop, Documents.
        let forbiddenRelatives: Set<String> = [
            "",
            "Library",
            "Library/Caches",
            "Library/Developer",
            "Desktop",
            "Documents",
            "Downloads"
        ]
        return !forbiddenRelatives.contains(relative)
    }

    private func measureDirectory(at url: URL) -> (bytes: UInt64, files: Int) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return (0, 0)
        }

        var totalBytes: UInt64 = 0
        var fileCount = 0

        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isRegularFile == true else {
                continue
            }
            fileCount += 1
            if let allocated = vals.totalFileAllocatedSize ?? vals.fileAllocatedSize {
                totalBytes &+= UInt64(max(0, allocated))
            } else if let size = vals.fileSize {
                totalBytes &+= UInt64(max(0, size))
            }
        }

        return (totalBytes, fileCount)
    }
}
