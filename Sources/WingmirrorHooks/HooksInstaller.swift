import Foundation

public enum HooksError: Error, CustomStringConvertible {
    case notAnObject(URL)
    case unreadable(URL, String)
    case missingScript

    public var description: String {
        switch self {
        case .notAnObject(let url): return "\(url.path) does not hold a JSON object; nothing was changed"
        case .unreadable(let url, let reason): return "could not read \(url.path): \(reason); nothing was changed"
        case .missingScript: return "the status line script is missing from the build"
        }
    }
}

/// Adds Wingmirror's status line and hooks to Claude Code's settings, and takes them out again.
/// The settings file is backed up before every change and only Wingmirror's own entries are touched.
///
/// The status line script and the saved state are one per Mac, whatever port the bus is on, so the
/// hooks are treated the same way: a hook pointing at the bus on any port is Wingmirror's. Installing
/// replaces them with this port's set and uninstalling removes them all, so a run on a spare port
/// can never leave a second set behind or take the status line away from hooks that stay.
public struct HooksInstaller {
    /// Claude Code's user settings, normally ~/.claude/settings.json.
    public var settingsURL: URL
    /// Where the status line script and the record of what was replaced live.
    public var supportDirectory: URL
    public var port: UInt16
    public var now: () -> Date = { Date() }

    public init(settingsURL: URL, supportDirectory: URL, port: UInt16 = 7317) {
        self.settingsURL = settingsURL
        self.supportDirectory = supportDirectory
        self.port = port
    }

    public static func standard(port: UInt16 = 7317) -> HooksInstaller {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return HooksInstaller(settingsURL: home.appendingPathComponent(".claude/settings.json"),
                              supportDirectory: home.appendingPathComponent("Library/Application Support/Wingmirror/hooks"),
                              port: port)
    }

    public struct Report {
        public var backup: URL?
        public var changes: [String] = []
    }

    public struct Status {
        public var statusLineInstalled: Bool
        public var hookEvents: [String]
        /// The events this version listens for that the connection does not send as it should:
        /// those with no hook for this port, and those in `outdatedEvents`.
        public var missingEvents: [String]
        /// The events whose hook is there but was written by an older version with a shorter
        /// timeout than this one writes. They are among `missingEvents`, so a connection with
        /// one is offered the same update as a connection that lacks a hook.
        public var outdatedEvents: [String] = []
        /// How long Claude Code waits for the answer to a permission request, in seconds, as the
        /// connection on this Mac stands: the hook's `timeout`, Claude Code's own default when
        /// the hook names none, and nil when there is no such hook for this port.
        public var permissionTimeout: Int?
        public var previousStatusLineCommand: String?
        public var installedForClaudeVersion: String?

        /// Why a connection with something missing is worth updating, in a sentence or two for
        /// the owner: what this version does that the connection as it stands keeps it from.
        public var updateReason: String {
            let absent = missingEvents.filter { !outdatedEvents.contains($0) }
            let longer = "keep a request on the panel for up to \(HooksInstaller.permissionTimeout / 3600) hours, where the connection on this Mac lets Claude Code wait \((permissionTimeout ?? HooksInstaller.defaultTimeout) / 60) minutes for an answer"
            if absent.isEmpty, !outdatedEvents.isEmpty {
                return "This version of Wingmirror can \(longer). Updating changes one figure in ~/.claude/settings.json."
            }
            let hooks = absent.count == 1 ? "one more hook" : "\(absent.count) more hooks"
            if outdatedEvents.isEmpty {
                return "This version of Wingmirror listens for more than the connection on this Mac sends, which needs \(hooks) in ~/.claude/settings.json."
            }
            return "This version of Wingmirror listens for more than the connection on this Mac sends, and can \(longer). Updating adds \(hooks) to ~/.claude/settings.json and changes one figure there."
        }
    }

    // MARK: what gets written

