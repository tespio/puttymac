import SwiftUI
import PuTTYMacCore

struct SessionEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SessionStore

    let original: Session?
    let initialGroup: String?
    let existingGroups: [String]
    var onSaved: ((Session) -> Void)?

    @State private var name: String
    @State private var group: String
    @State private var host: String
    @State private var portText: String
    @State private var username: String
    @State private var proxyChoice: ProxyChoice
    @State private var proxyHost: String
    @State private var proxyPortText: String
    @State private var proxyTelnetCommand: String
    @State private var portForwardings: String
    @State private var keepaliveText: String
    @State private var legacyCompatibility: Bool
    @State private var validationMessage: String?

    private enum ProxyChoice: Int, CaseIterable, Identifiable {
        case none = 0
        case socks5 = 2
        case http = 3
        case telnet = 4

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .none: return "None"
            case .socks5: return "SOCKS5"
            case .http: return "HTTP CONNECT"
            case .telnet: return "Telnet command"
            }
        }

        init(sessionValue: Int) {
            switch sessionValue {
            case 2: self = .socks5
            case 3: self = .http
            case 4: self = .telnet
            default: self = .none
            }
        }
    }

    init(
        session: Session?,
        initialGroup: String? = nil,
        existingGroups: [String] = [],
        onSaved: ((Session) -> Void)? = nil
    ) {
        self.original = session
        self.initialGroup = initialGroup
        self.existingGroups = existingGroups.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        self.onSaved = onSaved

        let existingProxy = ProxyChoice(sessionValue: session?.proxyMethod ?? 0)
        _name = State(initialValue: session?.name ?? "")
        _group = State(initialValue: session?.group ?? initialGroup ?? "")
        _host = State(initialValue: session?.host ?? "")
        _portText = State(initialValue: String(session?.port ?? 22))
        _username = State(initialValue: session?.username ?? AppPaths.currentUser)
        _proxyChoice = State(initialValue: existingProxy)
        _proxyHost = State(initialValue: session?.proxyHost ?? "")
        _proxyPortText = State(initialValue: String(session?.proxyPort == 0 ? 3128 : session?.proxyPort ?? 3128))
        _proxyTelnetCommand = State(initialValue: session?.proxyTelnetCommand ?? "connect %host %port\\n")
        _portForwardings = State(initialValue: session?.portForwardings ?? "")
        _keepaliveText = State(initialValue: String(session?.pingIntervalSecs ?? 5))
        _legacyCompatibility = State(initialValue: session?.legacyCompatibility ?? false)
    }

    private var port: Int? {
        guard let value = Int(portText.trimmingCharacters(in: .whitespaces)), (1...65535).contains(value) else {
            return nil
        }
        return value
    }

    private var proxyPort: Int? {
        guard proxyChoice != .none else { return nil }
        guard let value = Int(proxyPortText.trimmingCharacters(in: .whitespaces)), (1...65535).contains(value) else {
            return nil
        }
        return value
    }

    private var canSave: Bool {
        guard !host.trimmingCharacters(in: .whitespaces).isEmpty, port != nil else { return false }
        if proxyChoice != .none {
            return !proxyHost.trimmingCharacters(in: .whitespaces).isEmpty && proxyPort != nil
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(original == nil ? "New Host" : "Edit Host")
                        .font(.title2.weight(.semibold))
                    Text("Saved locally on this Mac for this app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)

            Divider()

            Form {
                Section("Connection") {
                    TextField("Name", text: $name, prompt: Text("Optional; defaults to the host"))
                    TextField("Host", text: $host, prompt: Text("server.example.com or 192.0.2.10"))
                    TextField("Port", text: $portText)
                    TextField("Username", text: $username, prompt: Text("Remote username"))
                    HStack {
                        TextField("Group", text: $group, prompt: Text("Optional, e.g. Production"))
                        if !existingGroups.isEmpty {
                            Menu {
                                Button("No Group") { group = "" }
                                Divider()
                                ForEach(existingGroups, id: \.self) { name in
                                    Button(name) { group = name }
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .help("Choose an existing group")
                        }
                    }
                    Text("Type a new name to create a group. Keys are provided by the app-wide agent, so they do not need to be attached to each host.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Proxy") {
                    Picker("Mode", selection: $proxyChoice) {
                        ForEach(ProxyChoice.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }

                    if proxyChoice != .none {
                        TextField("Proxy host", text: $proxyHost)
                        TextField("Proxy port", text: $proxyPortText)
                        if proxyChoice == .telnet {
                            TextField("Telnet command", text: $proxyTelnetCommand)
                        }
                    }
                }

                Section("Options") {
                    TextField("Port forwardings", text: $portForwardings, prompt: Text("L3306=192.0.2.10:3306"))
                    Text("Comma-separated PuTTY-style forwards. Example: L3306=db.internal:3306")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("Keepalive seconds", text: $keepaliveText)
                    Toggle("Enable legacy SSH algorithms", isOn: $legacyCompatibility)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if let validationMessage {
                    Text(validationMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text(original == nil ? "A new host will be saved locally." : "Changes are saved locally.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add Host" : "Save Changes") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
            .padding(20)
        }
        .frame(width: 620, height: 680)
    }

    private func save() {
        guard let port else {
            validationMessage = "Enter a port between 1 and 65535."
            return
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            validationMessage = "Host is required."
            return
        }

        var session = original ?? Session(name: "", host: "")
        session.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? trimmedHost
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGroup = group.trimmingCharacters(in: .whitespacesAndNewlines)
        session.group = trimmedGroup.isEmpty ? nil : trimmedGroup
        session.host = trimmedHost
        session.port = port
        session.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        session.proxyMethod = proxyChoice.rawValue
        session.proxyHost = proxyChoice == .none ? "" : proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        session.proxyPort = proxyChoice == .none ? 0 : (proxyPort ?? 0)
        session.proxyTelnetCommand = proxyChoice == .telnet
            ? proxyTelnetCommand
            : "connect %host %port\\n"
        session.portForwardings = portForwardings.trimmingCharacters(in: .whitespacesAndNewlines)
        session.pingIntervalSecs = max(0, Int(keepaliveText.trimmingCharacters(in: .whitespaces)) ?? 0)
        session.legacyCompatibility = legacyCompatibility
        session.transport = "ssh"
        session.tryAgent = true
        session.terminalType = original?.terminalType ?? "xterm"

        if original == nil {
            store.add(session)
        } else {
            store.update(session)
        }
        onSaved?(session)
        dismiss()
    }
}
