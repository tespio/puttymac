import AppKit
import SwiftUI

@main
@MainActor
struct PuTTYMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: SessionStore
    @StateObject private var agent: AgentManager

    init() {
        TerminalPreferences.registerBundledFonts()
        if CommandLine.arguments.contains("--agent-test") {
            let manager = AgentManager()
            manager.bootstrap()
            print(manager.status)
            if let error = manager.errorMessage {
                print("error: \(error)")
            }
            for key in manager.keys {
                print(key.display)
            }
            exit(0)
        }
        if let index = CommandLine.arguments.firstIndex(of: "--proxy") {
            ProxyRunner.run(arguments: Array(CommandLine.arguments[index...]))
        }
        if let index = CommandLine.arguments.firstIndex(of: "--print-ssh"), index + 1 < CommandLine.arguments.count {
            let name = CommandLine.arguments[index + 1]
            let store = SessionStore()
            guard let session = store.sessions.first(where: { $0.name == name }) else {
                print("session not found: \(name)")
                exit(2)
            }
            let configuration = SSHCommandBuilder.configuration(
                for: session,
                agentSocket: AppPaths.agentSocket,
                appExecutable: Bundle.main.executablePath ?? CommandLine.arguments[0]
            )
            print(([configuration.executable] + configuration.arguments).map(AppPaths.shellQuote).joined(separator: " "))
            print("env: \(configuration.environment.joined(separator: " "))")
            exit(0)
        }
        _store = StateObject(wrappedValue: SessionStore())
        _agent = StateObject(wrappedValue: AgentManager())
    }

    var body: some Scene {
        WindowGroup("PuTTYMac") {
            ContentView()
                .environmentObject(store)
                .environmentObject(agent)
                .frame(minWidth: 1180, minHeight: 700)
        }
        .defaultSize(width: 1280, height: 780)
        .windowResizability(.contentMinSize)

        Settings {
            TerminalSettingsView()
        }
    }
}


@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        UserDefaults.standard.synchronize()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ClipboardHistoryStore.shared.start()
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard let window = NSApp.windows.first(where: { $0.isVisible }) else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.contentMinSize = NSSize(width: 1180, height: 700)
            if window.contentView?.bounds.width ?? 0 < 1180 {
                window.setContentSize(NSSize(width: 1320, height: 800))
                window.center()
            }
        }
    }
}
