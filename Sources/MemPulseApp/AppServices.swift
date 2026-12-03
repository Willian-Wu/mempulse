import AppKit
import Foundation
import UserNotifications

@MainActor
final class NotificationService {
    static let shared = NotificationService()
    private var hasRequestedPermission = false

    private var supportsUserNotifications: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    func requestAuthorizationIfNeeded() {
        guard supportsUserNotifications, !hasRequestedPermission else { return }
        hasRequestedPermission = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(title: String, body: String) {
        guard supportsUserNotifications else { return }
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "mempulse-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    func icon(for bundlePath: String?) -> NSImage {
        if let path = bundlePath {
            if let existing = cache[path] {
                return existing
            }
            let image = NSWorkspace.shared.icon(forFile: path)
            image.size = NSSize(width: 24, height: 24)
            cache[path] = image
            return image
        }
        if let fallback = cache["__default_cli__"] {
            return fallback
        }
        let image = NSImage(
            systemSymbolName: "terminal.fill",
            accessibilityDescription: "Process"
        ) ?? NSWorkspace.shared.icon(forFile: "/bin/sh")
        image.size = NSSize(width: 22, height: 22)
        cache["__default_cli__"] = image
        return image
    }
}
