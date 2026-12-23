import Combine
import Foundation
import PuTTYMacCore

@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var groups: [String] = []
    @Published var errorMessage: String?

    private let fileManager = FileManager.default
    private let groupsKey = "hostGroups"

    init() {
        load()
        loadGroups()
    }

    @discardableResult
    func createGroup(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = groups.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing
        }
        groups.append(trimmed)
        sortGroups()
        saveGroups()
        return trimmed
    }

    func ensureGroup(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !groups.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            groups.append(trimmed)
            sortGroups()
            saveGroups()
        }
    }

    func importFile(_ url: URL) {
        do {
            let parsed = try PuTTYRegParser().parse(fileURL: url)
            guard !parsed.isEmpty else {
                throw SessionStoreError.empty
            }
            // Import is additive: never delete manually created hosts when a
            // colleague re-imports a PuTTY registry export.
            let existingNames = Set(sessions.map { $0.name.lowercased() })
            let additions = parsed.filter { !existingNames.contains($0.name.lowercased()) }
            sessions.append(contentsOf: additions)
            for session in additions {
                if let group = session.group {
                    ensureGroup(group)
                }
            }
            sortSessions()
            save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importIdentity(_ session: Session) -> String {
        "\(session.host.lowercased()):\(session.port):\(session.username.lowercased()):\(session.portForwardings)"
    }

    func importITerm2Profiles() {
        let home = fileManager.homeDirectoryForCurrentUser
        var urls: [URL] = []
        let plist = home.appendingPathComponent("Library/Preferences/com.googlecode.iterm2.plist")
        if fileManager.fileExists(atPath: plist.path) {
            urls.append(plist)
        }
        let dynamic = home.appendingPathComponent("Library/Application Support/iTerm2/DynamicProfiles", isDirectory: true)
        if let files = try? fileManager.contentsOfDirectory(at: dynamic, includingPropertiesForKeys: nil) {
            urls.append(contentsOf: files.filter { $0.pathExtension.lowercased() == "json" })
        }

        guard !urls.isEmpty else {
            errorMessage = ITerm2ImportError.noProfiles.localizedDescription
            return
        }

        do {
            let parsed = try ITerm2Importer().importProfiles(from: urls)
            var usedNames = Set(sessions.map { $0.name.lowercased() })
            var usedHosts = Set(sessions.map { importIdentity($0) })
            var additions: [Session] = []
            for var session in parsed {
                let identity = importIdentity(session)
                guard !usedHosts.contains(identity) else { continue }
                usedHosts.insert(identity)

                if usedNames.contains(session.name.lowercased()) {
                    let base = session.name
                    var candidate = "\(base) (\(session.host))"
                    var index = 2
                    while usedNames.contains(candidate.lowercased()) {
                        candidate = "\(base) (\(session.host)) \(index)"
                        index += 1
                    }
                    session.name = candidate
                }
                usedNames.insert(session.name.lowercased())
                additions.append(session)
            }
            guard !additions.isEmpty else {
                errorMessage = "All iTerm2 SSH profiles are already imported."
                return
            }
            sessions.append(contentsOf: additions)
            for session in additions {
                if let group = session.group {
                    ensureGroup(group)
                }
            }
            sortSessions()
            save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func add(_ session: Session) -> Session {
        sessions.append(session)
        if let group = session.group {
            ensureGroup(group)
        }
        sortSessions()
        save()
        return session
    }

    func update(_ session: Session) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else {
            sessions.append(session)
            sortSessions()
            save()
            return
        }
        sessions[index] = session
        if let group = session.group {
            ensureGroup(group)
        }
        sortSessions()
        save()
    }

    func delete(_ session: Session) {
        sessions.removeAll { $0.id == session.id }
        save()
    }

    @discardableResult
    func duplicate(_ session: Session) -> Session {
        var copy = session
        copy.id = UUID()
        copy.name = "\(session.name) copy"
        copy.legacyCompatibility = session.legacyCompatibility
        sessions.append(copy)
        if let group = copy.group {
            ensureGroup(group)
        }
        sortSessions()
        save()
        return copy
    }

    func setGroup(_ group: String?, for session: Session) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        let trimmed = group?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
        sessions[index].group = value
        if let value {
            ensureGroup(value)
        }
        save()
    }

    func renameGroup(_ old: String, to new: String) {
        let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != old else { return }

        if let existing = groups.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            if existing != old {
                // Merge into the existing group rather than creating a duplicate.
                for index in sessions.indices where sessions[index].group == old {
                    sessions[index].group = existing
                }
                groups.removeAll { $0 == old }
                saveGroups()
                save()
                return
            }
        }

        for index in sessions.indices where sessions[index].group == old {
            sessions[index].group = trimmed
        }
        if let groupIndex = groups.firstIndex(of: old) {
            groups[groupIndex] = trimmed
        } else {
            groups.append(trimmed)
        }
        sortGroups()
        saveGroups()
        save()
    }

    func deleteGroup(_ name: String) {
        for index in sessions.indices where sessions[index].group == name {
            sessions[index].group = nil
        }
        groups.removeAll { $0 == name }
        saveGroups()
        save()
    }

    private func loadGroups() {
        var saved = UserDefaults.standard.stringArray(forKey: groupsKey) ?? []
        for session in sessions {
            if let group = session.group, !group.isEmpty,
               !saved.contains(where: { $0.caseInsensitiveCompare(group) == .orderedSame }) {
                saved.append(group)
            }
        }
        groups = saved
        sortGroups()
    }

    private func saveGroups() {
        UserDefaults.standard.set(groups, forKey: groupsKey)
    }

    private func sortGroups() {
        groups.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func setLegacyCompatibility(_ enabled: Bool, for id: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].legacyCompatibility = enabled
        save()
    }

    private func sortSessions() {
        sessions.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(sessions)
            try data.write(to: AppPaths.sessionsFile, options: .atomic)
        } catch {
            errorMessage = "Could not save sessions: \(error.localizedDescription)"
        }
    }

    private func load() {
        guard fileManager.fileExists(atPath: AppPaths.sessionsFile.path) else { return }
        do {
            let data = try Data(contentsOf: AppPaths.sessionsFile)
            sessions = try JSONDecoder().decode([Session].self, from: data)
        } catch {
            errorMessage = "Could not load saved sessions: \(error.localizedDescription)"
        }
    }
}

private enum SessionStoreError: LocalizedError {
    case empty

    var errorDescription: String? {
        "No PuTTY sessions were found in that file."
    }
}
