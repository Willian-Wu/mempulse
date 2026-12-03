import Foundation

public struct LaunchAgentManager: Sendable {
    public let label: String
    public let launchAgentsDirectory: URL

    public init(
        label: String = "com.mempulse.app",
        launchAgentsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    ) {
        self.label = label
        self.launchAgentsDirectory = launchAgentsDirectory
    }

    public var plistURL: URL {
        launchAgentsDirectory.appendingPathComponent("\(label).plist")
    }

    public var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    public func setEnabled(_ enabled: Bool, executablePath: String) throws {
        let fm = FileManager.default
        if enabled {
            try fm.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executablePath, "--background"],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .xml,
                options: 0
            )
            try data.write(to: plistURL, options: .atomic)
        } else if fm.fileExists(atPath: plistURL.path) {
            try fm.removeItem(at: plistURL)
        }
    }
}
