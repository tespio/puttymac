import AppKit
import Combine

@MainActor
final class ClipboardHistoryStore: ObservableObject {
    static let shared = ClipboardHistoryStore()

    @Published private(set) var items: [String] = []

    private var timer: Timer?
    private var lastChangeCount = -1
    private let limit = 50

    private var fileURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("clipboard-history.json")
    }

    private init() {
        load()
    }

    func start() {
        guard timer == nil else { return }
        lastChangeCount = -1
        capture()

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.capture()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        capture()
    }

    func clear() {
        items = []
        save()
    }

    private func capture() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        guard let text = pasteboard.string(forType: .string) else { return }
        let value = String(text.prefix(100_000))
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        if let existing = items.firstIndex(of: value) {
            items.remove(at: existing)
        }
        items.insert(value, at: 0)
        if items.count > limit {
            items.removeLast(items.count - limit)
        }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([String].self, from: data) else {
            return
        }
        items = Array(stored.prefix(limit))
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
