import Foundation

/// Nil destinations are deliberate in-memory runs. A configured destination must
/// be written before the caller publishes or acknowledges a change.
enum SettingsStore {
    static func save(_ object: Any, to url: URL?) throws {
        guard let url else { return }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try write(data, to: url)
    }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func failure(_ name: String, _ reason: String) -> HTTPResponse {
        .json(500, ["error": name + "_not_saved", "reason": reason + " Check available space and write access to Application Support, then try again."])
    }
}

/// A grant belongs to one verified revision. Failure to persist a new grant
/// must never enable it. Failure to remove a grant must never keep it active.
struct WidgetGrants {
    private struct Entry: Codable {
        let signature: String
        let actions: [String]
    }

    private let url: URL?
    private let defaults: UserDefaults?
    private static let unsafeKey = "ignoreStaleWidgetGrants"
    private var entries: [String: Entry] = [:]
    private(set) var needsRetry = false

    init(url: URL?, defaults: UserDefaults?) {
        self.url = url
        self.defaults = defaults
        guard let url else { return }
        // A failed revocation may have left an older file behind. Withhold
        // everything across a relaunch until we can replace that file.
        if defaults?.bool(forKey: Self.unsafeKey) == true {
            needsRetry = true
        } else if let data = try? Data(contentsOf: url),
                  let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
    }

    func allowed(_ id: String, revision: String?) -> [String] {
        guard let entry = entries[id], entry.signature == revision else { return [] }
        return entry.actions.filter { Bus.guardedActions.contains($0) }
    }

    mutating func revokeChanged(_ revisions: [String: String]) {
        let count = entries.count
        entries = entries.filter { revisions[$0.key] == $0.value.signature }
        if entries.count != count { needsRetry = true }
        retry()
    }

    /// On failure keep only privileges present both before and after the edit.
    mutating func set(_ id: String, revision: String, actions: [String]) -> Bool {
        let prior = allowed(id, revision: revision)
        entries[id] = actions.isEmpty ? nil : Entry(signature: revision, actions: actions)
        if persist() { return true }
        let retained = prior.filter(actions.contains)
        entries[id] = retained.isEmpty ? nil : Entry(signature: revision, actions: retained)
        if retained != prior { needsRetry = true }
        if needsRetry { defaults?.set(true, forKey: Self.unsafeKey) }
        return false
    }

    mutating func retry() {
        if needsRetry && !persist() { defaults?.set(true, forKey: Self.unsafeKey) }
    }

    private mutating func persist() -> Bool {
        guard let url else { needsRetry = false; return true }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try SettingsStore.write(encoder.encode(entries), to: url)
            defaults?.removeObject(forKey: Self.unsafeKey)
            needsRetry = false
            return true
        } catch {
            return false
        }
    }
}
