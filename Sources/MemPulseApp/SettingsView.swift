import MemPulseCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: MemPulseStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // MARK: - Display & Polling
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(icon: "menubar.rectangle", title: "菜单栏与刷新")

                    HStack {
                        Text("内存显示格式")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: $store.menuBarStyle) {
                            ForEach(MenuBarDisplayStyle.allCases) { style in
                                Text(style.title).tag(style)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 175)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("菜单栏常驻指标（替代 Stats）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 14) {
                            Toggle("内存", isOn: $store.menuBarMetrics.showMemory)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                            Toggle("CPU", isOn: $store.menuBarMetrics.showCPU)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                            Toggle("网速", isOn: $store.menuBarMetrics.showNetwork)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                            Spacer()
                        }
                    }

                    HStack {
                        Text("监控刷新间隔")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: $store.refreshIntervalSeconds) {
                            Text("1 秒（实时）").tag(1.0)
                            Text("2 秒（推荐）").tag(2.0)
                            Text("5 秒（省电）").tag(5.0)
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 130)
                    }

                    Toggle(
                        isOn: Binding(
                            get: { store.launchAtLoginEnabled },
                            set: { store.setLaunchAtLogin($0) }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("登录 macOS 时自动启动")
                                .font(.system(size: 12))
                            Text("通过 ~/Library/LaunchAgents 轻量常驻")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .memCard()

                // MARK: - Auto-Guard
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader(icon: "shield.lefthalf.filled", title: "自动守护 (Auto-Guard)")
                        Spacer()
                        Toggle("", isOn: $store.autoGuardSettings.isEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    Group {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("内存压力触发阈值")
                                    .font(.system(size: 11.5))
                                Spacer()
                                Text("\(store.autoGuardSettings.pressureThresholdPercent)%")
                                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                            }
                            Slider(
                                value: Binding(
                                    get: { Double(store.autoGuardSettings.pressureThresholdPercent) },
                                    set: { store.autoGuardSettings.pressureThresholdPercent = Int($0.rounded()) }
                                ),
                                in: 55...95,
                                step: 5
                            )
                            .controlSize(.small)
                        }

                        Toggle(isOn: $store.autoGuardSettings.triggerOnSystemWarning) {
                            Text("内核进入「偏高 / 危急」压力等级时立即触发")
                                .font(.system(size: 11.5))
                        }
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                        HStack {
                            Text("触发冷却时间")
                                .font(.system(size: 11.5))
                            Spacer()
                            Picker("", selection: $store.autoGuardSettings.cooldownMinutes) {
                                Text("5 分钟").tag(5)
                                Text("10 分钟").tag(10)
                                Text("15 分钟").tag(15)
                                Text("30 分钟").tag(30)
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 110)
                        }

                        HStack {
                            Text("触发后动作")
                                .font(.system(size: 11.5))
                            Spacer()
                            Picker("", selection: $store.autoGuardSettings.mode) {
                                ForEach(AutoGuardMode.allCases) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 175)
                        }
                    }
                    .disabled(!store.autoGuardSettings.isEnabled)
                    .opacity(store.autoGuardSettings.isEnabled ? 1 : 0.45)
                }
                .memCard()

                // MARK: - Passwordless Purge Helper
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        sectionHeader(icon: "key.fill", title: "免密 purge 权限（可选）")
                        Spacer()
                        HStack(spacing: 4) {
                            Circle()
                                .fill(store.canRunPasswordlessPurge ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                            Text(store.canRunPasswordlessPurge ? "已配置免密" : "需系统授权")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(store.canRunPasswordlessPurge ? .green : .orange)
                        }
                    }

                    Text("手动点击「一键释放缓存」会调用系统原生 Touch ID / 密码授权窗口；若希望零弹窗一键释放或启用自动守护免密 purge，可在终端仅对 `/usr/sbin/purge` 放行免密权限：")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            store.copySudoersCommand()
                        } label: {
                            Label("复制配置命令", systemImage: "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .controlSize(.small)

                        Button {
                            Task { await store.checkPasswordlessPurgeCapability() }
                        } label: {
                            Label("重新检测", systemImage: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .controlSize(.small)

                        Spacer()
                    }
                }
                .memCard()

                // MARK: - Technical Note
                VStack(alignment: .leading, spacing: 4) {
                    Text("关于 MemPulse 1.1")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("全原生调用 Mach (`host_statistics64` / `host_processor_info`)、`libproc` (`ri_phys_footprint`)、CoreAudio、IOKit 与 APFS 接口，集内存治理、CPU/网络/磁盘/电池监控与安全缓存清理于一体，低开销后台常驻。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .memCard()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private func sectionHeader(icon: String, title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(MemTheme.appMemory)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
        }
    }
}
