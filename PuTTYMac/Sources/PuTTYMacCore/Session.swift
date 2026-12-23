import Foundation

/// A saved PuTTY session normalized for the Mac app.
public struct Session: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var group: String?
    public var host: String
    public var port: Int
    public var username: String
    public var transport: String
    public var publicKeyFile: String
    public var proxyMethod: Int
    public var proxyHost: String
    public var proxyPort: Int
    public var proxyTelnetCommand: String
    public var portForwardings: String
    public var terminalType: String
    public var pingIntervalSecs: Int
    public var tryAgent: Bool
    public var agentForwarding: Bool
    public var x11Forwarding: Bool
    public var legacyCompatibility: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        group: String? = nil,
        host: String,
        port: Int = 22,
        username: String = "",
        transport: String = "ssh",
        publicKeyFile: String = "",
        proxyMethod: Int = 0,
        proxyHost: String = "",
        proxyPort: Int = 0,
        proxyTelnetCommand: String = "",
        portForwardings: String = "",
        terminalType: String = "xterm",
        pingIntervalSecs: Int = 0,
        tryAgent: Bool = true,
        agentForwarding: Bool = false,
        x11Forwarding: Bool = false,
        legacyCompatibility: Bool = false
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.host = host
        self.port = port
        self.username = username
        self.transport = transport
        self.publicKeyFile = publicKeyFile
        self.proxyMethod = proxyMethod
        self.proxyHost = proxyHost
        self.proxyPort = proxyPort
        self.proxyTelnetCommand = proxyTelnetCommand
        self.portForwardings = portForwardings
        self.terminalType = terminalType
        self.pingIntervalSecs = pingIntervalSecs
        self.tryAgent = tryAgent
        self.agentForwarding = agentForwarding
        self.x11Forwarding = x11Forwarding
        self.legacyCompatibility = legacyCompatibility
    }

    public var isSupported: Bool {
        transport == "ssh" && !host.isEmpty
    }

    public var target: String {
        username.isEmpty ? host : "\(username)@\(host)"
    }

    public var displayTarget: String {
        port == 22 ? target : "\(target):\(port)"
    }

    public var proxyMethodName: String {
        switch proxyMethod {
        case 0: return "None"
        case 1: return "SOCKS4"
        case 2: return "SOCKS5"
        case 3: return "HTTP CONNECT"
        case 4: return "Telnet command"
        case 5: return "Local command"
        default: return "Unknown"
        }
    }

    public var proxyDescription: String {
        guard proxyMethod != 0 else { return "Direct" }
        let suffix = proxyPort == 0 ? "" : ":\(proxyPort)"
        return "\(proxyMethodName) via \(proxyHost)\(suffix)"
    }

    public var portForwardingList: [PortForwarding] {
        PortForwarding.parseList(portForwardings)
    }

    public var keyNeedsConversion: Bool {
        publicKeyFile.lowercased().hasSuffix(".ppk")
    }
}
