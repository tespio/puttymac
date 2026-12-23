import AppKit
import PuTTYMacCore
import SwiftTerm

@MainActor
final class TerminalWindowManager {
    static let shared = TerminalWindowManager()

    private var controllers: [UUID: TerminalWindowController] = [:]
    private var lastController: TerminalWindowController?

    func open(session: Session, agentSocket: String) {
        let controller = TerminalWindowController(session: session, agentSocket: agentSocket)
        controllers[controller.id] = controller
        lastController = controller
        controller.show()
    }

    func openTab(
        session: Session,
        agentSocket: String,
        relativeTo explicitAnchor: TerminalWindowController? = nil
    ) {
        let controller = TerminalWindowController(session: session, agentSocket: agentSocket)
        controllers[controller.id] = controller

        let anchor = explicitAnchor
            ?? controllers.values.first(where: { $0 !== controller && $0.session.id == session.id })
            ?? lastController

        lastController = controller
        if let anchor {
            anchor.window.tabbingMode = .preferred
            anchor.window.tabbingIdentifier = "PuTTYMacTerminal"
            controller.window.tabbingMode = .preferred
            controller.window.tabbingIdentifier = "PuTTYMacTerminal"
            anchor.window.addTabbedWindow(controller.window, ordered: .above)
        }
        controller.show()
    }

    fileprivate func closed(_ controller: TerminalWindowController) {
        controllers.removeValue(forKey: controller.id)
        if lastController === controller {
            lastController = controllers.values.first
        }
    }
}

@MainActor
final class TerminalWindowController: NSObject, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    let id = UUID()
    let session: Session
    private let agentSocket: String
    fileprivate let window: NSWindow
    private let terminal: LocalProcessTerminalView
    private var didStart = false
    private var defaultsObserver: NSObjectProtocol?
    private var middleClickMonitor: Any?

    init(session: Session, agentSocket: String) {
        self.session = session
        self.agentSocket = agentSocket
        self.window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        self.terminal = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
        super.init()

        window.title = session.name
        window.minSize = NSSize(width: 480, height: 320)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = terminal
        window.center()

        terminal.autoresizingMask = [.width, .height]
        terminal.processDelegate = self
        terminal.font = TerminalPreferences.font
        TerminalTheme.current.apply(to: terminal)
        applyBackgroundOpacity()
        terminal.menu = makeContextMenu()

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.applyBackgroundOpacity()
            }
        }

        middleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
            guard let self,
                  event.buttonNumber == 2,
                  event.window === self.window else { return event }
            let point = self.terminal.convert(event.locationInWindow, from: nil)
            guard self.terminal.bounds.contains(point) else { return event }
            self.showClipboardHistory(at: point)
            return nil
        }
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard !didStart else { return }
        didStart = true
        start()
    }

    private func start() {
        print("PuTTYMac terminal start for \(session.name)")
        guard let executable = Bundle.main.executablePath else {
            presentError("The application executable path is unavailable.")
            return
        }
        let configuration = SSHCommandBuilder.configuration(
            for: session,
            agentSocket: agentSocket,
            appExecutable: executable
        )
        terminal.startProcess(
            executable: configuration.executable,
            args: configuration.arguments,
            environment: configuration.environment
        )
    }

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let newTab = NSMenuItem(
            title: "Duplicate Session in New Tab",
            action: #selector(duplicateInNewTab),
            keyEquivalent: ""
        )
        newTab.target = self
        menu.addItem(newTab)

        let newWindow = NSMenuItem(
            title: "Duplicate Session in New Window",
            action: #selector(duplicateInNewWindow),
            keyEquivalent: ""
        )
        newWindow.target = self
        menu.addItem(newWindow)

        menu.addItem(.separator())

        let clipboard = NSMenuItem(
            title: "Clipboard History…",
            action: #selector(showClipboardHistoryFromMenu),
            keyEquivalent: ""
        )
        clipboard.target = self
        menu.addItem(clipboard)

        menu.addItem(.separator())

        let anotherHost = NSMenuItem(
            title: "Open Another Host in This Tab Group…",
            action: #selector(openAnotherHostInCurrentTabGroup),
            keyEquivalent: ""
        )
        anotherHost.target = self
        menu.addItem(anotherHost)

        menu.addItem(.separator())

        let close = NSMenuItem(title: "Close Tab", action: #selector(closeCurrentTab), keyEquivalent: "")
        close.target = self
        menu.addItem(close)

        return menu
    }

    @objc private func duplicateInNewTab() {
        TerminalWindowManager.shared.openTab(
            session: session,
            agentSocket: agentSocket,
            relativeTo: self
        )
    }

    @objc private func duplicateInNewWindow() {
        TerminalWindowManager.shared.open(session: session, agentSocket: agentSocket)
    }

    private func showClipboardHistory(at point: NSPoint) {
        ClipboardHistoryStore.shared.refresh()
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "Clipboard History", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let entries = Array(ClipboardHistoryStore.shared.items.prefix(20))
        if entries.isEmpty {
            let empty = NSMenuItem(title: "No clipboard items", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for entry in entries {
                let preview = entry
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\t", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let title = preview.count > 70 ? String(preview.prefix(70)) + "…" : preview
                let item = NSMenuItem(title: title, action: #selector(pasteClipboardItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Clipboard History", action: #selector(clearClipboardHistory), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        menu.popUp(positioning: nil, at: point, in: terminal)
    }

    @objc private func showClipboardHistoryFromMenu() {
        showClipboardHistory(at: NSPoint(x: terminal.bounds.midX, y: terminal.bounds.midY))
    }

    @objc private func pasteClipboardItem(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        terminal.pasteText(text)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func clearClipboardHistory() {
        ClipboardHistoryStore.shared.clear()
    }

    @objc private func openAnotherHostInCurrentTabGroup() {
        let sessions = SessionStore().sessions
            .filter(\.isSupported)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !sessions.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "No Hosts Available"
            alert.informativeText = "Add a host in the main window first."
            alert.beginSheetModal(for: window)
            return
        }

        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 26), pullsDown: false)
        popup.addItems(withTitles: sessions.map(\.name))

        let alert = NSAlert()
        alert.messageText = "Open Another Host in This Tab Group"
        alert.informativeText = "The selected host opens as a new tab in this window."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = popup
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let index = popup.indexOfSelectedItem
            guard sessions.indices.contains(index) else { return }
            TerminalWindowManager.shared.openTab(
                session: sessions[index],
                agentSocket: self.agentSocket,
                relativeTo: self
            )
        }
    }

    @objc private func closeCurrentTab() {
        window.performClose(nil)
    }

    private func applyBackgroundOpacity() {
        let opacity = CGFloat(TerminalPreferences.backgroundOpacity)
        terminal.backgroundOpacity = opacity
        terminal.translucentCellBackgrounds = true
        let opaque = opacity >= 0.999
        window.isOpaque = opaque
        window.backgroundColor = opaque ? TerminalTheme.current.backgroundColor : .clear
    }

    private func presentError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Could not start SSH"
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        terminal.terminate()
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        if let middleClickMonitor {
            NSEvent.removeMonitor(middleClickMonitor)
            self.middleClickMonitor = nil
        }
        TerminalWindowManager.shared.closed(self)
    }

    // MARK: - LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard !title.isEmpty else { return }
        window.title = "\(session.name) — \(title)"
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        if exitCode == 0 {
            window.close()
        } else {
            let code = exitCode.map(String.init) ?? "signal"
            window.title = "\(session.name) — SSH exited (\(code))"
        }
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        print("PuTTYMac terminal failed to start: \(String(describing: error))")
        presentError(String(describing: error))
    }
}
