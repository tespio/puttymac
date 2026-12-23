import SwiftUI
import PuTTYMacCore

struct SessionDetailView: View {
    @EnvironmentObject private var store: SessionStore
    @EnvironmentObject private var agent: AgentManager
    let session: Session
    var onEdit: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDuplicate: (() -> Void)?
    var onOpenNewTab: (() -> Void)?

    private var legacyBinding: Binding<Bool> {
        Binding(
            get: { session.legacyCompatibility },
            set: { store.setLegacyCompatibility($0, for: session.id) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                connectionSection
                proxySection
                forwardingSection
                securitySection
            }
            .padding(28)
            .frame(maxWidth: 700, alignment: .leading)
        }
        .navigationTitle(session.name)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 42))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 5) {
                Text(session.name)
                    .font(.system(size: 30, weight: .semibold))
                Text(session.displayTarget)
                    .font(.system(.title3, design: .monospaced))
                    .foregroundStyle(.secondary)
                if !session.isSupported {
                    Label("Only SSH sessions are supported in this version.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            Button {
                open()
            } label: {
                Label("Open Session", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!session.isSupported)
            .help("Open a new window for this host")

            Button {
                onOpenNewTab?()
            } label: {
                Image(systemName: "plus.rectangle.on.rectangle")
            }
            .controlSize(.large)
            .help("Open another session to this host in a new tab")

            Menu {
                Button("Edit Host…") { onEdit?() }
                Button("Duplicate Host") { onDuplicate?() }
                Divider()
                Button("Delete Host…", role: .destructive) { onDelete?() }
            } label: {
                Label("Manage", systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Edit or remove this host")
        }
    }

    private var connectionSection: some View {
        GroupBox("Connection") {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
                row("Host", session.host)
                row("Group", session.group?.isEmpty == false ? session.group! : "Ungrouped")
                row("Port", String(session.port))
                row("User", session.username.isEmpty ? "Mac account (\(AppPaths.currentUser))" : session.username)
                row("Terminal", session.terminalType)
                row("Keepalive", session.pingIntervalSecs > 0 ? "\(session.pingIntervalSecs)s" : "Off")
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var proxySection: some View {
        GroupBox("Proxy") {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
                row("Mode", session.proxyMethodName)
                if session.proxyMethod != 0 {
                    row("Proxy", "\(session.proxyHost):\(session.proxyPort)")
                    if session.proxyMethod == 4, !session.proxyTelnetCommand.isEmpty {
                        row("Command", session.proxyTelnetCommand)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var forwardingSection: some View {
        GroupBox("Port Forwardings") {
            if session.portForwardingList.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(session.portForwardingList, id: \.self) { forwarding in
                        Label(forwarding.displayName, systemImage: "arrow.left.arrow.right")
                            .font(.system(.body, design: .monospaced))
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var securitySection: some View {
        GroupBox("Authentication & Compatibility") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: agent.keys.isEmpty ? "key.slash" : "key.fill")
                        .foregroundStyle(agent.keys.isEmpty ? Color.orange : Color.green)
                    Text(agent.keys.isEmpty ? "No keys loaded. Open the Keys window and load a key before connecting." : "\(agent.keys.count) key(s) available in the agent.")
                        .foregroundStyle(.secondary)
                }

                Toggle("Enable legacy SSH algorithms for this session", isOn: legacyBinding)
                Text("Only turn this on for old servers that reject modern algorithms. It re-enables ssh-rsa, SHA-1 key exchange and some CBC ciphers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private func open() {
        TerminalWindowManager.shared.open(session: session, agentSocket: AppPaths.agentSocket)
    }
}
