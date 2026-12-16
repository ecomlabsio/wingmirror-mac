import Foundation

/// Adds Wingmirror's hooks to Codex's `hooks.json`, and takes them out again.
///
/// Codex runs the commands in that file for each event, with the event as JSON on standard input.
/// One entry is added per event, each running the same script with the bus path for that event.
/// All but one are `async`, so Codex never waits on the panel; the permission request is the one
/// Codex waits for, because the script's output answers it.
///
/// The file belongs to the user and to any other tool that writes hooks there. Only handlers
/// with the exact command Wingmirror generates are added, replaced or removed. Every other handler,
/// matcher group, event and top-level key stays as it was, in the same order. The file is backed
/// up before every change. It is rewritten as pretty-printed JSON with sorted keys, so the order
/// of its keys may change, but nothing in it is lost.
///
/// Codex runs only hooks the user has reviewed and trusted, so after an install it asks about
/// these (Settings → Hooks in the app, `/hooks` in the terminal).
public struct CodexHooksInstaller {
    /// Codex's hooks file, normally ~/.codex/hooks.json.
    public var hooksURL: URL
    /// Where the script and the record of what was added live.
    public var supportDirectory: URL
    public var now: () -> Date = { Date() }

    public init(hooksURL: URL, supportDirectory: URL) {
        self.hooksURL = hooksURL
        self.supportDirectory = supportDirectory
    }

    public static func standard() -> CodexHooksInstaller {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return CodexHooksInstaller(hooksURL: home.appendingPathComponent(".codex/hooks.json"),
                                   supportDirectory: home.appendingPathComponent("Library/Application Support/Wingmirror/hooks"))
    }

    public enum HooksFileError: Error, CustomStringConvertible {
        case noCodex(URL)
        case unreadable(URL, String)
        case notAnObject(URL)
        case hooksNotAnObject(URL)
        case eventNotAList(URL, String)
        case missingScript

        public var description: String {
            switch self {
            case .noCodex(let url): return "\(url.path) does not exist; Codex does not seem to be set up on this Mac"
            case .unreadable(let url, let reason): return "could not read \(url.path): \(reason); nothing was changed"
            case .notAnObject(let url): return "\(url.path) does not hold a JSON object; nothing was changed"
            case .hooksNotAnObject(let url): return "the hooks setting in \(url.path) is not an object of events; nothing was changed"
            case .eventNotAList(let url, let event): return "the \(event) setting in \(url.path) is not a list of hooks; nothing was changed"
            case .missingScript: return "the Codex hook script is missing from the build"
            }
        }
    }

    // MARK: what gets written

    /// Event, bus path, the hook timeout in seconds, and whether Codex runs it without waiting.
    static let events: [(event: String, path: String, timeout: Int, async: Bool)] = [
        ("SessionStart", "session-start", 5, true),
        // Codex gives these two three seconds at most.
        ("SessionEnd", "session-end", 3, true),
        ("UserPromptSubmit", "turn", 5, true),
        ("Stop", "turn", 5, true),
        ("Interrupt", "turn", 3, true),
        ("PreToolUse", "tool-start", 5, true),
        ("PostToolUse", "tool-done", 5, true),
        ("SubagentStop", "helper-done", 5, true),
        // The one Codex waits for: the script prints the answer given on the panel. An async
        // hook cannot decide anything, so this one is not, and it is given the time a person
        // may take to answer.
        ("PermissionRequest", "permission", 600, false),
    ]

    static let scriptName = "codex-hook.sh"
    var scriptURL: URL { supportDirectory.appendingPathComponent(CodexHooksInstaller.scriptName) }
    var stateURL: URL { supportDirectory.appendingPathComponent("codex-hooks-state.json") }

    /// The command for one bus path. The script's path is inside single quotes because the
    /// support directory contains a space; a single quote in the path closes the quotes, is
    /// written escaped, and opens them again.
    func command(for path: String) -> String {
        "/bin/sh '" + scriptURL.path.replacingOccurrences(of: "'", with: "'\\''") + "' " + path
    }

