# MemPulse — 原生 macOS 内存优化与轻量系统监控工具

基于 **Swift + SwiftUI** 打造的全原生 macOS 工具，集 **内存实时监控与治理 + CPU/网络/磁盘/电池硬件概览 + 安全开发/浏览器缓存清理** 于一体，既能替代只读的 Stats，又能直接处置高占用应用与缓存。

## 核心特性

### 1. 内存监控与治理（「内存」页）
- 直接调用 Mach `host_statistics64`、`vm.swapusage`、`kern.memorystatus_level` 与 `kern.memorystatus_vm_pressure_level`，统计口径与 macOS「活动监视器」一致。
- 环形占用/压力仪表盘、应用 / 联动 / 压缩（含压缩比） / 磁盘缓存 / Swap 明细条与 **Swift Charts** 实时趋势图。
- **按 `.app` 聚合高占用进程**：使用 `proc_pid_rusage (ri_phys_footprint)` 聚合 Chrome、微信、Electron、Xcode 等多层嵌套子进程，支持展开点杀单个泄漏子进程、一键优雅退出/强制结束（带系统关键进程保护）。
- **防爆音 `purge` 与自动守护（Auto-Guard）**：通过 CoreAudio HAL 实时检测麦克风与音频输出状态，通话或播放音频时自动拦截 `purge` 防止音频过载爆音/断麦；支持阈值提醒与免密 `purge`。

### 2. 轻量硬件概览（「系统」页，替代 Stats）
- **CPU**：芯片型号、总占用（用户/系统拆分）、**全核心实时分核柱状条**、1/5/15 分钟系统负载、热状态与历史曲线。
- **网络**：实时下载/上传速率（过滤虚拟隧道避免重复统计）、主网卡名称与本机 IP、会话累计流量与双线趋势图。
- **磁盘**：APFS 真实可用/已用空间容量条，一键跳转至缓存清理。
- **电池与功耗**：电量、充放电状态、预计剩余时间、电池健康度、循环次数、电池温度（°C）与实时功耗（W）。
- **菜单栏多指标**：支持自由勾选在顶部菜单栏同时展示内存、CPU 与实时网速。

### 3. 安全开发与浏览器缓存清理（「清理」页）
- 扫描 15 类常见白名单目录：Xcode DerivedData / CoreSimulator、Homebrew、npm / pnpm / Yarn、pip / uv、SwiftPM / CocoaPods、Chrome / Safari / Edge / Arc 静态网页缓存及用户日志。
- 严格路径白名单保护，仅清理目录内缓存文件，绝不触碰项目源码、登录态、书签或配置；支持逐项勾选与「在访达中查看」。

### 4. 双形态窗口体验
- 支持**独立主窗口**（双击即开、支持置顶、授权弹窗后保持前台不丢失）与**菜单栏常驻**（关窗自动缩回菜单栏，开机自启静默后台运行）。

## 构建、测试与安装

```bash
# 运行全部 21 项单元测试与实机采集测试
swift test

# 打包为独立应用 dist/MemPulse.app
./scripts/build_app.sh

# 打包并安装到 /Applications/MemPulse.app
./scripts/build_app.sh --install
```