    /// How long Claude Code is told to wait for the answer to a permission request: twelve hours.
    /// The bus holds a request for just under this (`BusConfig.hold`), and for that long it
    /// can be answered from the panel, so the figure is how long the owner can be away from the
    /// desk and still come back to a card with Approve on it: a working day, or a night. Claude
    /// Code's reference names no largest timeout (read 3 Dec 2026), and a request held for 774 s was
    /// answered from the bus on 2.1.335. The session's own prompt is on the screen all the
    /// while and the first answer wins, so a long wait keeps nobody from the keyboard.
    public static let permissionTimeout = 12 * 3600
    /// What Claude Code waits when a hook names no timeout, and what earlier versions wrote.
    public static let defaultTimeout = 600

    /// Event, bus path, and the hook timeout in seconds (nil leaves Claude Code's default).
    static let events: [(event: String, path: String, timeout: Int?)] = [
        ("Notification", "notification", 5),
        ("PermissionRequest", "permission", permissionTimeout),
        // Tells the panel what a session is doing while it does it. The reply is always empty,
        // so it never decides anything about the tool.
        // Claude Code waits for this one before every tool, so it is given a second and no more:
        // a panel that has stopped answering must not hold the sessions up.
        ("PreToolUse", "tool-start", 1),
        ("PostToolUse", "tool-done", 5),
        ("PostToolUseFailure", "tool-done", 5),
        // Fires once every tool called together has been dealt with, refused ones included, and
        // a refusal sends nothing else: this is how the panel learns a prompt has been answered.
        ("PostToolBatch", "batch-done", 5),
        // A helper has finished, so nothing of its is waiting any longer.
        ("SubagentStop", "helper-done", 5),
        ("Stop", "turn", 5),
        ("UserPromptSubmit", "turn", 5),
        ("SessionEnd", "session-end", nil),
    ]

    var base: String { "http://127.0.0.1:\(port)" }
    var hookPrefix: String { "\(base)/hooks/claude/" }
    var allowedPattern: String { "\(base)/*" }
    var scriptURL: URL { supportDirectory.appendingPathComponent("claude-statusline.sh") }
    var previousCommandURL: URL { supportDirectory.appendingPathComponent("previous-statusline-command") }
    var stateURL: URL { supportDirectory.appendingPathComponent("state.json") }
    /// The path is quoted because the support directory contains a space.
    var statusLineCommand: String { "\"\(scriptURL.path)\"" }

    // MARK: install

    public func install(claudeVersion: String? = nil) throws -> Report {
        let target = settingsURL.resolvingSymlinksInPath()
        var settings = try read(target)
        var report = Report(backup: try backup(target))
        try writeScript()

        // Status line: wrap whatever was there, once.
        let existing = settings["statusLine"] as? [String: Any]
        var state = (try? readObject(stateURL)) ?? [:]
        if existing?["command"] as? String != statusLineCommand {
            state["previous_status_line"] = existing ?? NSNull()
            if let previous = existing?["command"] as? String, (existing?["type"] as? String ?? "command") == "command" {
                try previous.write(to: previousCommandURL, atomically: true, encoding: .utf8)
                report.changes.append("status line now forwards to the bus, then runs the previous command")
            } else {
                try? FileManager.default.removeItem(at: previousCommandURL)
                report.changes.append("status line forwards to the bus")
            }
            var statusLine = existing ?? [:]
            statusLine["type"] = "command"
            statusLine["command"] = statusLineCommand
            // The refresh doubles as the heartbeat; keep a faster one if the user already had it.
            let current = (existing?["refreshInterval"] as? NSNumber)?.intValue
            statusLine["refreshInterval"] = min(current ?? 10, 10)
            settings["statusLine"] = statusLine
        }

        // Hooks: replace our own entries, whichever port they name, and leave everyone else's alone.
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for entry in HooksInstaller.events {
            var groups = withoutOurs(hooks[entry.event])
            var hook: [String: Any] = ["type": "http", "url": hookPrefix + entry.path]
            if let timeout = entry.timeout { hook["timeout"] = timeout }
            groups.append(["hooks": [hook]])
            hooks[entry.event] = groups
        }
        settings["hooks"] = hooks
        report.changes.append("hooks for \(HooksInstaller.events.map(\.event).joined(separator: ", "))")

        // An allowlist, if one is in force, has to let the bus through.
        if var allowed = settings["allowedHttpHookUrls"] as? [Any] {
            // A pattern an earlier install added for another port goes with that port's hooks.
            var added = addedPatterns(state)
            let stale = added.filter { $0 != allowedPattern }
            if !stale.isEmpty {
                allowed.removeAll { stale.contains($0 as? String ?? "") }
                added.removeAll { stale.contains($0) }
                report.changes.append("removed \(stale.joined(separator: ", ")) from allowedHttpHookUrls")
            }
            if !allowed.contains(where: { $0 as? String == allowedPattern }) {
                allowed.append(allowedPattern)
                added.append(allowedPattern)
                report.changes.append("added \(allowedPattern) to allowedHttpHookUrls")
            }
            settings["allowedHttpHookUrls"] = allowed
            state["added_allowed_urls"] = added
            state["added_allowed_url"] = nil
        }

        state["installed_at"] = ISO8601DateFormatter().string(from: now())
        state["claude_version"] = claudeVersion ?? NSNull()
        try write(state, to: stateURL)
        try write(settings, to: target)
        return report
    }

