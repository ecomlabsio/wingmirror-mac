import Foundation
import WingmirrorBus

/// The owner's own actions for the action grid: shortcuts, scripts and the like, defined in a
/// file on this Mac. Nothing on the panel, and no agent, can add to them or change what one does.
///
/// Custom actions live in `actions.json` in the app's support folder. Optional assistant
/// shortcuts are fixed app or website destinations chosen in the Mac menu.
///
///     {
///       "actions": [
///         { "id": "downloads", "label": "Downloads", "icon": "folder", "open": "~/Downloads" },
///         { "id": "deploy", "label": "Deploy", "icon": "rocket", "colour": "accent", "confirm": true,
///           "shell": "cd ~/Sites/shop && ./deploy.sh", "timeout": 900 }
///       ]
///     }
///
/// - `id`: lower-case letters, digits and hyphens, up to 40 characters, unique in the file.
/// - `label`: what the button says, up to 24 characters.
/// - `icon` (optional): one of the names the grid widget draws; any other shows the label's first letter.
/// - `colour` (optional): `accent` or `plain`. Plain unless given.
/// - `confirm` (optional): true asks for a second tap before running. False unless given.
/// - `timeout` (optional): seconds before a run is stopped, 1 to 3600. Ten minutes unless given.
/// - Exactly one of:
///   - `shell`: a command line, run by `/bin/zsh -lc` in the home folder;
///   - `open`: a web address or the path of a file, folder or app, handed to `/usr/bin/open`;
///   - `shortcut`: the name of a shortcut in the Shortcuts app, run with `/usr/bin/shortcuts run`.
///
/// Other keys at the top level are ignored, so the file can carry notes; an unknown key inside an
/// action is an error, because a misspelt `confirm` must not quietly become a button that runs
/// on one tap. A file with anything wrong in it changes nothing: the last good set stays, and
/// the grid says what the problem is.
///
/// Shell commands run with the owner's full rights and are only read from the file.
/// The panel sends an id and nothing else, and what is published for the grid is the
/// buttons (ids, labels, icons), never what they run.
/// Mutable state is confined to the owner-actions queue. Public entry points enqueue or
/// synchronise before accessing it, including callbacks from Process and FileHandle.
final class OwnerActions: @unchecked Sendable {
    enum Kind: String, CaseIterable { case shell, open, shortcut }

    struct Action {
        let id: String
        let label: String
        let icon: String?
        let accent: Bool
        let confirm: Bool
        let kind: Kind
        let value: String
        let limit: TimeInterval
    }

    struct Rejected: Error { let reason: String }

    static let most = 48
    static let labelLimit = 24
    static let usualLimit: TimeInterval = 600

    /// Where the actions are defined, when this run has them at all.
    let file: URL?
    private let launch: @Sendable (Process) throws -> Void

    // Everything below is touched only on this queue.
    private let queue = DispatchQueue(label: "wingmirror.owner-actions")
    private var configured: [Action] = []
    private var shortcuts: [Action] = []
    private var actions: [Action] { Self.combined(configured, shortcuts) }
    private var problem: String?
    private var running: [String: Run] = [:]
    private var last: [String: Any]?
    private var seen: Stamp?
    private var timer: DispatchSourceTimer?
    private weak var bus: Bus?

    private struct Stamp: Equatable { let changed: Date; let size: Int }

    /// Keep the process and its output together until the termination callback finishes.
    private struct Run {
        let process = Process()
        var tail = Data()
        var stopped = false
    }

    init(folder: URL?, launch: @escaping @Sendable (Process) throws -> Void = { try $0.run() }) {
        self.launch = launch
        file = folder?.appendingPathComponent("actions.json")
        guard file != nil else { return }
        queue.sync { reload() }
        // The file is edited by hand, so it is looked at every two seconds rather than watched:
        // editors replace it, rename over it and write it in pieces.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.reload() }
        timer.resume()
        self.timer = timer
    }

