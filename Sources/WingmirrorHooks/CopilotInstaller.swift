import Foundation

/// Connects GitHub Copilot by writing one hooks file of Wingmirror's own, and takes it away again.
///
/// Copilot loads every `*.json` file in its user-level hooks folder and runs the commands in it
/// for each event, with the event as JSON on standard input. So nothing of anyone else's has to
/// be edited: the connection is the file `wingmirror.json` in that folder, and disconnecting
/// deletes it. The folder is made if Copilot has not made it yet, and removed again on
/// disconnect if it was made here and holds nothing else.
///
/// Every hook only reports, unless the owner asks for more. None is registered for `preToolUse`,
/// where a command that fails refuses the tool call. `permissionRequest`, whose answer decides a
/// request, is registered only with `asksBeforeRisky`: Copilot puts every request through it
/// before its own rules, so the bus answers at once for all but the commands that look
/// destructive, and holds those for a tap on the panel.
///
/// The file is Wingmirror's, so one that differs from what this build writes, whether left by
/// another version or edited by hand, is out of date and is replaced on an update. A copy of
/// what was replaced is kept in the support directory, never beside the file: Copilot would
/// load a second `.json` there as hooks.
public struct CopilotInstaller {
    /// Wingmirror's hooks file, normally ~/.copilot/hooks/wingmirror.json.
    public var hooksURL: URL
    /// Where the script and the record of what was made live.
    public var supportDirectory: URL
    public var now: () -> Date = { Date() }
    /// Also hand Copilot's permission requests to the bus, which asks on the panel before a
    /// command that looks destructive and lets everything else through to Copilot's own rules.
    public var asksBeforeRisky = false

    public init(hooksURL: URL, supportDirectory: URL) {
        self.hooksURL = hooksURL
        self.supportDirectory = supportDirectory
    }