    // MARK: uninstall

    public func uninstall() throws -> Report {
        let target = settingsURL.resolvingSymlinksInPath()
        var settings = try read(target)
        var report = Report(backup: try backup(target))
        let state = (try? readObject(stateURL)) ?? [:]

        if (settings["statusLine"] as? [String: Any])?["command"] as? String == statusLineCommand {
            if let previous = state["previous_status_line"] as? [String: Any] {
                settings["statusLine"] = previous
                report.changes.append("status line restored")
            } else {
                settings["statusLine"] = nil
                report.changes.append("status line removed")
            }
        }

        if var hooks = settings["hooks"] as? [String: Any] {
            var removed = 0
            for (event, value) in hooks where containsOurs(value) {
                let groups = withoutOurs(value)
                hooks[event] = groups.isEmpty ? nil : groups
                removed += 1
            }
            settings["hooks"] = hooks.isEmpty ? nil : hooks
            if removed > 0 { report.changes.append("hooks removed from \(removed) events") }
        }

        let added = addedPatterns(state)
        if !added.isEmpty, var allowed = settings["allowedHttpHookUrls"] as? [Any] {
            allowed.removeAll { added.contains($0 as? String ?? "") }
            settings["allowedHttpHookUrls"] = allowed
            report.changes.append("removed \(added.joined(separator: ", ")) from allowedHttpHookUrls")
        }

        try write(settings, to: target)
        try? FileManager.default.removeItem(at: stateURL)
        try? FileManager.default.removeItem(at: previousCommandURL)
        return report
    }

    // MARK: refresh

    /// Brings the installed status line script up to date with the one in this build, for a Mac
    /// that was connected by an earlier version. Only the script file is written, and only if the
    /// status line is installed and the script differs; the settings file is read and never
    /// changed. Returns whether the script was replaced.
    @discardableResult
    public func refreshScripts() throws -> Bool {
        guard let settings = try? read(settingsURL.resolvingSymlinksInPath()),
              (settings["statusLine"] as? [String: Any])?["command"] as? String == statusLineCommand else { return false }
        if let installed = try? Data(contentsOf: scriptURL), installed == (try bundledScript()) { return false }
        try writeScript()
        return true
    }

    // MARK: status