    /// Runs the action with this id. Returns what went wrong, or nil once it has been started.
    func run(_ id: String) -> String? {
        queue.sync {
            guard let action = actions.first(where: { $0.id == id }) else { return "unknown_action" }
            guard running[id] == nil else { return "already_running" }
            running[id] = Run()
            publish()
            // The caller is the bus, which must not wait for a program to be found and started.
            queue.async { self.start(action) }
            return nil
        }
    }

    /// Begins publishing the grid's buttons (ids, labels and icons, never the commands) as the `grid` topic.
    func attach(to bus: Bus) {
        guard file != nil else { return }
        queue.async {
            self.bus = bus
            self.publish()
        }
    }

    // MARK: the file

    /// Owner entries retain their original positions, destinations and priority. An
    /// invalid file keeps the previous set, even when a shortcut changes meanwhile.
    static func combined(_ configured: [Action], _ shortcuts: [Action]) -> [Action] {
        let taken = Set(configured.map(\.id))
        return configured + shortcuts.filter { !taken.contains($0.id) }.prefix(most - configured.count)
    }

    func setAssistantShortcuts(_ choices: Set<AssistantShortcut>) {
        guard file != nil else { return }
        let selected = AssistantShortcut.allCases.filter(choices.contains).compactMap(\.action)
        queue.sync {
            shortcuts = selected
            publish()
        }
    }

