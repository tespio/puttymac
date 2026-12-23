import Foundation

public enum PuTTYRegParserError: Error, LocalizedError {
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let message):
            return message
        }
    }
}

/// Parses the subset of a Windows `.reg` export that PuTTY writes for its
/// saved sessions.
///
/// PuTTY stores each session under:
/// `HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\<URL-encoded name>`
///
/// The values are mostly REG_SZ and REG_DWORD. Host keys and other registry
/// branches are ignored.
public struct PuTTYRegParser {
    private static let sessionMarker = #"\Software\SimonTatham\PuTTY\Sessions"#

    public init() {}

    public func parse(fileURL: URL) throws -> [Session] {
        do {
            let data = try Data(contentsOf: fileURL)
            return try parse(data: data)
        } catch let error as PuTTYRegParserError {
            throw error
        } catch {
            throw PuTTYRegParserError.unreadable("Could not read \(fileURL.path): \(error.localizedDescription)")
        }
    }

    public func parse(data: Data) throws -> [Session] {
        guard let text = decode(data) else {
            throw PuTTYRegParserError.unreadable("The file is not a readable registry export.")
        }
        return parse(text: text)
    }

    public func parse(text: String) -> [Session] {
        var sessions: [Session] = []
        var current: SessionBuilder?

        func flush() {
            guard let builder = current, let session = makeSession(builder) else {
                current = nil
                return
            }
            sessions.append(session)
            current = nil
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") {
                continue
            }
            if line.hasPrefix("Windows Registry Editor") || line.uppercased() == "REGEDIT4" {
                continue
            }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                flush()
                let key = String(line.dropFirst().dropLast())
                guard let markerRange = key.range(of: Self.sessionMarker, options: .caseInsensitive) else {
                    continue
                }
                var remainder = key[markerRange.upperBound...]
                guard remainder.first == "\\" else { continue }
                remainder = remainder.dropFirst()
                let rawName = String(remainder)
                guard !rawName.isEmpty, !rawName.contains("\\") else { continue }
                current = SessionBuilder(rawName: rawName)
                continue
            }