    public func status() throws -> Status {
        let settings = try read(settingsURL.resolvingSymlinksInPath())
        let hooks = settings["hooks"] as? [String: Any] ?? [:]
        // Only hooks for this port count: ones left pointing at another port reach a different bus.
        func ours(_ event: String) -> [[String: Any]] {
            (hooks[event] as? [Any] ?? []).flatMap { group in ((group as? [String: Any])?["hooks"] as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
                .filter { ($0["url"] as? String)?.hasPrefix(hookPrefix) == true }
        }
        let present = HooksInstaller.events.map(\.event).filter { !ours($0).isEmpty }
        // The permission hook as an older version wrote it gives Claude Code ten minutes to wait,
        // and the bus can hold a request no longer than the connection lets it.
        let waits = ours("PermissionRequest").map { ($0["timeout"] as? NSNumber)?.intValue ?? HooksInstaller.defaultTimeout }.min()
        let outdated = waits.map { $0 < HooksInstaller.permissionTimeout } == true ? ["PermissionRequest"] : []
        let state = (try? readObject(stateURL)) ?? [:]
        return Status(
            statusLineInstalled: (settings["statusLine"] as? [String: Any])?["command"] as? String == statusLineCommand,
            hookEvents: present,
            missingEvents: HooksInstaller.events.map(\.event).filter { !present.contains($0) || outdated.contains($0) },
            outdatedEvents: outdated,
            permissionTimeout: waits,
            previousStatusLineCommand: (state["previous_status_line"] as? [String: Any])?["command"] as? String,
            installedForClaudeVersion: state["claude_version"] as? String)
    }

    // MARK: helpers

    /// Whether a hook posts to the bus's Claude Code endpoints, on this port or any other.
    private func isOurs(_ hook: Any) -> Bool {
        guard let url = (hook as? [String: Any])?["url"] as? String, url.hasPrefix("http://127.0.0.1:") else { return false }
        let afterHost = url.dropFirst("http://127.0.0.1:".count)
        let port = afterHost.prefix { $0.isASCII && $0.isNumber }
        return !port.isEmpty && afterHost.dropFirst(port.count).hasPrefix("/hooks/claude/")
    }

    /// The allowlist patterns that installs added, as recorded in the saved state. State written
    /// before the patterns were listed holds only a flag, which stood for this port's pattern.
    private func addedPatterns(_ state: [String: Any]) -> [String] {
        if let patterns = state["added_allowed_urls"] as? [String] { return patterns }
        return state["added_allowed_url"] as? Bool == true ? [allowedPattern] : []
    }

    private func containsOurs(_ value: Any?) -> Bool {
        (value as? [Any] ?? []).contains { group in ((group as? [String: Any])?["hooks"] as? [Any] ?? []).contains(where: isOurs) }
    }

    /// The matcher groups for one event with our hooks taken out. A group left with no hooks is dropped;
    /// anything that is not shaped like a matcher group is passed through untouched.
    private func withoutOurs(_ value: Any?) -> [Any] {
        (value as? [Any] ?? []).compactMap { group -> Any? in
            guard var dictionary = group as? [String: Any], let list = dictionary["hooks"] as? [Any], list.contains(where: isOurs) else { return group }
            let kept = list.filter { !isOurs($0) }
            if kept.isEmpty { return nil }
            dictionary["hooks"] = kept
            return dictionary
        }
    }

    private func readObject(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw HooksError.notAnObject(url) }
        return object
    }

    /// A settings file that does not exist yet reads as empty.
    private func read(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        do {
            return try readObject(url)
        } catch let error as HooksError {
            throw error
        } catch {
            throw HooksError.unreadable(url, error.localizedDescription)
        }
    }

    private func backup(_ url: URL) throws -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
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
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let permissions = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
        var data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
        if let permissions { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path) }
    }

    private func bundledScript() throws -> Data {
        guard let source = HookResources.bundle.url(forResource: "claude-statusline", withExtension: "sh", subdirectory: "Resources") else { throw HooksError.missingScript }
        return try Data(contentsOf: source)
    }

    private func writeScript() throws {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try bundledScript().write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }
}