    /// Copilot keeps its files in ~/.copilot, or in the folder `COPILOT_HOME` names. An app
    /// opened from the Finder does not see a variable exported in a shell, so a home moved that
    /// way is found only when the variable is set for the app as well.
    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> CopilotInstaller {
        let user = FileManager.default.homeDirectoryForCurrentUser
        let home = environment["COPILOT_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) } ?? user.appendingPathComponent(".copilot")
        return CopilotInstaller(hooksURL: home.appendingPathComponent("hooks/wingmirror.json"),
                                supportDirectory: user.appendingPathComponent("Library/Application Support/Wingmirror/hooks"))
    }

    public enum HooksFileError: Error, CustomStringConvertible {
        case noCopilot(URL)
        case missingScript

        public var description: String {
            switch self {
            case .noCopilot(let url): return "\(url.path) does not exist; GitHub Copilot does not seem to be set up on this Mac"
            case .missingScript: return "the GitHub Copilot hook script is missing from the build"
            }
        }
    }

    // MARK: what gets written

    /// Event, bus path, and the notification types the hook is limited to.
    ///
    /// Copilot chooses the shape of what it sends by how the event's name is written. Under
    /// these names it sends `session_id`, `hook_event_name`, `tool_name` and `tool_input`, which
    /// is what the bus already reads from Claude Code. `notification` has the one name and the
    /// one shape; the bus reads its `sessionId`.
    static let events: [(event: String, path: String, matcher: String?)] = [
        ("SessionStart", "session-start", nil),
        ("SessionEnd", "session-end", nil),
        ("UserPromptSubmit", "turn", nil),
        ("Stop", "turn", nil),
        ("PostToolUse", "tool-done", nil),
        ("PostToolUseFailure", "tool-done", nil),
        ("SubagentStop", "helper-done", nil),
        // The two that mean the session is waiting for its owner. The others say that a shell
        // or a helper in the background has finished, which is not the session's own state.
        ("notification", "notification", "permission_prompt|elicitation_dialog"),
    ]

    /// Seconds Copilot gives each hook. The script gives up after one.
    static let timeout = 5
    /// Seconds Copilot gives the permission hook: the time a person may take to answer. The
    /// script gives up a little sooner, and Copilot then asks in its own way.
    static let permissionTimeout = 300

    static let scriptName = "copilot-hook.sh"
    var scriptURL: URL { supportDirectory.appendingPathComponent(CopilotInstaller.scriptName) }
    var stateURL: URL { supportDirectory.appendingPathComponent("copilot-hooks-state.json") }
    var folderURL: URL { hooksURL.deletingLastPathComponent() }

    /// The command for one bus path. The script's path is inside single quotes because the
    /// support directory contains a space; a single quote in the path closes the quotes, is
    /// written escaped, and opens them again.
    func command(for path: String) -> String {
        "/bin/sh '" + scriptURL.path.replacingOccurrences(of: "'", with: "'\\''") + "' " + path
    }

    /// The whole file, as Copilot's hooks reference lays it out.
    func contents() -> [String: Any] {
        var hooks: [String: Any] = [:]
        for entry in CopilotInstaller.events {
            var hook: [String: Any] = ["type": "command", "bash": command(for: entry.path), "timeoutSec": CopilotInstaller.timeout]
            if let matcher = entry.matcher { hook["matcher"] = matcher }
            hooks[entry.event] = [hook]
        }
        if asksBeforeRisky {
            hooks["permissionRequest"] = [["type": "command", "bash": command(for: "permission"), "timeoutSec": CopilotInstaller.permissionTimeout] as [String: Any]]
        }
        return ["version": 1, "hooks": hooks]
    }

    /// Whether Copilot has a folder of its own on this Mac.
    public var copilotPresent: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folderURL.deletingLastPathComponent().path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    // MARK: install

    /// Returns the copy kept of a file that was replaced, or nil if there was no file or it was
    /// already as this build writes it.
    @discardableResult
    public func install() throws -> URL? {
        guard copilotPresent else { throw HooksFileError.noCopilot(folderURL.deletingLastPathComponent()) }
        let script = try bundledScript()
        try writeScript(script)

        let existing = try? Data(contentsOf: hooksURL)
        if let existing, isCurrent(existing) { return nil }
        let backup = try existing.map { _ in try backUp() }

        let folderWasThere = FileManager.default.fileExists(atPath: folderURL.path)
        // Kept for uninstall, which takes the folder away again only if it was made here.
        let previous = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))) as? [String: Any]) ?? [:]
        let state: [String: Any] = [
            "created_folder": !folderWasThere || (existing != nil && previous["created_folder"] as? Bool == true),
            "installed_at": ISO8601DateFormatter().string(from: now()),
        ]
        try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]).write(to: stateURL, options: .atomic)

        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        var data = try JSONSerialization.data(withJSONObject: contents(), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: hooksURL, options: .atomic)
        return backup
    }

    // MARK: uninstall

    /// Removes the file, and the folder if it was made here and is now empty. Returns whether
    /// there was a file to remove.
    @discardableResult
    public func uninstall() throws -> Bool {
        let state = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))) as? [String: Any]) ?? [:]
        let installed = FileManager.default.fileExists(atPath: hooksURL.path)
        if installed { try FileManager.default.removeItem(at: hooksURL) }
        if state["created_folder"] as? Bool == true, (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folderURL)
        }
        try? FileManager.default.removeItem(at: scriptURL)
        try? FileManager.default.removeItem(at: stateURL)
        return installed
    }

    // MARK: refresh

    /// Brings the installed script up to date with the one in this build. Only the script file
    /// is written, and only if the hooks file is in place; the hooks file is never changed.
    public func refreshScript() {
        guard FileManager.default.fileExists(atPath: hooksURL.path), let script = try? bundledScript() else { return }
        try? writeScript(script)
    }

    // MARK: status

    /// `installed` is true when the file is there. `current` is true when it holds exactly what
    /// this build writes, so one from another version, one edited by hand and one that is no
    /// longer JSON all count as out of date.
    public func status() -> (installed: Bool, current: Bool) {
        guard let data = try? Data(contentsOf: hooksURL) else { return (FileManager.default.fileExists(atPath: hooksURL.path), false) }
        return (true, isCurrent(data))
    }

    // MARK: helpers

    private func isCurrent(_ data: Data) -> Bool {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return NSDictionary(dictionary: object).isEqual(to: contents())
    }

    private func backUp() throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = "\(hooksURL.lastPathComponent).wingmirror-backup-\(formatter.string(from: now()))"
        var copy = supportDirectory.appendingPathComponent(stem)
        var suffix = 1
        while FileManager.default.fileExists(atPath: copy.path) {
            suffix += 1
            copy = supportDirectory.appendingPathComponent("\(stem)-\(suffix)")
        }
        try FileManager.default.copyItem(at: hooksURL, to: copy)
        return copy
    }

    private func bundledScript() throws -> Data {
        guard let source = HookResources.bundle.url(forResource: "copilot-hook", withExtension: "sh", subdirectory: "Resources") else { throw HooksFileError.missingScript }
        return try Data(contentsOf: source)
    }

    /// Writes the script if the one in place is not this one.
    private func writeScript(_ script: Data) throws {
        if let installed = try? Data(contentsOf: scriptURL), installed == script, FileManager.default.isExecutableFile(atPath: scriptURL.path) { return }
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try script.write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }
}
