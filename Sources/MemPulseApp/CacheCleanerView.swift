import MemPulseCore
import SwiftUI

struct CacheCleanerView: View {
    @ObservedObject var store: MemPulseStore
    @State private var confirmClean = false

    private var totalScannedBytes: UInt64 {
        store.cacheItems.reduce(0) { $0 &+ $1.sizeBytes }
    }

    private var selectedItems: [ScannedCacheItem] {
        store.cacheItems.filter { store.selectedCacheIDs.contains($0.id) }
    }

    private var selectedBytes: UInt64 {
        selectedItems.reduce(0) { $0 &+ $1.sizeBytes }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                summaryCard

                if confirmClean {
                    confirmCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if store.isScanningCaches && store.cacheItems.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("正在扫描开发构建与浏览器缓存目录…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                    .memCard()
                } else if store.cacheItems.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.green)
                        Text("当前没有可清理的大体积缓存")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("点击上方「重新扫描」可随时复查")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                    .memCard()
                } else {
                    ForEach(CacheCategory.allCases) { category in
                        let items = store.cacheItems.filter { $0.spec.category == category }
                        if !items.isEmpty {
                            categoryCard(category: category, items: items)
                        }
                    }
                }
            }
            .padding(12)
        }
        .animation(.easeInOut(duration: 0.18), value: confirmClean)
        .onAppear {
            if store.lastCacheScanDate == nil && !store.isScanningCaches {
                Task { await store.scanCaches() }
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("安全缓存清理")
                        .font(.system(size: 12, weight: .semibold))
                    Text("仅清理白名单内的编译缓存、下载包和网页静态缓存，绝不触碰项目源码、登录态、书签与配置。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(MemoryFormatters.formatBytes(selectedBytes))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(selectedBytes > 0 ? MemTheme.appMemory : .secondary)
                        .monospacedDigit()
                    Text("共扫描 \(MemoryFormatters.formatBytes(totalScannedBytes))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            HStack(spacing: 8) {
                Button {
                    Task { await store.scanCaches() }
                } label: {
                    HStack(spacing: 4) {
                        if store.isScanningCaches {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(store.isScanningCaches ? "扫描中…" : "重新扫描")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(store.isScanningCaches || store.isCleaningCaches)

                Button {
                    confirmClean = true
                } label: {
                    HStack(spacing: 5) {
                        if store.isCleaningCaches {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(
                            store.isCleaningCaches
                                ? "正在清理…"
                                : "清理已选 (\(selectedItems.count) 项)"
                        )
                        .font(.system(size: 11.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(MemTheme.appMemory)
                .disabled(selectedItems.isEmpty || store.isCleaningCaches || store.isScanningCaches)
            }
        }
        .memCard()
    }

    private var confirmCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 13))
            Text("确认清理所选 \(selectedItems.count) 项缓存（约 \(MemoryFormatters.formatBytes(selectedBytes))）？")
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("取消") {
                confirmClean = false
            }
            .controlSize(.small)
            Button("确认清理") {
                confirmClean = false
                Task { await store.cleanSelectedCaches() }
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.30), lineWidth: 0.8)
        )
    }

    private func categoryCard(category: CacheCategory, items: [ScannedCacheItem]) -> some View {
        let categoryBytes = items.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
        let icon: String = switch category {
        case .developer: "hammer.fill"
        case .browser: "globe"
        case .system: "doc.text.fill"
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MemTheme.appMemory)
                Text(category.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Text(MemoryFormatters.formatBytes(categoryBytes))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Divider().opacity(0.5)

            VStack(spacing: 4) {
                ForEach(items) { item in
                    let isSelected = store.selectedCacheIDs.contains(item.id)
                    HStack(alignment: .top, spacing: 8) {
                        Toggle(
                            isOn: Binding(
                                get: { isSelected },
                                set: { checked in
                                    if checked {
                                        store.selectedCacheIDs.insert(item.id)
                                    } else {
                                        store.selectedCacheIDs.remove(item.id)
                                    }
                                }
                            )
                        ) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(item.spec.name)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(item.spec.detail)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: 4)

                        VStack(alignment: .trailing, spacing: 1.5) {
                            Text(MemoryFormatters.formatBytes(item.sizeBytes))
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Text("\(item.fileCount) 文件")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                        }

                        Button {
                            store.revealInFinder(item.directoryURL)
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.primary.opacity(0.05))
                                )
                        }
                        .buttonStyle(.plain)
                        .help("在访达中查看：\(item.directoryURL.path)")
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .memCard()
    }
}
