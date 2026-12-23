import Foundation

/// One entry from PuTTY's `PortForwardings` value.
///
/// PuTTY stores entries such as `L3306=192.0.2.108:3306` in a comma-separated
/// string. The same value is used for local, remote and dynamic forwards.
public struct PortForwarding: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case local = "L"
        case remote = "R"
        case dynamic = "D"
    }

    public var kind: Kind
    public var localPort: Int
    public var remoteHost: String?
    public var remotePort: Int?
    public var raw: String

    public init(kind: Kind, localPort: Int, remoteHost: String? = nil, remotePort: Int? = nil, raw: String = "") {
        self.kind = kind
        self.localPort = localPort
        self.remoteHost = remoteHost
        self.remotePort = remotePort
        self.raw = raw
    }

    /// The value passed to `ssh -L`, `-R` or `-D`.
    public var sshValue: String {
        switch kind {
        case .dynamic:
            return "\(localPort)"
        case .local, .remote:
            let host = remoteHost ?? "localhost"
            let port = remotePort ?? localPort
            return "\(localPort):\(host):\(port)"
        }
    }

    public var sshFlag: String {
        switch kind {
        case .local: return "-L"
        case .remote: return "-R"
        case .dynamic: return "-D"
        }
    }

    public var displayName: String {
        switch kind {
        case .dynamic:
            return "D \(localPort)"
        case .local, .remote:
            return "\(kind.rawValue) \(localPort) → \(remoteHost ?? "?"):\(remotePort ?? 0)"
        }
    }

    public static func parseList(_ value: String) -> [PortForwarding] {
        value
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .compactMap(parse)
    }

    public static func parse(_ value: String) -> PortForwarding? {
        let pattern = #"^([LRD])(\d+)(?:=([^:]+):(\d+))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let kindRange = Range(match.range(at: 1), in: value),
              let kind = Kind(rawValue: String(value[kindRange])),
              let portRange = Range(match.range(at: 2), in: value),
              let localPort = Int(value[portRange])
        else {
            return nil
        }

        var remoteHost: String?
        var remotePort: Int?
        if let hostRange = Range(match.range(at: 3), in: value) {
            remoteHost = String(value[hostRange])
        }
        if let remotePortRange = Range(match.range(at: 4), in: value) {
            remotePort = Int(value[remotePortRange])
        }
        return PortForwarding(kind: kind, localPort: localPort, remoteHost: remoteHost, remotePort: remotePort, raw: value)
    }
}
