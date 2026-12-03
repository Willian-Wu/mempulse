import AppKit
import MemPulseCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = MemPulseStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchInBackground = CommandLine.arguments.contains("--background")
        if launchInBackground {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                DashboardWindowController.shared.show(store: self.store)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DashboardWindowController.shared.show(store: store)
        return true
    }
}

@main
struct MemPulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            DashboardPopoverView(store: appDelegate.store, isStandaloneWindow: false)
        } label: {
            MenuBarStatusLabel(store: appDelegate.store)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarStatusLabel: View {
    @ObservedObject var store: MemPulseStore

    private var symbolName: String {
        guard let snap = store.snapshot else { return "memorychip" }
        switch snap.pressureLevel {
        case .critical:
            return "exclamationmark.triangle.fill"
        case .warning:
            return "memorychip.fill"
        case .normal:
            return "memorychip"
        }
    }

    private var labelText: String? {
        var segments: [String] = []

        if store.menuBarMetrics.showMemory, let snap = store.snapshot {
            switch store.menuBarStyle {
            case .usedPercent:
                segments.append("\(Int(snap.usedPercent.rounded()))%")
            case .pressurePercent:
                segments.append("P\(snap.pressurePercent)%")
            case .availableGB:
                segments.append(MemoryFormatters.formatCompactGB(snap.availableBytes))
            case .iconOnly:
                break
            }
        }

        if store.menuBarMetrics.showCPU, let cpu = store.telemetry?.cpu {
            segments.append("C\(Int(cpu.totalUsagePercent.rounded()))%")
        }

        if store.menuBarMetrics.showNetwork, let net = store.telemetry?.network {
            let down = MemoryFormatters.formatCompactNetworkRate(net.downloadBytesPerSec)
            let up = MemoryFormatters.formatCompactNetworkRate(net.uploadBytesPerSec)
            segments.append("↓\(down) ↑\(up)")
        }

        return segments.isEmpty ? nil : segments.joined(separator: " ")
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbolName)
            if let text = labelText {
                Text(text)
                    .monospacedDigit()
            }
        }
    }
}
