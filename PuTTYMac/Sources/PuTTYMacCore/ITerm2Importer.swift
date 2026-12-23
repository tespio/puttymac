import Foundation

public enum ITerm2ImportError: LocalizedError {
    case noProfiles
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .noProfiles:
            return "No iTerm2 SSH profiles were found. Create or edit an iTerm2 profile whose command starts with ssh."
        case .unreadable(let message):
            return "Could not read iTerm2 profiles: \(message)"
        }
    }
}

public struct ITerm2Importer {
    public init() {}

    public func importProfiles(from urls: [URL]) throws -> [Session] {
        var profiles: [[String: Any]] = []
        for url in urls {
            do {
                profiles.append(contentsOf: try loadProfiles(from: url))
            } catch {
                // One unreadable dynamic profile should not block the rest.
                if urls.count == 1 {
                    throw error
                }
            }
        }

        let sessions = profiles.compactMap(session(from:))
        guard !sessions.isEmpty else {
            throw ITerm2ImportError.noProfiles
        }

        return sessions
    }

    private func loadProfiles(from url: URL) throws -> [[String: Any]] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ITerm2ImportError.unreadable("\(url.lastPathComponent): \(error.localizedDescription)")
        }

        if url.pathExtension.lowercased() == "json" {
            return try jsonProfiles(from: data)
        }
        return try plistProfiles(from: data)
    }

    private func plistProfiles(from data: Data) throws -> [[String: Any]] {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw ITerm2ImportError.unreadable(error.localizedDescription)
        }

        guard let root = object as? [String: Any] else { return [] }
        if let bookmarks = root["New Bookmarks"] as? [[String: Any]] {
            return bookmarks
        }
        if let profiles = root["Profiles"] as? [[String: Any]] {
            return profiles
        }
        return []
    }

    private func jsonProfiles(from data: Data) throws -> [[String: Any]] {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ITerm2ImportError.unreadable(error.localizedDescription)
        }

        if let array = object as? [[String: Any]] {
            return array
        }
        if let root = object as? [String: Any] {
            if let profiles = root["Profiles"] as? [[String: Any]] {
                return profiles
            }
            if root["Name"] != nil || root["Command"] != nil {
                return [root]
            }
        }
        return []
    }

    private func session(from profile: [String: Any]) -> Session? {
        let command = (profile["Command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initialText = (profile["Initial Text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let profileName = (profile["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // iTerm2 stores a custom startup command in Initial Text when the
        // profile's Command field is empty.
        let parsed = Self.parseSSHCommand(command)
            ?? Self.parseSSHCommand(initialText)
            ?? Self.parseSSHFromProfileName(profileName, command: command.isEmpty ? initialText : command)
        guard let parsed else { return nil }
        let name: String
        if profileName.isEmpty || profileName.localizedCaseInsensitiveCompare("Default") == .orderedSame {
            name = parsed.user.isEmpty ? parsed.host : "\(parsed.user)@\(parsed.host)"
        } else {
            name = profileName
        }

        let tags = (profile["Tags"] as? [String]) ?? []
        let group = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0.localizedCaseInsensitiveCompare("SSH") != .orderedSame }

        return Session(
            name: name,
            group: group,
            host: parsed.host,
            port: parsed.port,
            username: parsed.user,
            transport: "ssh",
            portForwardings: parsed.portForwardings,
            terminalType: "xterm-256color",
            tryAgent: true
        )
    }

    /// Extract host, port and user from an iTerm2 profile command such as
    /// `ssh -p 2222 -i ~/.ssh/key user@host`.
    static func parseSSHCommand(_ command: String) -> (host: String, user: String, port: Int, portForwardings: String)? {
        let tokens = tokenize(command)
        guard let sshIndex = tokens.firstIndex(where: { token in
            URL(fileURLWithPath: token).lastPathComponent.lowercased() == "ssh"
        }) else {
            return nil
        }

        let valueOptions: Set<String> = [
            "-p", "--port", "-l", "-i", "-F", "-J", "-L", "-R", "-D", "-o",
            "-b", "-c", "-m", "-e", "-W", "-S"
        ]

        var host: String?
        var user = ""
        var port = 22
        var forwards: [String] = []
        var index = sshIndex + 1

        while index < tokens.count {
            let token = tokens[index]
            if token == "--" {
                index += 1
                continue
            }
            if ["-L", "-R", "-D"].contains(token), index + 1 < tokens.count {
                if let forwarding = forwarding(flag: token, value: tokens[index + 1]) {
                    forwards.append(forwarding)
                }
                index += 2
                continue
            }
            if token.hasPrefix("-L"), token.count > 2 {
                if let forwarding = forwarding(flag: "-L", value: String(token.dropFirst(2))) {
                    forwards.append(forwarding)
                }
                index += 1
                continue
            }
            if token.hasPrefix("-R"), token.count > 2 {
                if let forwarding = forwarding(flag: "-R", value: String(token.dropFirst(2))) {
                    forwards.append(forwarding)
                }
                index += 1
                continue
            }
            if token.hasPrefix("-D"), token.count > 2 {
                if let forwarding = forwarding(flag: "-D", value: String(token.dropFirst(2))) {
                    forwards.append(forwarding)
                }
                index += 1
                continue
            }
            if token.hasPrefix("-p"), token.count > 2 {
                port = Int(token.dropFirst(2)) ?? port
                index += 1
                continue
            }
            if token.hasPrefix("-l"), token.count > 2 {
                user = String(token.dropFirst(2))
                index += 1
                continue
            }
            if valueOptions.contains(token), index + 1 < tokens.count {
                let value = tokens[index + 1]
                if token == "-p" || token == "--port" {
                    port = Int(value) ?? port
                } else if token == "-l" {
                    user = value
                }
                index += 2
                continue
            }
            if token.hasPrefix("-") {
                index += 1
                continue
            }
            host = token
            index += 1
        }

        guard var resolvedHost = host, !resolvedHost.isEmpty else { return nil }
        if let at = resolvedHost.lastIndex(of: "@") {
            user = String(resolvedHost[..<at])
            resolvedHost = String(resolvedHost[resolvedHost.index(after: at)...])
        }
        resolvedHost = resolvedHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !resolvedHost.isEmpty else { return nil }
        guard (1...65535).contains(port) else { return nil }
        return (resolvedHost, user, port, forwards.joined(separator: ","))
    }

    private static func forwarding(flag: String, value: String) -> String? {
        if flag == "-D" {
            guard let port = Int(value), (1...65535).contains(port) else { return nil }
            return "D\(port)"
        }

        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3,
              let localPort = Int(parts[0]),
              let remotePort = Int(parts[2]),
              (1...65535).contains(localPort),
              (1...65535).contains(remotePort) else { return nil }
        let remoteHost = parts[1].isEmpty ? "localhost" : String(parts[1])
        return "\(flag.dropFirst())\(localPort)=\(remoteHost):\(remotePort)"
    }

    /// Some iTerm2 profiles use the host as the profile name and keep the
    /// command as just `ssh`. Accept that when the command really is an SSH
    /// invocation.
    static func parseSSHFromProfileName(_ name: String, command: String) -> (host: String, user: String, port: Int, portForwardings: String)? {
        let tokens = tokenize(command)
        guard tokens.contains(where: { URL(fileURLWithPath: $0).lastPathComponent.lowercased() == "ssh" }) else {
            return nil
        }
        guard !name.isEmpty,
              name.localizedCaseInsensitiveCompare("Default") != .orderedSame,
              !name.contains(" ") else {
            return nil
        }
        var host = name
        var user = ""
        if let at = host.lastIndex(of: "@") {
            user = String(host[..<at])
            host = String(host[host.index(after: at)...])
        }
        guard !host.isEmpty else { return nil }
        return (host, user, 22, "")
    }

    private static func tokenize(_ command: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false

        for character in command {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
                continue
            }
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                continue
            }
            if character.isWhitespace {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                continue
            }
            current.append(character)
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}
