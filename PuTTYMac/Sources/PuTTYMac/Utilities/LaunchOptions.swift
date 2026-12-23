import Foundation

enum LaunchOptions {
    static var supportDirectory: String? {
        value(after: "--support-dir")
    }

    static var keyFolders: [URL] {
        values(after: "--key-folder").map { URL(fileURLWithPath: $0) }
    }

    static var openSession: String? {
        value(after: "--open-session")
    }

    static var selectSession: String? {
        value(after: "--select-session")
    }

    static var showAgent: Bool {
        CommandLine.arguments.contains("--show-agent")
    }

    static var newHost: Bool {
        CommandLine.arguments.contains("--new-host")
    }

    static func value(after flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    static func values(after flag: String) -> [String] {
        let arguments = CommandLine.arguments
        var result: [String] = []
        var index = 0
        while index + 1 < arguments.count {
            if arguments[index] == flag {
                result.append(arguments[index + 1])
                index += 2
            } else {
                index += 1
            }
        }
        return result
    }
}
