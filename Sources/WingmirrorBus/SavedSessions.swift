import Foundation

/// A session as it is kept on disk between one run of the app and the next: enough to draw its
/// card again honestly, and nothing a command, a tool, a request or a prompt carried. Those can
/// hold secrets, and this sits in a file.
///
/// Kept: which session it is, whose, where it works and on what model; the state it was in and
/// since when; when it started, when it was last changed and last heard from; its terminal as
/// its status line gave it; whether it has a status line, whether its agent says when it ends,
/// and whether the owner had put its card away; when it was said to have ended or to have
/// finished a turn; and the last context, cost and lines figures.
///
/// Not kept: what it was running, the tools it finished, its helpers, any request or question,
/// what the owner decided, or the context chart.
struct SavedSession: Equatable {
    var id: String
    var agent: String
    /// On disk the id stays as reported. The route disambiguates a generic caller using
    /// the same name as one of the built-in agents, for example an MCP client.
    var generic: Bool
    var key: String { generic ? Bus.genericID(agent, id) : id }
    var cwd: String?
    var model: String?
    var state: String
    var stateSince: Date?
    var startedAt: Date
    var updatedAt: Date
    var lastHeard: Date
    var terminal: [String: String] = [:]
    var hasStatusLine = false
    var keepsQuiet = false
    var putAway = false
    /// It was at work, or waiting on a request, when an earlier run stopped, and has not been
    /// heard from since.
    var interrupted = false
    var endedAt: Date?
    var endLingers: TimeInterval?
    var turnEndedAt: Date?
    var contextPct: Double?
    var costUSD: Double?
    var linesAdded: Int?
    var linesRemoved: Int?

    static let version = 1
    /// No more sessions than this are written or read back.
    static let most = 200
    static let states: Set<String> = ["running", "waiting_permission", "needs_input", "idle", "completed"]
    static let terminalKeys = ["program", "tty", "session"]

    private static let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static func stamp(_ date: Date?) -> Any { date.map { iso.format($0) as Any } ?? NSNull() }
    private static func date(_ value: Any?) -> Date? { (value as? String).flatMap { try? iso.parse($0) } }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    private static func text(_ value: Any?, limit: Int) -> String? {
        guard let text = value as? String, !text.isEmpty, text.count <= limit else { return nil }
        return text
    }

    /// A heartbeat or changing figures can wait for the next refresh. All other
    /// differences, including newly added fields, trigger the normal immediate save.
    var withoutProgress: SavedSession {
        var copy = self
        copy.updatedAt = startedAt
        copy.lastHeard = startedAt
        copy.contextPct = nil
        copy.costUSD = nil
        copy.linesAdded = nil
        copy.linesRemoved = nil
        return copy
    }

    func json() -> [String: Any] {
        var out: [String: Any] = [
            "id": id, "agent": agent, "cwd": cwd ?? NSNull(), "model": model ?? NSNull(), "state": state,
            "state_since": SavedSession.stamp(stateSince), "started_at": SavedSession.stamp(startedAt),
            "terminal": terminal, "status_line": hasStatusLine, "keeps_quiet": keepsQuiet, "put_away": putAway, "interrupted": interrupted,
            "ended_at": SavedSession.stamp(endedAt), "end_lingers": endLingers ?? NSNull(), "turn_ended_at": SavedSession.stamp(turnEndedAt),
        ]
        if generic { out["generic"] = true }
        out["updated_at"] = SavedSession.stamp(updatedAt)
        out["last_heard"] = SavedSession.stamp(lastHeard)
        out["context_pct"] = contextPct ?? NSNull()
        out["cost_usd"] = costUSD ?? NSNull()
        out["lines_added"] = linesAdded ?? NSNull()
        out["lines_removed"] = linesRemoved ?? NSNull()
        return out
    }

    /// One session read back, or nil for anything that is not one as `json` writes it.
    init?(saved: Any?) {
        guard let saved = saved as? [String: Any], let id = SavedSession.text(saved["id"], limit: 200),
              let agent = saved["agent"] as? String, Bus.isAgentName(agent),
              let state = saved["state"] as? String, SavedSession.states.contains(state),
              let startedAt = SavedSession.date(saved["started_at"]), let lastHeard = SavedSession.date(saved["last_heard"]) else { return nil }
        // Earlier files did not specify the route. Custom agents always used the generic API.
        generic = !Bus.namedAgents.contains(agent) || saved["generic"] as? Bool == true
        guard generic || !Bus.isGenericID(id) else { return nil }
        self.id = id
        self.agent = agent
        self.state = state
        self.startedAt = startedAt
        self.lastHeard = lastHeard
        cwd = SavedSession.text(saved["cwd"], limit: 4096)
        model = SavedSession.text(saved["model"], limit: 200)
        stateSince = SavedSession.date(saved["state_since"])
        updatedAt = SavedSession.date(saved["updated_at"]) ?? lastHeard
        for key in SavedSession.terminalKeys {
            if let value = SavedSession.text((saved["terminal"] as? [String: Any])?[key], limit: 200) { terminal[key] = value }
        }
        hasStatusLine = saved["status_line"] as? Bool ?? false
        keepsQuiet = saved["keeps_quiet"] as? Bool ?? false
        putAway = saved["put_away"] as? Bool ?? false
        interrupted = saved["interrupted"] as? Bool ?? false
        endedAt = SavedSession.date(saved["ended_at"])
        endLingers = SavedSession.number(saved["end_lingers"]).flatMap { $0 >= 0 ? $0 : nil }
        turnEndedAt = SavedSession.date(saved["turn_ended_at"])
        contextPct = SavedSession.number(saved["context_pct"])
        costUSD = SavedSession.number(saved["cost_usd"])
        linesAdded = SavedSession.number(saved["lines_added"]).flatMap { $0 >= 0 && $0 < 1e12 ? Int($0) : nil }
        linesRemoved = SavedSession.number(saved["lines_removed"]).flatMap { $0 >= 0 && $0 < 1e12 ? Int($0) : nil }
    }

    init(id: String, agent: String, state: String, startedAt: Date, updatedAt: Date, lastHeard: Date) {
        self.id = id
        self.agent = agent
        self.generic = !Bus.namedAgents.contains(agent)
        self.state = state
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.lastHeard = lastHeard
    }

    /// The file's contents for a list of sessions.
    static func data(_ sessions: [SavedSession], at now: Date) -> Data? {
        let file: [String: Any] = ["version": version, "saved_at": stamp(now), "sessions": sessions.prefix(most).map { $0.json() }]
        return try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// The sessions a file holds. A file that is missing, damaged, of another version or
    /// something else altogether holds none; an entry that is not a session is left out and the
    /// rest are kept. Never a failure.
    static func read(_ data: Data?) -> [SavedSession] {
        guard let data, let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              number(file["version"]) == Double(version), let entries = file["sessions"] as? [Any] else { return [] }
        var found: [SavedSession] = []
        var ids = Set<String>()
        for entry in entries.prefix(most) {
            guard let session = SavedSession(saved: entry), ids.insert(session.key).inserted else { continue }
            found.append(session)
        }
        return found
    }

    /// Writes the file whole, readable by its owner alone from the moment it exists, and puts it
    /// in place in one step, so that what is there is always one complete list or the other.
    @discardableResult
    static func write(_ data: Data, to url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8))")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        guard rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        return true
    }
}