    private func reload() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let file else { return }
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let stamp = attributes.flatMap { found -> Stamp? in
            guard let changed = found[.modificationDate] as? Date else { return nil }
            return Stamp(changed: changed, size: (found[.size] as? NSNumber)?.intValue ?? 0)
        }
        guard stamp != seen else { return }
        seen = stamp
        if let stamp {
            do {
                // A real file is a few kilobytes; anything huge is not one.
                guard stamp.size <= 256 * 1024 else { throw Rejected(reason: "the file is larger than 256 KB") }
                guard let data = try? Data(contentsOf: file) else { throw Rejected(reason: "the file could not be read") }
                configured = try OwnerActions.parse(data)
                problem = nil
            } catch {
                problem = (error as? Rejected)?.reason ?? "the file could not be read"
            }
        } else {
            configured = []
            problem = nil
        }
        NSLog("owner actions: %d loaded%@", actions.count, problem == nil ? "" : ", the file was rejected")
        publish()
    }

    /// The actions a file defines, or the first thing wrong with it. Reasons name the entry and
    /// the rule, and never repeat a command: they are shown on the panel.
    static func parse(_ data: Data) throws -> [Action] {
        let whole: Any
        do {
            whole = try JSONSerialization.jsonObject(with: data)
        } catch {
            let detail = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
            let place = detail.map { String($0.prefix(120)).trimmingCharacters(in: CharacterSet(charactersIn: ". ")) } ?? ""
            throw Rejected(reason: "it is not valid JSON" + (place.isEmpty ? "" : ": " + place))
        }
        guard let list = (whole as? [String: Any])?["actions"] as? [Any] else { throw Rejected(reason: "it needs an \"actions\" list") }
        guard list.count <= most else { throw Rejected(reason: "it has \(list.count) actions; the most is \(most)") }

        let known: Set<String> = ["id", "label", "icon", "colour", "confirm", "timeout"]
        var ids = Set<String>()
        var actions: [Action] = []
        for (index, entry) in list.enumerated() {
            var name = "action \(index + 1)"
            func reject(_ rule: String) -> Rejected { Rejected(reason: "\(name): \(rule)") }
            guard let entry = entry as? [String: Any] else { throw reject("must be an object in braces") }
            guard let id = entry["id"] as? String, isValidID(id) else { throw reject("needs an id of lower-case letters, digits and hyphens, up to 40 characters") }
            name += " (\(id))"
            guard ids.insert(id).inserted else { throw reject("the id is used twice") }

            if entry["keys"] != nil { throw reject("key presses are not supported; use shell, open or shortcut") }
            let kinds = Kind.allCases.filter { entry[$0.rawValue] != nil }
            for key in entry.keys.sorted() where !known.contains(key) && Kind(rawValue: key) == nil {
                throw reject("has a key that is not understood, \"\(String(key.prefix(24)))\"")
            }
            guard kinds.count == 1, let kind = kinds.first else { throw reject("needs exactly one of shell, open or shortcut") }
            guard let value = (entry[kind.rawValue] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                throw reject("\(kind.rawValue) must be text")
            }
            // Both are handed over as a single argument, which must not read as an option.
            if kind != .shell, value.hasPrefix("-") { throw reject("\(kind.rawValue) must not start with a hyphen") }

            guard let label = (entry["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else { throw reject("needs a label") }
            guard label.count <= labelLimit else { throw reject("the label is longer than \(labelLimit) characters") }

            var icon: String?
            if let given = entry["icon"] {
                guard let text = given as? String, isValidID(text) else { throw reject("icon must be a name such as folder or play") }
                icon = text
            }
            var accent = false
            if let given = entry["colour"] {
                guard let text = given as? String, ["accent", "plain"].contains(text) else { throw reject("colour must be accent or plain") }
                accent = text == "accent"
            }
            var confirm = false
            if let given = entry["confirm"] {
                // JSON's true and false only; a number or "yes" is more likely a slip.
                guard let number = given as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw reject("confirm must be true or false") }
                confirm = number.boolValue
            }
            var limit = usualLimit
            if let given = entry["timeout"] {
                guard let number = given as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), (1...3600).contains(number.doubleValue) else {
                    throw reject("timeout must be a number of seconds from 1 to 3600")
                }
                limit = number.doubleValue
            }
            actions.append(Action(id: id, label: label, icon: icon, accent: accent, confirm: confirm, kind: kind, value: value, limit: limit))
        }
        return actions
    }

    /// The same rule the panel applies to an id before it sends one.
    static func isValidID(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, id.count <= 40 else { return false }
        let plain = { (scalar: Unicode.Scalar) in ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) }
        return plain(first) && id.unicodeScalars.allSatisfy { plain($0) || $0 == "-" }
    }

    // MARK: running

    private func start(_ action: Action) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let process = running[action.id]?.process else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch action.kind {
        case .shell:
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", action.value]
        case .open:
            // open does not know about ~, and no shell is involved to expand it.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = [action.value.hasPrefix("~") ? (action.value as NSString).expandingTildeInPath : action.value]
        case .shortcut:
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", action.value]
        }
        // A clean environment: nothing of the app's own, least of all what lets the panel answer requests.
        let ours = ProcessInfo.processInfo.environment
        var environment = [
            "HOME": home.path,
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "USER": NSUserName(),
            "LOGNAME": NSUserName(),
            "SHELL": "/bin/zsh",
            "LANG": ours["LANG"] ?? "en_GB.UTF-8",
        ]
        if let temporary = ours["TMPDIR"] { environment["TMPDIR"] = temporary }
        process.environment = environment
        process.currentDirectoryURL = home
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let id = action.id
        pipe.fileHandleForReading.readabilityHandler = { [queue, weak self, weak process] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
            queue.async { [weak self, weak process] in
                // Late pipe data must never become the next run's output.
                guard let self, let process, self.running[id]?.process === process else { return }
                self.running[id]?.tail.append(chunk)
                if let tail = self.running[id]?.tail, tail.count > 4096 { self.running[id]?.tail = Data(tail.suffix(4096)) }
            }
        }

        // The exit is what counts, not the end of the output: a command may leave something
        // running that keeps the pipe open. A moment is allowed for the last lines to arrive.
        process.terminationHandler = { [queue] ended in
            queue.asyncAfter(deadline: .now() + 0.1) {
                ended.terminationHandler = nil
                pipe.fileHandleForReading.readabilityHandler = nil
                try? pipe.fileHandleForReading.close()
                try? pipe.fileHandleForWriting.close()
                guard let output = self.running[id], output.process === ended else { return }
                let line = OwnerActions.lastLine(output.tail)
                let ok = !output.stopped && ended.terminationReason == .exit && ended.terminationStatus == 0
                var message = line
                if output.stopped {
                    message = "stopped after " + (action.limit >= 120 ? "\(Int(action.limit / 60)) minutes" : "\(Int(action.limit)) seconds")
                } else if ended.terminationReason != .exit {
                    message = "ended by signal \(ended.terminationStatus)"
                } else if !ok {
                    message = "exit \(ended.terminationStatus)" + (line.isEmpty ? "" : ": " + line)
                }
                self.finished(action.id, ok: ok, message: message)
            }
        }
        do {
            try launch(process)
            NSLog("owner action %@ started", action.id)
            // Weak references let completed runs and their pipes go immediately. Even if
            // another run has the same action ID, only this exact process may time out.
            queue.asyncAfter(deadline: .now() + action.limit) { [weak self, weak process] in
                guard let self, let process, self.running[id]?.process === process, process.isRunning else { return }
                self.running[id]?.stopped = true
                process.terminate()
                self.queue.asyncAfter(deadline: .now() + 3) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
            }
        } catch {
            process.terminationHandler = nil
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
            finished(action.id, ok: false, message: "could not be started")
        }
    }

    /// To the millisecond, so two runs of one action never end at the same time as far as the grid can tell.
    private let stamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func finished(_ id: String, ok: Bool, message: String) {
        dispatchPrecondition(condition: .onQueue(queue))
        running[id] = nil
        last = ["id": id, "ok": ok, "message": String(message.prefix(120)), "at": stamp.string(from: Date())]
        NSLog("owner action %@ %@", id, ok ? "finished" : "failed")
        publish()
    }

    /// The last line with anything on it, without colour codes or control characters.
    static func lastLine(_ tail: Data) -> String {
        let text = String(decoding: tail, as: UTF8.self).replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            let clean = String(String.UnicodeScalarView(line.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })).trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty { return clean }
        }
        return ""
    }

    private func publish() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let bus else { return }
        let buttons: [[String: Any]] = actions.map {
            ["id": $0.id, "label": $0.label, "icon": $0.icon ?? NSNull(), "colour": $0.accent ? "accent" : "plain", "confirm": $0.confirm, "kind": $0.kind.rawValue]
        }
        bus.publish("grid", ["actions": buttons, "problem": problem ?? NSNull(), "running": running.keys.sorted(), "last": last ?? NSNull()] as [String: Any])
    }

    // MARK: the starter file

    /// What "Edit Actions…" writes when there is no file yet. JSON has no comments, so the notes
    /// are an entry of their own, which the loader ignores.
    static let starter = """
    {
      "about": [
        "Each entry under actions is one button on the panel's action grid.",
        "id: lower-case letters, digits and hyphens, and no two the same. label: up to 24 characters.",
        "Give each exactly one of: shell (a command line, run by zsh in your home folder), open (a web address, or the path of a file, folder or app), shortcut (the name of a shortcut in the Shortcuts app).",
        "Optional: icon (play, stop, terminal, folder, globe, rocket, refresh, lock, moon, sun, speaker, mute, camera, mail, calendar, branch, hammer, bug, check, bolt), colour (accent or plain), confirm (true asks for a second tap), timeout (seconds before a run is stopped; 600 unless given).",
        "Up to 48 actions. Save the file and the panel picks it up within a few seconds; if something is wrong with it, the grid says what."
      ],
      "actions": [
        { "id": "downloads", "label": "Downloads", "icon": "folder", "open": "~/Downloads" },
        { "id": "say-done", "label": "Say done", "icon": "speaker", "shell": "say done" },
        { "id": "github", "label": "GitHub", "icon": "globe", "open": "https://github.com" },
        { "id": "display-sleep", "label": "Sleep displays", "icon": "moon", "confirm": true, "shell": "pmset displaysleepnow" }
      ]
    }

    """

    /// Writes the starter file if there is none, and says where the file is.
    func makeFileIfMissing() throws -> URL? {
        guard let file else { return nil }
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(OwnerActions.starter.utf8).write(to: file, options: [.withoutOverwriting])
        }
        return file
    }
}
