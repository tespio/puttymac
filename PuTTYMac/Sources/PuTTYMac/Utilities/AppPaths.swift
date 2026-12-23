import Foundation

enum AppPaths {
    static let appName = "PuTTYMac"

    static var supportDirectory: URL {
        if let override = LaunchOptions.supportDirectory ?? ProcessInfo.processInfo.environment["PUTTYMAC_SUPPORT_DIR"], !override.isEmpty {
            let directory = URL(fileURLWithPath: override, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = base.appendingPathComponent(appName, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var sessionsFile: URL {
        supportDirectory.appendingPathComponent("sessions.json")
    }

    static var agentSocket: String {
        if let override = LaunchOptions.value(after: "--agent-socket"), !override.isEmpty {
            return override
        }
        if let override = ProcessInfo.processInfo.environment["PUTTYMAC_AGENT_SOCK"], !override.isEmpty {
            return override
        }
        return supportDirectory.appendingPathComponent("agent.sock").path
    }

    static var workDirectory: URL {
        let directory = supportDirectory.appendingPathComponent("work", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var puttygen: URL? {
        if let direct = Bundle.module.url(forResource: "puttygen", withExtension: nil) {
            return direct
        }
        return nil
    }

    static var homeDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    static var currentUser: String {
        ProcessInfo.processInfo.environment["USER"] ?? NSUserName()
    }

    static func makeTemporaryDirectory() throws -> URL {
        let url = workDirectory.appendingPathComponent("run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }

    static func shellQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+:=@"))
        if value.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
