import Foundation
import PuTTYMacCore

struct SSHLaunchConfiguration {
    let executable: String
    let arguments: [String]
    let environment: [String]
}

enum SSHCommandBuilder {
    static func configuration(
        for session: Session,
        agentSocket: String,
        appExecutable: String
    ) -> SSHLaunchConfiguration {
        var arguments: [String] = []

        if session.port != 22 {
            arguments.append(contentsOf: ["-p", String(session.port)])
        }

        if session.pingIntervalSecs > 0 {
            arguments.append(contentsOf: ["-o", "ServerAliveInterval=\(session.pingIntervalSecs)"])
        }

        arguments.append(contentsOf: ["-o", "ConnectTimeout=15"])

        if session.agentForwarding {
            arguments.append("-A")
        }
        if session.x11Forwarding {
            arguments.append("-X")
        }
        if session.legacyCompatibility {
            arguments.append(contentsOf: [
                "-o", "HostKeyAlgorithms=+ssh-rsa",
                "-o", "PubkeyAcceptedAlgorithms=+ssh-rsa",
                "-o", "KexAlgorithms=+diffie-hellman-group14-sha1,diffie-hellman-group1-sha1",
                "-o", "Ciphers=+aes128-cbc,3des-cbc",
                "-o", "MACs=+hmac-sha1"
            ])
        }

        for forwarding in session.portForwardingList {
            arguments.append(contentsOf: [forwarding.sshFlag, forwarding.sshValue])
        }

        if let proxyCommand = proxyCommand(for: session, appExecutable: appExecutable) {
            arguments.append(contentsOf: ["-o", "ProxyCommand=\(proxyCommand)"])
        }

        arguments.append(session.target)
        return SSHLaunchConfiguration(
            executable: "/usr/bin/ssh",
            arguments: arguments,
            environment: childEnvironment(agentSocket: agentSocket, terminalType: session.terminalType)
        )
    }

    private static func proxyCommand(for session: Session, appExecutable: String) -> String? {
        guard !session.proxyHost.isEmpty, session.proxyPort > 0 else { return nil }

        let method: String
        switch session.proxyMethod {
        case 3: method = "http"
        case 4: method = "telnet"
        case 2: method = "socks5"
        default: return nil
        }

        var args = [
            appExecutable,
            "--proxy",
            "--method", method,
            "--proxy-host", session.proxyHost,
            "--proxy-port", String(session.proxyPort),
            "--host", "%h",
            "--port", "%p"
        ]
        if session.proxyMethod == 4, !session.proxyTelnetCommand.isEmpty {
            args.append(contentsOf: ["--command", session.proxyTelnetCommand])
        }
        return args.map { argument in
            if argument == "%h" || argument == "%p" {
                return argument
            }
            return AppPaths.shellQuote(argument)
        }.joined(separator: " ")
    }

    private static func childEnvironment(agentSocket: String, terminalType: String) -> [String] {
        let processEnvironment = ProcessInfo.processInfo.environment
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        var values: [String: String] = [
            "TERM": terminalType.isEmpty ? "xterm-256color" : "xterm-256color",
            "COLORTERM": "truecolor",
            "TERM_PROGRAM": "PuTTYMac",
            "TERM_PROGRAM_VERSION": version,
            "LC_TERMINAL": "PuTTYMac",
            "LC_TERMINAL_VERSION": version,
            "SSH_AUTH_SOCK": agentSocket,
            "HOME": AppPaths.homeDirectory,
            "USER": AppPaths.currentUser,
            "LOGNAME": AppPaths.currentUser,
            "LANG": processEnvironment["LANG"] ?? "en_US.UTF-8",
            "PATH": processEnvironment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        ]
        if let shell = processEnvironment["SHELL"] {
            values["SHELL"] = shell
        }
        return values.map { "\($0.key)=\($0.value)" }.sorted()
    }
}
