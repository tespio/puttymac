import Foundation

enum GroupCollapseStore {
    static var fileURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("collapsed-groups.json")
    }

    static func load() -> Set<String> {
        guard let data = try? Data(contentsOf: fileURL),
              let groups = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(groups)
    }

    static func save(_ groups: Set<String>) {
        let values = groups.sorted()
        guard let data = try? JSONEncoder().encode(values) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
