import Foundation

/// Adds Wingmirror's hooks to Cursor's user-level `hooks.json`, and takes them out again.
///
/// Cursor runs the commands in that file for each event, with the event as JSON on standard
/// input, and reads what a command prints as its answer. One entry is added per event, each
/// running the same script with the bus path for that event. The script prints nothing for
/// any of them, which Cursor takes as no answer at all, so none can hold up or refuse anything.
///
/// The file belongs to the user and to any other tool that writes hooks there. Only entries
/// with the exact command Wingmirror generates are added, replaced or removed. Every other entry,
/// event and top-level key stays as it was, in the same order. Cursor refuses the whole file
/// if one event in it has a name it does not know, so only names that both the editor and its
/// command line tool accept are written.
///
/// A copy of the file is kept in the support directory before every change, never beside the
/// file. The file is rewritten as pretty-printed JSON with sorted keys, so its layout may
/// change while Wingmirror is connected; on disconnect, if nothing else in it has changed
/// since, the file is put back exactly as it was found.
///
/// `beforeShellExecution`, whose answer can refuse a command, is registered only with
/// `asksBeforeRisky`. Cursor runs it for every shell command, so the bus answers at once for
/// all but the ones that look destructive, and holds those for a tap on the panel.
public struct CursorInstaller {
    /// Cursor's user-level hooks file, normally ~/.cursor/hooks.json.
    public var hooksURL: URL
    /// Where the script, the copies and the record of what was added live.
    public var supportDirectory: URL
    public var now: () -> Date = { Date() }
    /// Also hand shell commands to the bus before they run, which asks on the panel before one
    /// that looks destructive and leaves everything else to Cursor.
    public var asksBeforeRisky = false

    public init(hooksURL: URL, supportDirectory: URL) {
        self.hooksURL = hooksURL
        self.supportDirectory = supportDirectory
    }

    /// `WINGMIRROR_CURSOR_HOOKS` names another file to work on, so a trial run never touches
    /// the real one.
    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> CursorInstaller {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let file = environment["WINGMIRROR_CURSOR_HOOKS"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".cursor/hooks.json")
        return CursorInstaller(hooksURL: file, supportDirectory: home.appendingPathComponent("Library/Application Support/Wingmirror/hooks"))
    }

    public enum HooksFileError: Error, CustomStringConvertible {
        case noCursor(URL)
        case unreadable(URL, String)
        case notAnObject(URL)
        case hooksNotAnObject(URL)
        case eventNotAList(URL, String)
        case missingScript

        public var description: String {
            switch self {
            case .noCursor(let url): return "\(url.path) does not exist; Cursor does not seem to be set up on this Mac"
            case .unreadable(let url, let reason): return "could not read \(url.path): \(reason); nothing was changed"
            case .notAnObject(let url): return "\(url.path) does not hold a JSON object; nothing was changed"
            case .hooksNotAnObject(let url): return "the hooks setting in \(url.path) is not an object of events; nothing was changed"
            case .eventNotAList(let url, let event): return "the \(event) setting in \(url.path) is not a list of hooks; nothing was changed"
            case .missingScript: return "the Cursor hook script is missing from the build"
            }
        }
    }

    // MARK: what gets written

    /// Event and bus path. Every one of these only reports.
    ///
    /// `preToolUse` is a step whose answer Cursor would act on, and it is here all the same:
    /// a command that prints nothing and ends with status 0 gives no answer, and the tool goes
    /// ahead as if no hook were there. Status 2 is the only one that refuses, and a script that
    /// has gone missing ends the shell with 127.
    static let events: [(event: String, path: String)] = [
        ("sessionStart", "session-start"),
        ("sessionEnd", "session-end"),
        ("beforeSubmitPrompt", "prompt"),
        ("stop", "stop"),
        ("preToolUse", "tool-start"),
        ("postToolUse", "tool-done"),
        ("postToolUseFailure", "tool-done"),
    ]

    /// The one whose answer is read, written only when the owner asked for it.
    static let permission: (event: String, path: String) = ("beforeShellExecution", "permission")

    /// Seconds Cursor gives each hook. The script gives up after one.
    static let timeout = 5
    /// Seconds Cursor gives the permission hook: the time a person may take to answer. The
    /// script gives up a little sooner, and Cursor then goes on by its own rules.
    static let permissionTimeout = 300

    static let scriptName = "cursor-hook.sh"
    var scriptURL: URL { supportDirectory.appendingPathComponent(CursorInstaller.scriptName) }
    var stateURL: URL { supportDirectory.appendingPathComponent("cursor-hooks-state.json") }

