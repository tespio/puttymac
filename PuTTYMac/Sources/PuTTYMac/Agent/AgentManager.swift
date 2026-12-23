import AppKit
import Combine
import Foundation

struct AgentKey: Identifiable, Hashable {
    var id: String { fingerprint }
    let bits: Int
    let fingerprint: String
    let comment: String
    let type: String

    var display: String {
        "\(fingerprint)  \(comment.isEmpty ? "(no comment)" : comment)  [\(type)]"
    }
}

@MainActor
final class AgentManager: ObservableObject {
    @Published private(set) var keys: [AgentKey] = []
    @Published private(set) var status = "Agent not started"
    @Published private(set) var keyFolders: [URL] = []
    @Published var errorMessage: String?

    private let fileManager = FileManager.default
    private var didBootstrap = false

    private var socketPath: String { AppPaths.agentSocket }

    init() {
        loadKeyFolders()
    }

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        do {
            try startAgentIfNeeded()
            refreshKeys()
            if keys.isEmpty {
                loadKeys()
            }
        } catch {
            errorMessage = error.localizedDescription
            status = "Agent error"
        }
    }

    func loadKeys() {
        do {
            try startAgentIfNeeded()
            for folder in keyFolders {
                loadKeys(from: folder)
            }
            refreshKeys()
            status = keys.isEmpty ? "No keys loaded" : "\(keys.count) key\(keys.count == 1 ? "" : "s") loaded"
        } catch {
            errorMessage = error.localizedDescription
            status = "Key loading failed"
        }
    }

    func lockAgent() {
        do {
            try startAgentIfNeeded()
            let result = run("/usr/bin/ssh-add", ["-D"], environment: agentEnvironment())
            guard result.code == 0 else {
                throw AgentError.command("ssh-add -D", result.stderr)
            }
            keys = []
            status = "Agent locked"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func addKeyFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !keyFolders.contains(url) {
            keyFolders.append(url)
            saveKeyFolders()
            loadKeys()
        }
    }

    func removeKeyFolder(_ url: URL) {
        keyFolders.removeAll { $0 == url }
        saveKeyFolders()
    }

    // MARK: - Agent process

    private func startAgentIfNeeded() throws {
        if isAgentRunning() {
            return
        }

        try? fileManager.removeItem(atPath: socketPath)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-agent")
        process.arguments = ["-a", socketPath]
        process.environment = [
            "HOME": AppPaths.homeDirectory,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0, fileManager.fileExists(atPath: socketPath) else {
            throw AgentError.command("ssh-agent", String(data: data, encoding: .utf8) ?? "")
        }
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: socketPath)
        status = "Agent started"
    }

    private func isAgentRunning() -> Bool {
        let result = run("/usr/bin/ssh-add", ["-l"], environment: agentEnvironment())
        return result.code == 0 || result.code == 1
    }

    private func refreshKeys() {
        let result = run("/usr/bin/ssh-add", ["-l"], environment: agentEnvironment())
        if result.code == 2 {
            keys = []
            return
        }
        keys = result.stdout
            .split(separator: "\n")
            .compactMap { parseKeyLine(String($0)) }
        if !keys.isEmpty {
            status = "\(keys.count) key\(keys.count == 1 ? "" : "s") loaded"
        } else if result.code == 1 {
            status = "Agent has no keys"
        }
    }

    private func parseKeyLine(_ line: String) -> AgentKey? {
        guard let open = line.lastIndex(of: "("),
              let close = line.lastIndex(of: ")"),
              open < close
        else {
            return nil
        }
        let type = String(line[line.index(after: open)..<close])
        let prefix = String(line[..<open]).trimmingCharacters(in: .whitespaces)
        let parts = prefix.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2, let bits = Int(parts[0]) else { return nil }
        return AgentKey(
            bits: bits,
            fingerprint: String(parts[1]),
            comment: parts.count > 2 ? String(parts[2]) : "",
            type: type
        )
    }

    private func agentEnvironment() -> [String: String] {
        [
            "SSH_AUTH_SOCK": socketPath,
            "HOME": AppPaths.homeDirectory,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"
        ]
    }

    // MARK: - Keys

    private func loadKeys(from folder: URL) {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for url in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let ext = url.pathExtension.lowercased()
            if ext == "ppk" {
                do {
                    try loadPPK(url)
                } catch {
                    errorMessage = error.localizedDescription
                }
            } else if isPrivateKeyFile(url) {
                do {
                    try loadOpenSSHKey(url)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func loadPPK(_ url: URL) throws {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let header = text.split(separator: "\n").prefix(8).joined(separator: "\n")
        let encrypted = !header.contains("Encryption: none")
        let passphrase: String?
        if encrypted {
            if let test = ProcessInfo.processInfo.environment["PUTTYMAC_TEST_PASSPHRASE"], !test.isEmpty {
                passphrase = test
            } else if let stored = KeychainStore.passphrase(for: url.path) {
                passphrase = stored
            } else {
                guard let entered = promptPassphrase(for: url) else {
                    return
                }
                passphrase = entered
            }
        } else {
            passphrase = nil
        }

        let temp = try AppPaths.makeTemporaryDirectory()
        defer { try? fileManager.removeItem(at: temp) }

        let key = temp.appendingPathComponent("key.pem")
        let home = temp.appendingPathComponent("home", isDirectory: true)
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var arguments = [
            url.path,
            "-O", "private-openssh-new",
            "-o", key.path
        ]

        if encrypted {
            let passFile = temp.appendingPathComponent("passphrase")
            let newPassFile = temp.appendingPathComponent("new-passphrase")
            try (passphrase ?? "").write(to: passFile, atomically: true, encoding: .utf8)
            try "".write(to: newPassFile, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passFile.path)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: newPassFile.path)
            arguments += ["--old-passphrase", passFile.path, "--new-passphrase", newPassFile.path]
        }

        let puttygen = try ensurePuttygen()
        let result = run(
            puttygen.path,
            arguments,
            environment: [
                "HOME": home.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "TMPDIR": temp.path
            ]
        )
        guard result.code == 0 else {
            if encrypted {
                KeychainStore.delete(for: url.path)
                throw AgentError.incorrectPassphrase(url.lastPathComponent)
            }
            throw AgentError.command("puttygen \(url.lastPathComponent)", result.stderr)
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key.path)

        let add = run("/usr/bin/ssh-add", [key.path], environment: agentEnvironment())
        guard add.code == 0 else {
            throw AgentError.command("ssh-add \(url.lastPathComponent)", add.stderr)
        }
        status = "Loaded \(url.lastPathComponent)"
    }

    private func isPrivateKeyFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard !name.hasSuffix(".pub"),
              !["config", "known_hosts", "authorized_keys", ".DS_Store"].contains(name) else {
            return false
        }

        let ext = url.pathExtension.lowercased()
        guard ext.isEmpty || ["pem", "key"].contains(ext) else {
            return false
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4096)) ?? Data()
        guard let text = String(data: data, encoding: .utf8) else { return false }
        return text.contains("PRIVATE KEY")
    }

    private func loadOpenSSHKey(_ url: URL) throws {
        let encrypted = isOpenSSHEncrypted(url)
        let passphrase: String?

        if encrypted {
            if let test = ProcessInfo.processInfo.environment["PUTTYMAC_TEST_PASSPHRASE"], !test.isEmpty {
                passphrase = test
            } else if let stored = KeychainStore.passphrase(for: url.path) {
                passphrase = stored
            } else {
                guard let entered = promptPassphrase(for: url) else {
                    return
                }
                passphrase = entered
            }
        } else {
            passphrase = nil
        }

        do {
            if let passphrase {
                try validateOpenSSHKey(url, passphrase: passphrase)
            }
            try addOpenSSHKey(url, passphrase: passphrase)
        } catch {
            if encrypted {
                KeychainStore.delete(for: url.path)
            }
            throw error
        }
    }

    private func isOpenSSHEncrypted(_ url: URL) -> Bool {
        var environment = agentEnvironment()
        environment["SSH_ASKPASS"] = "/usr/bin/false"
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        environment["DISPLAY"] = ":0"
        let result = run("/usr/bin/ssh-keygen", ["-y", "-f", url.path], environment: environment)
        return result.code != 0
    }

    private func validateOpenSSHKey(_ url: URL, passphrase: String) throws {
        let temp = try AppPaths.makeTemporaryDirectory()
        defer { try? fileManager.removeItem(at: temp) }

        let passFile = temp.appendingPathComponent("passphrase")
        let script = temp.appendingPathComponent("askpass.sh")
        try passphrase.write(to: passFile, atomically: true, encoding: .utf8)
        try "#!/bin/sh\ncat \"$PUTTYMAC_ASKPASS_FILE\"\n".write(to: script, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passFile.path)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

        var environment = agentEnvironment()
        environment["SSH_ASKPASS"] = script.path
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        environment["DISPLAY"] = ":0"
        environment["PUTTYMAC_ASKPASS_FILE"] = passFile.path

        let result = run("/usr/bin/ssh-keygen", ["-y", "-f", url.path], environment: environment)
        guard result.code == 0 else {
            throw AgentError.incorrectPassphrase(url.lastPathComponent)
        }
    }

    private func addOpenSSHKey(_ url: URL, passphrase: String?) throws {
        let environment: [String: String]
        var temp: URL?

        if let passphrase {
            let directory = try AppPaths.makeTemporaryDirectory()
            temp = directory
            let passFile = directory.appendingPathComponent("passphrase")
            let script = directory.appendingPathComponent("askpass.sh")
            try passphrase.write(to: passFile, atomically: true, encoding: .utf8)
            try "#!/bin/sh\ncat \"$PUTTYMAC_ASKPASS_FILE\"\n".write(to: script, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passFile.path)
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

            var values = agentEnvironment()
            values["SSH_ASKPASS"] = script.path
            values["SSH_ASKPASS_REQUIRE"] = "force"
            values["DISPLAY"] = ":0"
            values["PUTTYMAC_ASKPASS_FILE"] = passFile.path
            environment = values
        } else {
            environment = agentEnvironment()
        }

        defer {
            if let temp {
                try? fileManager.removeItem(at: temp)
            }
        }

        let result = run("/usr/bin/ssh-add", [url.path], environment: environment)
        guard result.code == 0 else {
            throw AgentError.command("ssh-add \(url.lastPathComponent)", result.stderr)
        }
        status = "Loaded \(url.lastPathComponent)"
    }

    func convertPPKsToSSH() {
        do {
            let ppks = keyFolders.flatMap { folder -> [URL] in
                (try? fileManager.contentsOfDirectory(
                    at: folder,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
            }
            .filter { $0.pathExtension.lowercased() == "ppk" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

            guard !ppks.isEmpty else {
                status = "No PPK keys found"
                return
            }

            let sshDirectory = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent(".ssh", isDirectory: true)
            try fileManager.createDirectory(
                at: sshDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sshDirectory.path)

            var converted = 0
            var failures: [String] = []
            for ppk in ppks {
                do {
                    try exportPPK(ppk, to: sshDirectory)
                    converted += 1
                } catch {
                    failures.append("\(ppk.lastPathComponent): \(error.localizedDescription)")
                }
            }

            if failures.isEmpty {
                status = "Converted \(converted) PPK key\(converted == 1 ? "" : "s") to ~/.ssh"
            } else {
                status = "Converted \(converted); \(failures.count) failed"
                errorMessage = failures.joined(separator: "\n")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportPPK(_ url: URL, to sshDirectory: URL) throws {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let header = text.split(separator: "\n").prefix(8).joined(separator: "\n")
        let encrypted = !header.contains("Encryption: none")
        let passphrase: String?
        if encrypted {
            if let test = ProcessInfo.processInfo.environment["PUTTYMAC_TEST_PASSPHRASE"], !test.isEmpty {
                passphrase = test
            } else if let stored = KeychainStore.passphrase(for: url.path) {
                passphrase = stored
            } else {
                guard let entered = promptPassphrase(for: url) else {
                    throw AgentError.cancelled
                }
                passphrase = entered
            }
        } else {
            passphrase = nil
        }

        let comment = text.split(separator: "\n")
            .first(where: { $0.hasPrefix("Comment:") })?
            .dropFirst("Comment:".count)
            .trimmingCharacters(in: .whitespaces) ?? ""
        let base = comment.isEmpty ? url.deletingPathExtension().lastPathComponent : comment
        let sanitized = base
            .replacingOccurrences(of: "[^A-Za-z0-9._-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        let stem = "id_putty_\(sanitized.isEmpty ? "key" : sanitized)"
        let destination = uniqueDestination(in: sshDirectory, stem: stem)
        let publicDestination = destination.appendingPathExtension("pub")

        let temp = try AppPaths.makeTemporaryDirectory()
        defer { try? fileManager.removeItem(at: temp) }
        let home = temp.appendingPathComponent("home", isDirectory: true)
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var arguments = [
            url.path,
            "-O", "private-openssh-new",
            "-o", destination.path
        ]

        if encrypted {
            let passFile = temp.appendingPathComponent("passphrase")
            try (passphrase ?? "").write(to: passFile, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passFile.path)
            arguments += ["--old-passphrase", passFile.path, "--new-passphrase", passFile.path]
        }

        let puttygen = try ensurePuttygen()
        let result = run(
            puttygen.path,
            arguments,
            environment: [
                "HOME": home.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "TMPDIR": temp.path
            ]
        )
        guard result.code == 0 else {
            throw AgentError.command("puttygen \(url.lastPathComponent)", result.stderr)
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        if encrypted, let passphrase, KeychainStore.passphrase(for: url.path) != nil {
            try? KeychainStore.save(passphrase: passphrase, for: destination.path)
        }

        var publicArguments = [url.path, "-L"]
        if encrypted, let passphrase {
            let passFile = temp.appendingPathComponent("public-passphrase")
            try passphrase.write(to: passFile, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passFile.path)
            publicArguments += ["--old-passphrase", passFile.path]
        }
        let publicResult = run(
            puttygen.path,
            publicArguments,
            environment: [
                "HOME": home.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "TMPDIR": temp.path
            ]
        )
        if publicResult.code == 0, !publicResult.stdout.isEmpty {
            try publicResult.stdout.write(to: publicDestination, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: publicDestination.path)
        }
    }

    private func uniqueDestination(in directory: URL, stem: String) -> URL {
        var candidate = directory.appendingPathComponent(stem)
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path)
                || fileManager.fileExists(atPath: candidate.appendingPathExtension("pub").path) {
            candidate = directory.appendingPathComponent("\(stem)-\(suffix)")
            suffix += 1
        }
        return candidate
    }

    func forgetSavedPassphrases() {
        KeychainStore.deleteAll()
        status = "Saved passphrases removed"
    }

    private func ensurePuttygen() throws -> URL {
        let directory = AppPaths.supportDirectory.appendingPathComponent("bin", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("puttygen")
        if fileManager.isExecutableFile(atPath: destination.path) {
            return destination
        }
        guard let resource = Bundle.module.url(forResource: "puttygen", withExtension: nil) else {
            throw AgentError.missingPuttygen
        }
        try? fileManager.removeItem(at: destination)
        try fileManager.copyItem(at: resource, to: destination)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        return destination
    }

    private func promptPassphrase(for url: URL) -> String? {
        if let test = ProcessInfo.processInfo.environment["PUTTYMAC_TEST_PASSPHRASE"], !test.isEmpty {
            return test
        }

        let alert = NSAlert()
        alert.messageText = "Passphrase for \(url.lastPathComponent)"
        alert.informativeText = "Unlock this key. If you allow it, macOS Keychain remembers the passphrase so the app can load the key without asking again."
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Cancel")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 56))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 30, width: 340, height: 24))
        field.placeholderString = "Passphrase"
        let remember = NSButton(checkboxWithTitle: "Remember in Keychain", target: nil, action: nil)
        remember.state = .on
        remember.frame = NSRect(x: 0, y: 2, width: 340, height: 20)
        container.addSubview(field)
        container.addSubview(remember)
        alert.accessoryView = container
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }

        let passphrase = field.stringValue
        if remember.state == .on {
            do {
                try KeychainStore.save(passphrase: passphrase, for: url.path)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        return passphrase
    }

    // MARK: - Process helper

    private func run(_ executable: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval = 20) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            finished.signal()
        }

        do {
            try process.run()
        } catch {
            return CommandResult(code: -1, stdout: "", stderr: error.localizedDescription)
        }

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            process.waitUntilExit()
            return CommandResult(code: -2, stdout: "", stderr: "Command timed out after \(Int(timeout)) seconds.")
        }

        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        return CommandResult(
            code: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }

    // MARK: - Key folders

    private func loadKeyFolders() {
        if !LaunchOptions.keyFolders.isEmpty {
            keyFolders = LaunchOptions.keyFolders
            return
        }
        if let override = ProcessInfo.processInfo.environment["PUTTYMAC_KEY_FOLDERS"], !override.isEmpty {
            keyFolders = override.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
            return
        }
        let defaults = UserDefaults.standard
        let saved = defaults.stringArray(forKey: "keyFolders") ?? []
        var urls = saved.map { URL(fileURLWithPath: $0) }
        if urls.isEmpty && !defaults.bool(forKey: "keyFoldersConfigured") {
            let ssh = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
            if fileManager.fileExists(atPath: ssh.path) {
                urls.append(ssh)
            }
            let downloads = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Downloads/ssh-windows", isDirectory: true)
            if fileManager.fileExists(atPath: downloads.path) {
                urls.append(downloads)
            }
            saveKeyFolders(urls)
        }
        keyFolders = urls
    }

    private func saveKeyFolders(_ folders: [URL]? = nil) {
        let values = (folders ?? keyFolders).map(\.path)
        UserDefaults.standard.set(values, forKey: "keyFolders")
        UserDefaults.standard.set(true, forKey: "keyFoldersConfigured")
    }
}

private struct CommandResult {
    let code: Int32
    let stdout: String
    let stderr: String
}

private enum AgentError: LocalizedError {
    case missingPuttygen
    case cancelled
    case incorrectPassphrase(String)
    case command(String, String)

    var errorDescription: String? {
        switch self {
        case .missingPuttygen:
            return "The bundled puttygen helper could not be found."
        case .cancelled:
            return "Cancelled."
        case .incorrectPassphrase(let name):
            return "Incorrect passphrase for \(name). The saved passphrase was removed; try Load Keys again."
        case .command(let name, let output):
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "\(name) failed." : "\(name) failed: \(trimmed)"
        }
    }
}
