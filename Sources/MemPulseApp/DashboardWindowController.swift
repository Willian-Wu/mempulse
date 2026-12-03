import AppKit
import SwiftUI

@MainActor
final class DashboardWindowController: NSObject, NSWindowDelegate {
    static let shared = DashboardWindowController()

    private var window: NSWindow?
    private weak var boundStore: MemPulseStore?
    private(set) var isPinnedOnTop = false

    var isWindowOpen: Bool {
        window?.isVisible == true
    }

    func show(store: MemPulseStore) {
        self.boundStore = store

        // Promote to .regular while the main window is open so macOS keeps it in
        // Cmd+Tab / Dock and automatically restores focus after system auth dialogs.
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        if let existing = window {
            existing.level = isPinnedOnTop ? .floating : .normal
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            activateApp()
            store.isWindowVisible = true
            return
        }

        let contentView = DashboardPopoverView(store: store, isStandaloneWindow: true)
        let hostingController = NSHostingController(rootView: contentView)

        let win = NSWindow(contentViewController: hostingController)
        win.title = "MemPulse"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.titlebarAppearsTransparent = false
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.hidesOnDeactivate = false
        win.level = isPinnedOnTop ? .floating : .normal
        win.setContentSize(NSSize(width: 420, height: 640))
        win.minSize = NSSize(width: 400, height: 520)
        win.maxSize = NSSize(width: 560, height: 960)
        win.center()
        win.delegate = self

        self.window = win
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
        activateApp()
        store.isWindowVisible = true
    }

    func bringToFrontIfOpen() {
        guard let win = window, win.isVisible else { return }
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
        activateApp()
    }

    func setPinnedOnTop(_ pinned: Bool) {
        isPinnedOnTop = pinned
        window?.level = pinned ? .floating : .normal
        if pinned {
            bringToFrontIfOpen()
        }
    }

    private func activateApp() {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            self.window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        boundStore?.isWindowVisible = false
        // Demote back to menu-bar-only accessory mode when the user closes the window.
        DispatchQueue.main.async {
            if self.window?.isVisible != true {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