    private func handler(for entry: (event: String, path: String, timeout: Int, async: Bool)) -> [String: Any] {
        var handler: [String: Any] = ["type": "command", "command": command(for: entry.path), "timeout": entry.timeout]
        if entry.async { handler["async"] = true }
        return handler
    }

    /// Whether Codex has a folder to add to.
    public var codexPresent: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: hooksURL.deletingLastPathComponent().path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    // MARK: install

    /// Returns the backup of the file as it was, or nil if there was no file or nothing in it
    /// needed changing.
    @discardableResult
    public func install() throws -> URL? {
        guard codexPresent else { throw HooksFileError.noCodex(hooksURL.deletingLastPathComponent()) }
        let target = hooksURL.resolvingSymlinksInPath()
        // Everything that can refuse does so here, before anything is written anywhere.
        let existing = try read(target)
        let script = try bundledScript()

        var root = existing ?? [:]
        // Whatever of ours is there is taken out first, under any event, so an older or partial
        // set is replaced and never added to.
        var hooks = withoutOurs(in: root["hooks"] as? [String: Any] ?? [:])
        for entry in CodexHooksInstaller.events {
            hooks[entry.event] = (hooks[entry.event] as? [Any] ?? []) + [["hooks": [handler(for: entry)]]]
        }
        root["hooks"] = hooks

        try writeScript(script)
        if let existing, NSDictionary(dictionary: existing).isEqual(to: root) { return nil }

        let backup = try existing.map { _ in try backUp(target) }
        // Kept for uninstall, which takes the file or the key away again only if it was added here.
        let previous = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))) as? [String: Any]) ?? [:]
        let ours = existing.map(containsOurs) ?? false
        let originalEvents = existing?["hooks"] as? [String: Any] ?? [:]
        let empty = CodexHooksInstaller.events.map(\.event).filter { (originalEvents[$0] as? [Any])?.isEmpty == true }
        let alreadyEmpty = ours ? previous["empty_events"] as? [String] ?? [] : []
        let state: [String: Any] = [
            "created_file": existing == nil || (ours && previous["created_file"] as? Bool == true),
            "added_hooks_key": existing?["hooks"] == nil || (ours && previous["added_hooks_key"] as? Bool == true),
            "empty_events": Set(empty + alreadyEmpty).sorted(),
            "installed_at": ISO8601DateFormatter().string(from: now()),
        ]
        try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]).write(to: stateURL, options: .atomic)
        try write(root, to: target)
        return backup
    }

    // MARK: uninstall

    /// Returns the backup of the file as it was, or nil if there was nothing of ours in it.
    @discardableResult
    public func uninstall() throws -> URL? {
        let target = hooksURL.resolvingSymlinksInPath()
        guard var root = try read(target), containsOurs(root) else {
            removeOurFiles()
            return nil
        }
        let backup = try backUp(target)
        let state = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))) as? [String: Any]) ?? [:]

        let before = root["hooks"] as? [String: Any] ?? [:]
        var hooks = withoutOurs(in: before)
        for event in state["empty_events"] as? [String] ?? [] where before[event] != nil && hooks[event] == nil {
            hooks[event] = [Any]()
        }
        root["hooks"] = hooks.isEmpty && state["added_hooks_key"] as? Bool == true ? nil : hooks
        if root.isEmpty, state["created_file"] as? Bool == true {
            // The file was made by the install and holds nothing else.
            try FileManager.default.removeItem(at: target)
        } else {
            try write(root, to: target)
        }
        removeOurFiles()
        return backup
    }

    // MARK: refresh

    /// Brings the installed script up to date with the one in this build, for a Mac that was
    /// connected by an earlier version. Only the script file is written, and only if our hooks
    /// are installed and the script differs; hooks.json is read and never changed.
    public func refreshScript() {
        guard let root = try? read(hooksURL.resolvingSymlinksInPath()), containsOurs(root), let script = try? bundledScript() else { return }
        try? writeScript(script)
    }

    // MARK: status

    /// `installed` is true when any hook of ours is in the file. `missingEvents` lists the events
    /// that have no hook running this script with the right path, so an entry left by an older
    /// version counts as missing and a repair replaces it.
    public func status() throws -> (installed: Bool, missingEvents: [String]) {
        let root = try read(hooksURL.resolvingSymlinksInPath()) ?? [:]
        let hooks = root["hooks"] as? [String: Any] ?? [:]
        let missing = CodexHooksInstaller.events.filter { entry in
            !handlers(hooks[entry.event]).contains { NSDictionary(dictionary: $0).isEqual(to: handler(for: entry)) }
        }
        return (containsOurs(root), missing.map(\.event))
    }

    // MARK: helpers

    /// An identically named script elsewhere belongs to whoever installed it.
    private func isOurs(_ handler: Any) -> Bool {
        guard let item = handler as? [String: Any], item["type"] as? String == "command",
              let supplied = item["command"] as? String else { return false }
        return Self.events.contains { supplied == command(for: $0.path) }
    }

    private func handlers(_ groups: Any?) -> [[String: Any]] {
        (groups as? [Any] ?? []).flatMap { ($0 as? [String: Any])?["hooks"] as? [Any] ?? [] }.compactMap { $0 as? [String: Any] }
    }

    private func containsOurs(_ root: [String: Any]) -> Bool {
        (root["hooks"] as? [String: Any] ?? [:]).values.contains { handlers($0).contains(where: isOurs) }
    }

    /// The events with our handlers taken out. A matcher group left with no handlers is dropped,
    /// and so is an event left with no groups; anything that is not shaped like a list of matcher
    /// groups is passed through untouched.
    private func withoutOurs(in hooks: [String: Any]) -> [String: Any] {
        var result = hooks
        for (event, value) in hooks {
            guard let groups = value as? [Any], handlers(groups).contains(where: isOurs) else { continue }
            let kept = groups.compactMap { group -> Any? in
                guard var dictionary = group as? [String: Any], let list = dictionary["hooks"] as? [Any], list.contains(where: isOurs) else { return group }
                let others = list.filter { !isOurs($0) }
                if others.isEmpty { return nil }
                dictionary["hooks"] = others
                return dictionary
            }
            result[event] = kept.isEmpty ? nil : kept
        }
        return result
    }

    /// The file as an object, or nil if it does not exist yet. A file that is not an object, or
    /// whose `hooks` or one of our events is not the shape Codex reads, is refused: adding to it
    /// would mean replacing something that is not understood.
    private func read(_ url: URL) throws -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        } catch {
            throw HooksFileError.unreadable(url, error.localizedDescription)
        }
        guard let root = object as? [String: Any] else { throw HooksFileError.notAnObject(url) }
        guard let value = root["hooks"] else { return root }
        guard let hooks = value as? [String: Any] else { throw HooksFileError.hooksNotAnObject(url) }
        for entry in CodexHooksInstaller.events {
            if let groups = hooks[entry.event], !(groups is [Any]) { throw HooksFileError.eventNotAList(url, entry.event) }
        }
        return root
    }

    private func backUp(_ url: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = "\(url.lastPathComponent).wingmirror-backup-\(formatter.string(from: now()))"
        var copy = url.deletingLastPathComponent().appendingPathComponent(stem)
        var suffix = 1
        while FileManager.default.fileExists(atPath: copy.path) {
            suffix += 1
            copy = url.deletingLastPathComponent().appendingPathComponent("\(stem)-\(suffix)")
        }
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func write(_ object: [String: Any], to url: URL) throws {
        let permissions = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
        var data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
        if let permissions { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path) }
    }

    private func bundledScript() throws -> Data {
        guard let source = HookResources.bundle.url(forResource: "codex-hook", withExtension: "sh", subdirectory: "Resources") else { throw HooksFileError.missingScript }
        return try Data(contentsOf: source)
    }

    /// Writes the script if the one in place is not this one.
    private func writeScript(_ script: Data) throws {
        if let installed = try? Data(contentsOf: scriptURL), installed == script, FileManager.default.isExecutableFile(atPath: scriptURL.path) { return }
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try script.write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }

    private func removeOurFiles() {
        try? FileManager.default.removeItem(at: scriptURL)
        try? FileManager.default.removeItem(at: stateURL)
    }
}