            guard current != nil, line.first == "\"" else { continue }
            do {
                let (valueName, afterName) = try parseQuoted(line, start: line.startIndex)
                let rest = line[afterName...].trimmingCharacters(in: .whitespaces)
                guard rest.first == "=" else { continue }
                let valueText = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                guard let value = parseValue(valueText) else { continue }
                current?.values[valueName] = value
            } catch {
                continue
            }
        }
        flush()
        return sessions
    }

    private func decode(_ data: Data) -> String? {
        if data.count >= 2, data.prefix(2).elementsEqual([0xFF, 0xFE]) {
            return String(data: Data(data.dropFirst(2)), encoding: .utf16LittleEndian)
        }
        if data.count >= 2, data.prefix(2).elementsEqual([0xFE, 0xFF]) {
            return String(data: Data(data.dropFirst(2)), encoding: .utf16BigEndian)
        }
        if data.count >= 3, data.prefix(3).elementsEqual([0xEF, 0xBB, 0xBF]) {
            return String(data: Data(data.dropFirst(3)), encoding: .utf8)
        }
        if data.contains(0), let utf16 = String(data: data, encoding: .utf16LittleEndian) {
            return utf16
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
    }

    private func makeSession(_ builder: SessionBuilder) -> Session? {
        let host = string("HostName", in: builder.values)
        guard !host.isEmpty else { return nil }

        let name = builder.rawName.removingPercentEncoding ?? builder.rawName
        let port = int("PortNumber", in: builder.values, default: 22)
        let username = string("UserName", in: builder.values)
        let transport = string("Protocol", in: builder.values, default: "ssh").lowercased()
        let publicKeyFile = string("PublicKeyFile", in: builder.values)
        let proxyMethod = int("ProxyMethod", in: builder.values, default: 0)
        let proxyHost = string("ProxyHost", in: builder.values)
        let proxyPort = int("ProxyPort", in: builder.values, default: 0)
        let proxyCommand = string("ProxyTelnetCommand", in: builder.values)
        let portForwardings = string("PortForwardings", in: builder.values)
        let terminalType = string("TerminalType", in: builder.values, default: "xterm")
        let pingInterval = int("PingIntervalSecs", in: builder.values, default: 0)
        let tryAgent = int("TryAgent", in: builder.values, default: 1) != 0
        let agentForwarding = int("AgentFwd", in: builder.values, default: 0) != 0
        let x11Forwarding = int("X11Forward", in: builder.values, default: 0) != 0

        return Session(
            name: name,
            host: host,
            port: port,
            username: username,
            transport: transport,
            publicKeyFile: publicKeyFile,
            proxyMethod: proxyMethod,
            proxyHost: proxyHost,
            proxyPort: proxyPort,
            proxyTelnetCommand: proxyCommand,
            portForwardings: portForwardings,
            terminalType: terminalType,
            pingIntervalSecs: pingInterval,
            tryAgent: tryAgent,
            agentForwarding: agentForwarding,
            x11Forwarding: x11Forwarding
        )
    }

    private func string(_ key: String, in values: [String: RegValue], default defaultValue: String = "") -> String {
        values[key]?.stringValue ?? defaultValue
    }

    private func int(_ key: String, in values: [String: RegValue], default defaultValue: Int = 0) -> Int {
        values[key]?.intValue ?? defaultValue
    }

    private func parseQuoted(_ text: String, start: String.Index) throws -> (String, String.Index) {
        guard start < text.endIndex, text[start] == "\"" else {
            throw PuTTYRegParserError.unreadable("Expected a quoted value.")
        }
        var result = ""
        var index = text.index(after: start)
        while index < text.endIndex {
            let character = text[index]
            if character == "\\" {
                index = text.index(after: index)
                guard index < text.endIndex else { break }
                result.append(text[index])
                index = text.index(after: index)
            } else if character == "\"" {
                return (result, text.index(after: index))
            } else {
                result.append(character)
                index = text.index(after: index)
            }
        }
        throw PuTTYRegParserError.unreadable("Unterminated quoted value.")
    }

    private func parseValue(_ text: String) -> RegValue? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .string("") }

        if trimmed.first == "\"" {
            guard let (value, _) = try? parseQuoted(trimmed, start: trimmed.startIndex) else {
                return nil
            }
            return .string(value)
        }

        if trimmed.lowercased().hasPrefix("dword:") {
            let hex = String(trimmed.dropFirst("dword:".count))
            if let value = Int(hex, radix: 16) {
                return .dword(value)
            }
            return nil
        }

        if trimmed.lowercased().hasPrefix("hex") {
            return parseHexValue(trimmed)
        }

        return .string(trimmed)
    }

    private func parseHexValue(_ text: String) -> RegValue? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let kind = text[..<colon].lowercased()
        let payload = text[text.index(after: colon)...]
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
        let bytes = payload
            .split(separator: ",")
            .compactMap { UInt8($0, radix: 16) }
        guard bytes.count == payload.split(separator: ",").count else { return nil }

        if kind.hasPrefix("hex(2)") || kind.hasPrefix("hex(1)") {
            let data = Data(bytes)
            let value = String(data: data, encoding: .utf16LittleEndian) ?? ""
            return .string(value.trimmingCharacters(in: .controlCharacters))
        }
        if kind.hasPrefix("hex(7)") {
            let data = Data(bytes)
            let value = String(data: data, encoding: .utf16LittleEndian) ?? ""
            return .string(value.replacingOccurrences(of: "\u{0}", with: " "))
        }
        return .binary(Data(bytes))
    }
}

private struct SessionBuilder {
    let rawName: String
    var values: [String: RegValue] = [:]
}

private enum RegValue {
    case string(String)
    case dword(Int)
    case binary(Data)

    var stringValue: String? {
        switch self {
        case .string(let value):
            return value
        case .dword(let value):
            return String(value)
        case .binary:
            return nil
        }
    }

    var intValue: Int? {
        switch self {
        case .dword(let value):
            return value
        case .string(let value):
            return Int(value)
        case .binary:
            return nil
        }
    }
}
