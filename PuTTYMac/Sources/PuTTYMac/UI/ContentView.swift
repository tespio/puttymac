import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PuTTYMacCore

struct ContentView: View {
    @EnvironmentObject private var store: SessionStore
    @EnvironmentObject private var agent: AgentManager
    @State private var selection: Set<Session.ID> = []
    @State private var query = ""
    @State private var showAgent = false
    @State private var errorMessage: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var editorContext: EditorContext?
    @State private var sessionToDelete: Session?
    @State private var bulkDeleteRequested = false
    @State private var groupToRename: String?
    @State private var renameGroupText = ""
    @State private var groupToDelete: String?
    @State private var showNewGroup = false
    @State private var newGroupName = ""
    @State private var collapsedGroups: Set<String> = GroupCollapseStore.load()

    private var filteredSessions: [Session] {
        guard !query.isEmpty else { return store.sessions }
        return store.sessions.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.host.localizedCaseInsensitiveContains(query)
                || $0.username.localizedCaseInsensitiveContains(query)
                || ($0.group ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedSessions: [Session] {
        store.sessions.filter { selection.contains($0.id) }
    }

    private var selectedSession: Session? {
        selectedSessions.count == 1 ? selectedSessions.first : nil
    }

    private var existingGroups: [String] {
        store.groups.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    private var groupSections: [GroupSection] {
        let grouped = Dictionary(grouping: filteredSessions) { session -> String in
            session.group?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        var names = Set(store.groups)
        for session in filteredSessions {
            let group = session.group?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !group.isEmpty {
                names.insert(group)
            }
        }

        var sections = names
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { name in
                GroupSection(
                    id: name,
                    title: name,
                    group: name,
                    sessions: (grouped[name] ?? []).sorted {
                        $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                )
            }

        if !query.isEmpty {
            sections = sections.filter { !$0.sessions.isEmpty }
        }

        if let ungrouped = grouped[""], !ungrouped.isEmpty {
            sections.append(GroupSection(
                id: "__ungrouped",
                title: "Ungrouped",
                group: nil,
                sessions: ungrouped.sorted {
                    $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
            ))
        }
        return sections
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 420)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $showAgent) {
            AgentView()
                .environmentObject(agent)
        }
        .sheet(item: $editorContext) { context in
            SessionEditorView(
                session: context.session,
                initialGroup: context.initialGroup,
                existingGroups: existingGroups
            ) { saved in
                selection = [saved.id]
                editorContext = nil
            }
            .environmentObject(store)
        }
        .confirmationDialog(
            "Delete \(selectedSessions.count) Hosts?",
            isPresented: $bulkDeleteRequested,
            titleVisibility: .visible
        ) {
            Button("Delete \(selectedSessions.count) Hosts", role: .destructive) {
                deleteSelected()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Remove these hosts from this Mac. The servers are not changed.")
        }
        .confirmationDialog(
            "Delete Host?",
            isPresented: deleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let sessionToDelete {
                    delete(sessionToDelete)
                }
            }
            Button("Cancel", role: .cancel) {
                sessionToDelete = nil
            }
        } message: {
            Text("Remove “\(sessionToDelete?.name ?? "")” from this Mac. The server is not changed.")
        }
        .confirmationDialog(
            "Delete Group?",
            isPresented: groupDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Delete Group", role: .destructive) {
                if let groupToDelete {
                    store.deleteGroup(groupToDelete)
                }
                groupToDelete = nil
            }
            Button("Cancel", role: .cancel) {
                groupToDelete = nil
            }
        } message: {
            Text("Hosts in “\(groupToDelete ?? "")” will move to Ungrouped. They will not be deleted.")
        }
        .alert("Rename Group", isPresented: renameGroupPresented) {
            TextField("Group name", text: $renameGroupText)
            Button("Rename") {
                if let groupToRename {
                    store.renameGroup(groupToRename, to: renameGroupText)
                }
                groupToRename = nil
            }
            Button("Cancel", role: .cancel) {
                groupToRename = nil
            }
        } message: {
            Text("All hosts in this group will be updated.")
        }
        .alert("New Group", isPresented: $showNewGroup) {
            TextField("Group name", text: $newGroupName)
            Button("Create") {
                store.createGroup(newGroupName)
                newGroupName = ""
            }
            Button("Cancel", role: .cancel) {
                newGroupName = ""
            }
        } message: {
            Text("Create a group first, then add hosts to it.")
        }
        .task {
            agent.bootstrap()
            if LaunchOptions.showAgent {
                showAgent = true
            }
            if LaunchOptions.newHost {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    newHost()
                }
            }
            if let requested = LaunchOptions.openSession ?? ProcessInfo.processInfo.environment["PUTTYMAC_OPEN_SESSION"],
               let session = store.sessions.first(where: { $0.name == requested }) {
                selection = [session.id]
                TerminalWindowManager.shared.open(session: session, agentSocket: AppPaths.agentSocket)
            } else if let requested = LaunchOptions.selectSession ?? ProcessInfo.processInfo.environment["PUTTYMAC_SELECT_SESSION"],
                      let session = store.sessions.first(where: { $0.name == requested }) {
                selection = [session.id]
            }
        }
        .onChange(of: store.errorMessage) { _, value in
            if let value {
                errorMessage = value
                store.errorMessage = nil
            }
        }
        .onChange(of: agent.errorMessage) { _, value in
            if let value {
                errorMessage = value
                agent.errorMessage = nil
            }
        }
        .background(WindowConfigurator())
        .alert("PuTTYMac", isPresented: errorPresented) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private var deleteConfirmationPresented: Binding<Bool> {
        Binding(
            get: { sessionToDelete != nil },
            set: { if !$0 { sessionToDelete = nil } }
        )
    }

    private var groupDeleteConfirmationPresented: Binding<Bool> {
        Binding(
            get: { groupToDelete != nil },
            set: { if !$0 { groupToDelete = nil } }
        )
    }

    private var renameGroupPresented: Binding<Bool> {
        Binding(
            get: { groupToRename != nil },
            set: { if !$0 { groupToRename = nil } }
        )
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    newHost()
                } label: {
                    Label("New", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Add a new SSH host")

                Menu {
                    Button("PuTTY .reg…") {
                        importSessions()
                    }
                    Button("iTerm2 Profiles") {
                        importITerm2()
                    }
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .controlSize(.small)
                .help("Import PuTTY or iTerm2 hosts")

                Menu {
                    Button("New Group…") {
                        newGroupName = ""
                        showNewGroup = true
                    }
                    Divider()
                    Button("Collapse All Groups") {
                        collapseAllGroups()
                    }
                    Button("Expand All Groups") {
                        expandAllGroups()
                    }
                } label: {
                    Label("Group", systemImage: "folder.badge.plus")
                }
                .menuStyle(.borderlessButton)
                .controlSize(.small)
                .help("Create or collapse groups")

                Button {
                    collapseAllGroups()
                } label: {
                    Image(systemName: "chevron.up.2")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Collapse all groups")

                Button {
                    expandAllGroups()
                } label: {
                    Image(systemName: "chevron.down.2")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Expand all groups")

                Spacer()

                Button {
                    showAgent = true
                } label: {
                    Image(systemName: "key.horizontal")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Manage SSH keys")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            List(selection: $selection) {
                ForEach(groupSections) { section in
                    Section {
                        if !collapsedGroups.contains(section.id) {
                            if section.sessions.isEmpty {
                                Text("No hosts in this group")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(section.sessions) { session in
                                    sessionRow(session)
                                }
                            }
                        }
                    } header: {
                        groupHeader(section)
                    }
                }
            }
            .background(
                ListDoubleClickCatcher { isShiftDown in
                    guard let selectedSession else { return }
                    if isShiftDown {
                        openTab(selectedSession)
                    } else {
                        open(selectedSession)
                    }
                }
            )
            .searchable(text: $query, placement: .sidebar, prompt: "Search hosts or groups")
            .navigationTitle("Hosts")
            .toolbar {
                ToolbarItem {
                    Button {
                        newHost()
                    } label: {
                        Label("New Host", systemImage: "plus")
                    }
                }
                ToolbarItem {
                    Menu("Import") {
                        Button("PuTTY .reg…") { importSessions() }
                        Button("iTerm2 Profiles") { importITerm2() }
                    }
                }
                ToolbarItem {
                    Button {
                        newGroupName = ""
                        showNewGroup = true
                    } label: {
                        Label("New Group", systemImage: "folder.badge.plus")
                    }
                }
                ToolbarItem {
                    Button("Keys") { showAgent = true }
                }
            }
            .onDeleteCommand {
                if let selectedSession {
                    requestDelete(selectedSession)
                }
            }

            Divider()
            HStack(spacing: 6) {
                Image(systemName: agent.keys.isEmpty ? "key.slash" : "key.fill")
                    .foregroundStyle(agent.keys.isEmpty ? Color.secondary : Color.green)
                Text(agent.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Manage") { showAgent = true }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if selectedSessions.count > 1 {
            MultiSelectionView(
                sessions: selectedSessions,
                groups: existingGroups,
                onMove: { group in
                    move(selectedSessions, to: group)
                },
                onClear: {
                    selection = []
                },
                onDelete: {
                    requestBulkDelete()
                }
            )
        } else if let selectedSession {
            SessionDetailView(
                session: selectedSession,
                onEdit: { edit(selectedSession) },
                onDelete: { requestDelete(selectedSession) },
                onDuplicate: { duplicate(selectedSession) },
                onOpenNewTab: { openTab(selectedSession) }
            )
        } else {
            ContentUnavailableView {
                Label(
                    store.sessions.isEmpty ? "No Hosts Yet" : "No Host Selected",
                    systemImage: "terminal"
                )
            } description: {
                Text(
                    store.sessions.isEmpty
                        ? "Add an SSH host, or import the PuTTY registry export you already use."
                        : "Choose a host from the sidebar, or add a new one."
                )
            } actions: {
                Button("New Host") {
                    newHost()
                }
                .buttonStyle(.borderedProminent)

                Button("Import PuTTY .reg") {
                    importSessions()
                }

                Button("Import iTerm2") {
                    importITerm2()
                }
            }
        }
    }

    private func groupHeader(_ section: GroupSection) -> some View {
        HStack(spacing: 6) {
            Button {
                toggleGroup(section)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: collapsedGroups.contains(section.id) ? "chevron.right" : "chevron.down")
                        .frame(width: 12)
                    Image(systemName: section.group == nil ? "tray" : "folder")
                    Text(section.title)
                        .lineLimit(1)
                    Spacer()
                    Text("\(section.sessions.count)")
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(collapsedGroups.contains(section.id) ? "Expand group" : "Collapse group")

            if let group = section.group {
                Menu {
                    Button(collapsedGroups.contains(section.id) ? "Expand Group" : "Collapse Group") {
                        toggleGroup(section)
                    }
                    Divider()
                    Button("New Host in Group…") {
                        newHost(in: group)
                    }
                    Button("Rename Group…") {
                        groupToRename = group
                        renameGroupText = group
                    }
                    Divider()
                    Button("Delete Group…", role: .destructive) {
                        groupToDelete = group
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Manage group")
            }
        }
        .font(.caption.weight(.semibold))
        .textCase(nil)
        .contextMenu {
            if let group = section.group {
                Button(collapsedGroups.contains(section.id) ? "Expand Group" : "Collapse Group") {
                    toggleGroup(section)
                }
                Divider()
                Button("New Host in Group…") {
                    newHost(in: group)
                }
                Button("Rename Group…") {
                    groupToRename = group
                    renameGroupText = group
                }
                Divider()
                Button("Delete Group…", role: .destructive) {
                    groupToDelete = group
                }
            } else {
                Button("New Host…") {
                    newHost()
                }
                Button("New Group…") {
                    newGroupName = ""
                    showNewGroup = true
                }
            }
        }
    }

    private func collapseAllGroups() {
        collapsedGroups = Set(groupSections.map(\.id))
        GroupCollapseStore.save(collapsedGroups)
    }

    private func expandAllGroups() {
        collapsedGroups = []
        GroupCollapseStore.save(collapsedGroups)
    }

    private func toggleGroup(_ section: GroupSection) {
        if collapsedGroups.contains(section.id) {
            collapsedGroups.remove(section.id)
        } else {
            collapsedGroups.insert(section.id)
        }
        GroupCollapseStore.save(collapsedGroups)
    }

    private func sessionRow(_ session: Session) -> some View {
        SessionRow(session: session)
            .tag(session.id)
            .contentShape(Rectangle())
            .help("Double-click to open this session")
            .contextMenu {
                Button("Open in New Window") {
                    open(session)
                }
                Button("Open in New Tab") {
                    openTab(session)
                }
                Button("Edit…") {
                    edit(session)
                }
                Button("Duplicate") {
                    duplicate(session)
                }

                Menu("Move to Group") {
                    Button("Ungrouped") {
                        move(moveTargets(for: session), to: nil)
                    }
                    ForEach(existingGroups, id: \.self) { group in
                        Button(group) {
                            move(moveTargets(for: session), to: group)
                        }
                    }
                }

                Divider()
                Button("Delete…", role: .destructive) {
                    requestDelete(session)
                }
            }
    }

    private func open(_ session: Session) {
        TerminalWindowManager.shared.open(session: session, agentSocket: AppPaths.agentSocket)
    }

    private func openTab(_ session: Session) {
        TerminalWindowManager.shared.openTab(session: session, agentSocket: AppPaths.agentSocket)
    }

    private func moveTargets(for session: Session) -> [Session] {
        if selection.contains(session.id), selectedSessions.count > 1 {
            return selectedSessions
        }
        return [session]
    }

    private func move(_ sessions: [Session], to group: String?) {
        for session in sessions {
            store.setGroup(group, for: session)
        }
    }

    private func newHost(in group: String? = nil) {
        editorContext = EditorContext(session: nil, initialGroup: group)
    }

    private func edit(_ session: Session) {
        editorContext = EditorContext(session: session, initialGroup: nil)
    }

    private func duplicate(_ session: Session) {
        let copy = store.duplicate(session)
        selection = [copy.id]
    }

    private func requestDelete(_ session: Session) {
        if selection.contains(session.id), selectedSessions.count > 1 {
            bulkDeleteRequested = true
        } else {
            sessionToDelete = session
        }
    }

    private func requestBulkDelete() {
        guard selectedSessions.count > 1 else { return }
        bulkDeleteRequested = true
    }

    private func delete(_ session: Session) {
        store.delete(session)
        selection.remove(session.id)
        sessionToDelete = nil
    }

    private func deleteSelected() {
        let targets = selectedSessions
        for session in targets {
            store.delete(session)
            selection.remove(session.id)
        }
        selection = []
        bulkDeleteRequested = false
    }

    private func importITerm2() {
        store.importITerm2Profiles()
    }

    private func importSessions() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        if let type = UTType(filenameExtension: "reg") {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.importFile(url)
    }
}

private struct EditorContext: Identifiable {
    let id = UUID()
    let session: Session?
    let initialGroup: String?
}

private struct GroupSection: Identifiable {
    let id: String
    let title: String
    let group: String?
    let sessions: [Session]
}

private struct ListDoubleClickCatcher: NSViewRepresentable {
    let onDoubleClick: (Bool) -> Void

    @MainActor
    final class Coordinator {
        var onDoubleClick: ((Bool) -> Void)?
        weak var view: NSView?
        private var monitor: Any?

        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard event.clickCount == 2,
                      let windowNumber = event.window?.windowNumber else {
                    return event
                }
                let location = event.locationInWindow
                Task { @MainActor [weak self] in
                    guard let self,
                          let view = self.view,
                          view.window?.windowNumber == windowNumber else {
                        return
                    }
                    let point = view.convert(location, from: nil)
                    if view.bounds.contains(point) {
                        self.onDoubleClick?(event.modifierFlags.contains(.shift))
                    }
                }
                return event
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }

    final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        context.coordinator.view = view
        context.coordinator.onDoubleClick = onDoubleClick
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onDoubleClick = onDoubleClick
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }
}

private struct MultiSelectionView: View {
    let sessions: [Session]
    let groups: [String]
    let onMove: (String?) -> Void
    let onClear: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 42, weight: .regular))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(sessions.count) Hosts Selected")
                        .font(.title2.weight(.semibold))
                    Text("Move all selected hosts to a group, or delete them.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(sessions.prefix(8)) { session in
                    Text(session.name)
                        .lineLimit(1)
                }
                if sessions.count > 8 {
                    Text("and \(sessions.count - 8) more")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 10) {
                Menu {
                    Button("Ungrouped") {
                        onMove(nil)
                    }
                    if !groups.isEmpty {
                        Divider()
                        ForEach(groups, id: \.self) { group in
                            Button(group) {
                                onMove(group)
                            }
                        }
                    }
                } label: {
                    Label("Move to Group", systemImage: "folder")
                }
                .menuStyle(.borderedButton)
                .controlSize(.large)

                Button("Clear Selection") {
                    onClear()
                }
                .controlSize(.large)

                Button("Delete \(sessions.count) Hosts…", role: .destructive) {
                    onDelete()
                }
                .controlSize(.large)
            }

            Text("Double-click a host to open its session. Use ⌘-click or ⇧-click to select more hosts.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(36)
        .frame(maxWidth: 640, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SessionRow: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
                Text(session.name)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(session.displayTarget)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if session.proxyMethod != 0 {
                Label(session.proxyDescription, systemImage: "arrow.triangle.branch")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}