    /// The command for one bus path. The script's path is inside single quotes because the
    /// support directory contains a space; a single quote in the path closes the quotes, is
    /// written escaped, and opens them again.
    func command(for path: String) -> String {
        "/bin/sh '" + scriptURL.path.replacingOccurrences(of: "'", with: "'\\''") + "' " + path
    }

    /// The entries this build writes, in order: event, and the entry as Cursor reads it.
    func entries() -> [(event: String, entry: [String: Any])] {
        var list = CursorInstaller.events.map { ($0.event, ["command": command(for: $0.path), "timeout": CursorInstaller.timeout] as [String: Any]) }
        if asksBeforeRisky {
            list.append((CursorInstaller.permission.event, ["command": command(for: CursorInstaller.permission.path), "timeout": CursorInstaller.permissionTimeout]))
        }
        return list
    }

    /// Whether Cursor has a folder to add to.
    public var cursorPresent: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: hooksURL.deletingLastPathComponent().path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The file as it should be with this build's entries in it: whatever of ours is there is
    /// taken out first, under any event, so an older or partial set is replaced and never
    /// added to. Ours go after anyone else's. `added` are the events an earlier install put
    /// in the file: one of those left empty, as when the permission hook is switched off
    /// again, goes with its entry.
    private func merged(into existing: [String: Any]?, added: Set<String>) -> [String: Any] {
        var root = existing ?? [:]
        // Cursor does not load a file without a version.
        if root["version"] == nil { root["version"] = 1 }
        var hooks = withoutOurs(in: root["hooks"] as? [String: Any] ?? [:], dropping: added)
        for item in entries() {
            hooks[item.event] = (hooks[item.event] as? [Any] ?? []) + [item.entry]
        }
        root["hooks"] = hooks
        return root
    }

    // MARK: install

