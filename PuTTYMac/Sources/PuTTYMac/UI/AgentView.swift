import SwiftUI

struct AgentView: View {
    @EnvironmentObject private var agent: AgentManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SSH Keys")
                        .font(.title2.weight(.semibold))
                    Text(agent.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Load Keys") { agent.loadKeys() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Lock") { agent.lockAgent() }
                    .disabled(agent.keys.isEmpty)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)

            Divider()

            List {
                Section("Loaded Keys") {
                    if agent.keys.isEmpty {
                        Text("No keys are loaded in the agent.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(agent.keys) { key in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(key.fingerprint)
                                    .font(.system(.body, design: .monospaced))
                                    .textSelection(.enabled)
                                HStack(spacing: 8) {
                                    Text(key.comment.isEmpty ? "(no comment)" : key.comment)
                                    Text(key.type)
                                    Text("\(key.bits) bits")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("Key Folders") {
                    ForEach(agent.keyFolders, id: \.self) { folder in
                        HStack {
                            Image(systemName: "folder")
                            Text(folder.path)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                agent.removeKeyFolder(folder)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove this folder")
                        }
                    }
                    Button {
                        agent.addKeyFolder()
                    } label: {
                        Label("Add Key Folder…", systemImage: "folder.badge.plus")
                    }

                    Button {
                        agent.convertPPKsToSSH()
                    } label: {
                        Label("Convert PPKs to ~/.ssh", systemImage: "arrow.right.doc.on.clipboard")
                    }
                    .help("Write OpenSSH keys and .pub files to ~/.ssh. Existing files are not overwritten.")

                    Button {
                        agent.forgetSavedPassphrases()
                    } label: {
                        Label("Forget Saved Passphrases", systemImage: "key.slash")
                    }
                    .help("Remove remembered passphrases from the macOS Keychain.")
                }
            }
            .listStyle(.inset)

            Divider()
            Text("Encrypted keys prompt once. If you leave “Remember in Keychain” checked, the passphrase is stored in the login Keychain and used automatically on later launches.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(16)
        }
        .frame(minWidth: 680, minHeight: 460)
    }
}