    /// Returns the copy kept of the file as it was, or nil if there was no file or nothing in
    /// it needed changing.
    @discardableResult
    public func install() throws -> URL? {
        guard cursorPresent else { throw HooksFileError.noCursor(hooksURL.deletingLastPathComponent()) }
        let target = hooksURL.resolvingSymlinksInPath()
        // Everything that can refuse does so here, before anything is written anywhere.
        let existing = try read(target)
        let script = try bundledScript()
        // What an earlier install recorded still stands when its entries are being replaced.
        let previous = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))) as? [String: Any]) ?? [:]
        let ours = existing.map(containsOurs) ?? false
        let addedBefore = ours ? previous["added_events"] as? [String] ?? [] : []
        let root = merged(into: existing, added: Set(addedBefore))

        try writeScript(script)
        if let existing, isCurrent(existing) { return nil }

        let backup = try existing.map { _ in try backUp(target) }
        // Kept for uninstall, which takes away again only what was added here.
        let before = existing?["hooks"] as? [String: Any] ?? [:]
        let written = entries().map(\.event)
        let addedNow = Set(addedBefore + written.filter { before[$0] == nil }).intersection(written)
        var state: [String: Any] = [
            "created_file": existing == nil || (ours && previous["created_file"] as? Bool == true),
            "added_hooks_key": existing?["hooks"] == nil || (ours && previous["added_hooks_key"] as? Bool == true),
            "added_version": existing?["version"] == nil || (ours && previous["added_version"] as? Bool == true),
            "added_events": addedNow.sorted(),
            "installed_at": ISO8601DateFormatter().string(from: now()),
        ]
        // The file as it was before any of ours went in, for putting it back exactly.
        if ours { state["original"] = previous["original"] } else if let backup { state["original"] = backup.lastPathComponent }
        try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]).write(to: stateURL, options: .atomic)
        try write(root, to: target)
        return backup
    }

    // MARK: uninstall

    /// Returns the copy kept of the file as it was, or nil if there was nothing of ours in it.
    @discardableResult
    public func uninstall() throws -> URL? {
        let target = hooksURL.resolvingSymlinksInPath()
        guard var root = try read(target), containsOurs(root) else {
            removeOurFiles()
            return nil
        }
        let backup = try backUp(target)
        let state = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))) as? [String: Any]) ?? [:]

        let hooks = withoutOurs(in: root["hooks"] as? [String: Any] ?? [:], dropping: Set(state["added_events"] as? [String] ?? []))
        root["hooks"] = hooks.isEmpty && state["added_hooks_key"] as? Bool == true ? nil : hooks
        // The file with the version taken out too, if that was added here.
        var bare = root
        if state["added_version"] as? Bool == true, (root["version"] as? NSNumber)?.intValue == 1 { bare["version"] = nil }

        let original = (state["original"] as? String).flatMap { try? Data(contentsOf: supportDirectory.appendingPathComponent($0)) }
        if bare.isEmpty, state["created_file"] as? Bool == true {
            // The file was made by the install and holds nothing else.
            try FileManager.default.removeItem(at: target)
        } else if let original, let was = (try? JSONSerialization.jsonObject(with: original)) as? [String: Any], NSDictionary(dictionary: was).isEqual(to: bare) {
            // Nothing but ours has changed since the install: the file goes back as it was found.
            try write(original, to: target)
        } else {
            // Someone else's hooks are in it now, so the version stays: Cursor needs it to load them.
            try write(bare.isEmpty ? bare : root, to: target)
        }
        removeOurFiles()
        return backup
    }

    // MARK: refresh

    /// Brings the installed script up to date with the one in this build. Only the script file
    /// is written, and only if our hooks are installed; hooks.json is read and never changed.
    public func refreshScript() {
        guard let root = try? read(hooksURL.resolvingSymlinksInPath()), containsOurs(root), let script = try? bundledScript() else { return }
        try? writeScript(script)
    }

    // MARK: status

    /// `installed` is true when any hook of ours is in the file. `current` is true when ours
    /// are exactly what this build writes: every event has its one entry, with this script's
    /// path and the right time limit, and nothing of ours is anywhere else. So entries left by
    /// another version, a set with one missing, and the permission hook being there or not
    /// against the owner's choice all count as out of date. Where other tools' entries sit
    /// makes no difference.
    public func status() -> (installed: Bool, current: Bool) {
        guard let root = try? read(hooksURL.resolvingSymlinksInPath()), containsOurs(root) else { return (false, false) }
        return (true, isCurrent(root))
    }

    // MARK: helpers

    /// Match the whole command, including the installation directory and a known argument.
    /// An earlier install may have included permission even when it is now switched off.
    private func isOurs(_ entry: Any) -> Bool {
        guard let supplied = (entry as? [String: Any])?["command"] as? String else { return false }
        return supplied == command(for: Self.permission.path) || Self.events.contains { supplied == command(for: $0.path) }
    }

    private func isCurrent(_ root: [String: Any]) -> Bool {
        guard root["version"] != nil else { return false }
        let hooks = root["hooks"] as? [String: Any] ?? [:]
        let wanted = Dictionary(uniqueKeysWithValues: entries().map { ($0.event, $0.entry) })
        for (event, entry) in wanted {
            let mine = (hooks[event] as? [Any] ?? []).filter(isOurs)
            guard mine.count == 1, let found = mine.first as? [String: Any], NSDictionary(dictionary: found).isEqual(to: entry) else { return false }
        }
        return !hooks.contains { event, value in wanted[event] == nil && (value as? [Any])?.contains(where: isOurs) == true }
    }

    private func containsOurs(_ root: [String: Any]) -> Bool {
        (root["hooks"] as? [String: Any] ?? [:]).values.contains { ($0 as? [Any])?.contains(where: isOurs) == true }
    }

    /// The events with our entries taken out. An event left with no entries is dropped only if
    /// it is one of `dropping`, the events that were not in the file before ours went in;
    /// anything that is not a list is passed through untouched.
    private func withoutOurs(in hooks: [String: Any], dropping: Set<String>) -> [String: Any] {
        var result = hooks
        for (event, value) in hooks {
            guard let list = value as? [Any] else { continue }
            let others = list.filter { !isOurs($0) }
            if others.isEmpty, dropping.contains(event) { result[event] = nil } else if others.count != list.count { result[event] = others }
        }
        return result
    }

    /// The file as an object, or nil if it does not exist yet. A file that is not an object, or
    /// whose `hooks` or one of our events is not the shape Cursor reads, is refused: adding to
    /// it would mean replacing something that is not understood.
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
        for event in CursorInstaller.events.map(\.event) + [CursorInstaller.permission.event] {
            if let list = hooks[event], !(list is [Any]) { throw HooksFileError.eventNotAList(url, event) }
        }
        return root
    }

    /// Copies go to the support directory, so nothing but the one file is ever written in
    /// Cursor's own folder.
    private func backUp(_ url: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = "cursor-\(url.lastPathComponent).wingmirror-backup-\(formatter.string(from: now()))"
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        var copy = supportDirectory.appendingPathComponent(stem)
        var suffix = 1
        while FileManager.default.fileExists(atPath: copy.path) {
            suffix += 1
            copy = supportDirectory.appendingPathComponent("\(stem)-\(suffix)")
        }
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func write(_ object: [String: Any], to url: URL) throws {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try write(data, to: url)
    }

    private func write(_ data: Data, to url: URL) throws {
        let permissions = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
        try data.write(to: url, options: .atomic)
        if let permissions { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path) }
    }

    private func bundledScript() throws -> Data {
        guard let source = HookResources.bundle.url(forResource: "cursor-hook", withExtension: "sh", subdirectory: "Resources") else { throw HooksFileError.missingScript }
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
