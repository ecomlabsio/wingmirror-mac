import XCTest
@testable import WingmirrorBus

/// The list of sessions kept on disk from one run to the next: what is written, what is not,
/// and what a new run makes of what the last one left.
final class SavedSessionsTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    var clock: TestClock!
    var folder: URL!
    var file: URL { folder.appendingPathComponent("sessions.json") }

    static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    override func setUpWithError() throws {
        clock = TestClock()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wm-sessions-\(UUID().uuidString)", isDirectory: true)
        try start()
    }

    override func tearDown() {
        bus?.stop()
        bus = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// Starts a bus that keeps its sessions in the folder. A second call is the app opening again.
    func start(_ adjust: (inout BusConfig) -> Void = { _ in }) throws {
        var config = BusConfig()
        config.port = 0
        config.mainHoldSeconds = 5
        config.tickSeconds = 0.05
        config.sessionsSaveSeconds = 0.05
        config.now = { [clock] in clock!.now }
        config.sessionsURL = file
        adjust(&config)
        bus = Bus(config: config)
        port = try bus.start()
    }

    /// The app quits and opens again, after a while if told.
    func restart(after seconds: TimeInterval = 0, _ adjust: (inout BusConfig) -> Void = { _ in }) throws {
        bus.stop()
        clock.advance(seconds)
        try start(adjust)
    }

    @discardableResult
    func send(_ method: String, _ path: String, _ body: Any? = nil, headers: [String: String] = [:]) async throws -> Reply {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        request.timeoutInterval = 10
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return Reply(status: (response as! HTTPURLResponse).statusCode, data: data)
    }

    func state() async throws -> [String: Any] { try await send("GET", "/api/state").json }

    func sessions() async throws -> [[String: Any]] { (try await state()["sessions"] as? [[String: Any]]) ?? [] }

    func session(_ id: String) async throws -> [String: Any]? { try await sessions().first { $0["id"] as? String == id } }

    func statusLine(_ id: String, context: Double = 42, cost: Double = 1.25) -> [String: Any] {
        [
            "session_id": id, "model": ["id": "claude-opus-5-5", "display_name": "Opus"],
            "workspace": ["current_dir": "/Users/example/code/wm-demo"], "context_window": ["used_percentage": context],
            "cost": ["total_cost_usd": cost, "total_lines_added": 12, "total_lines_removed": 3],
        ]
    }

    let terminal = ["X-Wingmirror-Term-Program": "Apple_Terminal", "X-Wingmirror-Tty": "/dev/ttys004", "X-Wingmirror-Term-Session": "w0t1p0"]

    func onDisk() throws -> [String: Any] {
        (try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) ?? [:]
    }

    func saved(_ id: String) throws -> [String: Any]? {
        (try onDisk()["sessions"] as? [[String: Any]])?.first { $0["id"] as? String == id }
    }

    /// Waits for the file to say something, since it is written a moment after the change.
    func waitForFile(_ what: String, _ test: @escaping ([String: Any]) -> Bool) async throws {
        for _ in 0..<300 {
            if let now = try? onDisk(), test(now) { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("the file never came to hold \(what)")
    }

    func mode() throws -> Int {
        try XCTUnwrap((FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue)
    }

    // MARK: the round trip

    func testSessionsComeBackAfterARestartAsTheyWere() async throws {
        try await send("POST", "/hooks/claude/statusline", statusLine("term"), headers: terminal)
        try await send("POST", "/hooks/codex/session-start", ["session_id": "cx", "cwd": "/Users/example/code/other", "model": "codex-large", "hook_event_name": "SessionStart"])
        try await send("POST", "/hooks/agent/grok", ["session_id": "asking", "cwd": "/Users/example/code/third", "state": "needs_input"])
        try await send("POST", "/hooks/agent/grok", ["session_id": "away", "state": "completed"])
        try await send("POST", "/api/actions/hide_session", ["session_id": "agent/grok/away"])
        let before = try await sessions()
        XCTAssertEqual(before.count, 3)

        clock.advance(5)
        try restart()
        let after = try await sessions()
        XCTAssertEqual(after.compactMap { $0["id"] as? String }, before.compactMap { $0["id"] as? String }, "the same cards in the same order")
        for (was, now) in zip(before, after) {
            for key in ["agent", "project", "cwd", "model", "state", "started_at", "state_since", "updated_at"] {
                XCTAssertEqual(now[key] as? String, was[key] as? String, "\(was["id"] ?? "?") \(key)")
            }
            XCTAssertEqual(now["stale"] as? Bool, false)
            XCTAssertEqual(now["interrupted"] as? Bool, false, "none of them was at work")
        }
        let term = try await session("term")
        XCTAssertEqual(term?["terminal"] as? [String: String], ["program": "Apple_Terminal", "tty": "/dev/ttys004", "session": "w0t1p0"])
        XCTAssertEqual(term?["context_pct"] as? Double, 42)
        XCTAssertEqual(term?["cost_usd"] as? Double, 1.25)
        XCTAssertEqual(term?["lines_added"] as? Int, 12)
        XCTAssertEqual(term?["lines_removed"] as? Int, 3)
        // The card the owner put away is still away, and can still be brought back.
        let hidden = (try await state()["hidden"] as? [[String: Any]]) ?? []
        XCTAssertEqual(hidden.compactMap { $0["id"] as? String }, ["agent/grok/away"])
        let shown = try await send("POST", "/api/actions/show_hidden", [String: Any]())
        XCTAssertEqual(shown.json["shown"] as? Int, 1)
    }

    func testWhenATurnLastEndedComesBackToo() async throws {
        try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        clock.advance(30)
        try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let before = try await session("s1")
        XCTAssertNotNil(before?["last_active"] as? String)
        try restart(after: 60)
        let after = try await session("s1")
        XCTAssertEqual(after?["last_active"] as? String, before?["last_active"] as? String)
    }

    // MARK: what the file holds

    func testTheFileHoldsNoCommandToolRequestOrPrompt() async throws {
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"), headers: terminal)
        try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit", "prompt": "use the key hunter2-prompt"])
        try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "export KEY=hunter2-start"]])
        try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "export KEY=hunter2-start"]])
        try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "agent_id": "helper-1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "echo hunter2-helper"]])
        async let held = send("POST", "/hooks/claude/permission", ["session_id": "s1", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "curl -H 'Authorization: hunter2-request'"]])
        try await waitForFile("the session asking") { ((($0["sessions"] as? [[String: Any]])?.first)?["state"] as? String) == "waiting_permission" }
        XCTAssertEqual(try mode(), 0o600)

        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("hunter2"), "nothing a command, a request or a prompt carried")
        XCTAssertFalse(text.contains("Bash"), "nor the name of a tool")
        let entry = try XCTUnwrap(try saved("s1"))
        XCTAssertEqual(Set(entry.keys), ["id", "agent", "cwd", "model", "state", "state_since", "started_at", "updated_at", "last_heard", "terminal", "status_line",
                                         "keeps_quiet", "put_away", "interrupted", "ended_at", "end_lingers", "turn_ended_at", "context_pct", "cost_usd", "lines_added", "lines_removed"])
        XCTAssertEqual(Set(try onDisk().keys), ["version", "saved_at", "sessions"])

        let pending = (try await state()["pending"] as? [[String: Any]]) ?? []
        try await send("POST", "/api/actions/\(pending[0]["id"] as! String)", ["behavior": "deny"])
        _ = try await held
        try await waitForFile("the session working again") { ((($0["sessions"] as? [[String: Any]])?.first)?["state"] as? String) == "running" }
        XCTAssertEqual(try mode(), 0o600, "still its owner's alone after being written again")
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("hunter2"), "nor what was decided about it")
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(left, ["sessions.json"], "nothing is left beside it")
    }

    func testTheSetupWindowsTestIsNotKept() async throws {
        try await send("POST", "/hooks/agent/\(Bus.setupAgent)", ["session_id": "wingmirror-setup-test", "state": "idle"])
        try await send("POST", "/hooks/agent/grok", ["session_id": "real", "state": "idle"])
        try restart()
        let after = try await sessions()
        XCTAssertEqual(after.compactMap { $0["id"] as? String }, ["agent/grok/real"])
    }

    func testTheFileIsWrittenWithoutTheBusStoppingAndNotForEveryHeartbeat() async throws {
        bus.stop()
        try start { $0.sessionsRefreshSeconds = 3600 }
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        try await waitForFile("the session") { ($0["sessions"] as? [[String: Any]])?.count == 1 }
        let first = try Data(contentsOf: file)

        // Heartbeats, and figures that creep up: the list is as it was in everything that matters.
        for beat in 1...20 {
            clock.advance(10)
            try await send("POST", "/hooks/claude/statusline", statusLine("s1", context: 42 + Double(beat), cost: 1.25 + Double(beat)))
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(try Data(contentsOf: file), first, "not written again for a heartbeat")

        // A change of state is worth writing at once, and carries the latest of the rest with it.
        try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        try await waitForFile("the session at work") { ((($0["sessions"] as? [[String: Any]])?.first)?["state"] as? String) == "running" }
        XCTAssertEqual(try saved("s1")?["context_pct"] as? Double, 62)
        XCTAssertEqual(try saved("s1")?["last_heard"] as? String, SavedSessionsTests.iso.string(from: clock.now))
    }

    func testWhenASessionWasLastHeardFromIsBroughtUpToDateNowAndThen() async throws {
        bus.stop()
        try start { $0.sessionsRefreshSeconds = 0.1 }
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        try await waitForFile("the session") { ($0["sessions"] as? [[String: Any]])?.count == 1 }
        try await Task.sleep(nanoseconds: 150_000_000)
        clock.advance(40)
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        let heard = SavedSessionsTests.iso.string(from: clock.now)
        try await waitForFile("the later heartbeat") { ((($0["sessions"] as? [[String: Any]])?.first)?["last_heard"] as? String) == heard }
    }

    // MARK: a restart in the middle of things

    func testASessionLeftInTheMiddleOfATurnComesBackAtRestAndSaysSo() async throws {
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"), headers: terminal)
        try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "npm test"]])
        let working = try await session("s1")
        XCTAssertEqual(working?["state"] as? String, "running")

        try restart(after: 20)
        let back = try await session("s1")
        XCTAssertEqual(back?["state"] as? String, "idle", "whether it is still at work is not known")
        XCTAssertEqual(back?["interrupted"] as? Bool, true)
        XCTAssertTrue(back?["current_tool"] is NSNull)
        XCTAssertEqual(back?["state_since"] as? String, SavedSessionsTests.iso.string(from: clock.now), "at rest as far as anyone knows, since now")

        // Its heartbeat says it is there, not what it is doing.
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"), headers: terminal)
        let beating = try await session("s1")
        XCTAssertEqual(beating?["state"] as? String, "idle")
        XCTAssertEqual(beating?["interrupted"] as? Bool, true)

        // A second restart before it speaks leaves it as it is.
        try restart(after: 5)
        let again = try await session("s1")
        XCTAssertEqual(again?["interrupted"] as? Bool, true)

        // Its next hook says what it is doing.
        try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "npm test"]])
        let heard = try await session("s1")
        XCTAssertEqual(heard?["state"] as? String, "running")
        XCTAssertEqual(heard?["interrupted"] as? Bool, false)
    }

    /// The display rules take a session put back as needing the owner at its word, as they did
    /// before the restart, and take no notice of one put back from work or from a request.
    func testOnlyASessionPutBackAsNeedingYouCountsForThePanelsRules() async throws {
        func power() async throws -> String? { try await send("GET", "/api/display").json["power"] as? String }
        func blankWithWakeOn() async throws {
            try await send("PUT", "/api/display/rules", ["wake_on_attention": true])
            try await send("PUT", "/api/display", ["power": "blank"])
        }
        // Left at work and left asking for approval: neither is known to need anyone now.
        try await send("POST", "/hooks/claude/turn", ["session_id": "busy", "hook_event_name": "UserPromptSubmit"])
        try await send("POST", "/hooks/claude/notification", ["session_id": "asked", "hook_event_name": "Notification", "notification_type": "permission_prompt"])
        try restart()
        try await blankWithWakeOn()
        try await Task.sleep(nanoseconds: 300_000_000)
        let dark = try await power()
        XCTAssertEqual(dark, "blank", "nothing put back from work or from a request wakes the panel")

        // One that said it needed the owner still says so, and wakes the panel as it would have.
        try await send("POST", "/hooks/agent/grok", ["session_id": "needs", "state": "needs_input"])
        try restart()
        try await blankWithWakeOn()
        var lit: String?
        for _ in 0..<60 {
            lit = try await power()
            if lit == "on" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(lit, "on")
    }

    func testARequestHeldAtTheRestartIsNotPutBack() async throws {
        async let held = send("POST", "/hooks/claude/permission", ["session_id": "s1", "cwd": "/Users/example/code/wm-demo", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "rm -rf build/"]])
        try await waitForFile("the session asking") { ((($0["sessions"] as? [[String: Any]])?.first)?["state"] as? String) == "waiting_permission" }
        let asking = try await session("s1")
        XCTAssertFalse(asking?["pending_action"] is NSNull)

        bus.stop()
        let reply = try await held
        XCTAssertEqual(reply.data.count, 0, "the old run let go of it without an answer")
        try start()
        let back = try await session("s1")
        XCTAssertEqual(back?["state"] as? String, "idle", "nothing can be tapped, so it is not shown as asking")
        XCTAssertEqual(back?["interrupted"] as? Bool, true)
        XCTAssertTrue(back?["pending_action"] is NSNull)
        let pending = (try await state()["pending"] as? [[String: Any]]) ?? []
        XCTAssertTrue(pending.isEmpty)

        // A session that said it needed the owner, with nothing held for it, still says so.
        try await send("POST", "/hooks/agent/grok", ["session_id": "asking", "state": "needs_input"])
        try restart()
        let needs = try await session("agent/grok/asking")
        XCTAssertEqual(needs?["state"] as? String, "needs_input")
        XCTAssertEqual(needs?["interrupted"] as? Bool, false)
    }

    // MARK: what the clock makes of them

    func testSessionsWhoseTimeRanOutWhileTheAppWasAwayAreNotPutBack() async throws {
        try await send("POST", "/hooks/claude/statusline", statusLine("term"), headers: terminal)
        try await send("POST", "/hooks/codex/session-start", ["session_id": "cx", "hook_event_name": "SessionStart"])
        try await send("POST", "/hooks/codex/session-start", ["session_id": "closed", "hook_event_name": "SessionStart"])
        try await send("POST", "/hooks/codex/session-end", ["session_id": "closed", "hook_event_name": "SessionEnd"])
        try await send("POST", "/hooks/claude/turn", ["session_id": "ended", "hook_event_name": "Stop"])
        try await send("POST", "/hooks/claude/session-end", ["session_id": "ended", "hook_event_name": "SessionEnd", "reason": "other"])

        // Two minutes on: the terminal session has missed its heartbeat, and the one that said
        // it had ended has had its few seconds.
        try restart(after: 130)
        let quiet = try await session("term")
        XCTAssertEqual(quiet?["stale"] as? Bool, true, "it goes quiet as it would have")
        let ended = try await session("ended")
        XCTAssertNil(ended)
        let lingering = try await session("closed")
        XCTAssertNotNil(lingering, "a Codex thread that was shut down stays its hour")

        // Ten minutes: the terminal session is past its time before the app is even open.
        try restart(after: 480)
        let gone = try await session("term")
        XCTAssertNil(gone)
        try await waitForFile("the list without it") { !(($0["sessions"] as? [[String: Any]]) ?? []).contains { $0["id"] as? String == "term" } }
        let codex = try await session("cx")
        XCTAssertNotNil(codex, "Codex says when it ends, so its silence is not its going")

        try restart(after: 3600)
        let shut = try await session("closed")
        XCTAssertNil(shut)
        let still = try await session("cx")
        XCTAssertNotNil(still)

        // Its heartbeat brings a session back as it always did.
        try await send("POST", "/hooks/claude/statusline", statusLine("term"), headers: terminal)
        let back = try await session("term")
        XCTAssertNotNil(back)
    }

    func testATerminalSessionThatNeverSpeaksAgainGoesAsItWouldHave() async throws {
        try await send("POST", "/hooks/claude/statusline", statusLine("term"), headers: terminal)
        try restart(after: 10)
        let fresh = try await session("term")
        XCTAssertEqual(fresh?["stale"] as? Bool, false)
        clock.advance(111)
        let quiet = try await session("term")
        XCTAssertEqual(quiet?["stale"] as? Bool, true)
        clock.advance(480)
        let gone = try await session("term")
        XCTAssertNil(gone)
    }

    func testADesktopSessionIsStillKeptAfterARestart() async throws {
        bus.stop()
        let listed: (inout BusConfig) -> Void = { $0.desktopSessions = { ["d1": DesktopSession(archived: false)] } }
        try start(listed)
        try await send("POST", "/hooks/claude/turn", ["session_id": "d1", "hook_event_name": "UserPromptSubmit"])
        try await send("POST", "/hooks/claude/turn", ["session_id": "d1", "hook_event_name": "Stop"])
        try await send("POST", "/hooks/claude/session-end", ["session_id": "d1", "hook_event_name": "SessionEnd", "reason": "other"])
        try restart(after: 3600, listed)
        let kept = try await session("d1")
        XCTAssertEqual(kept?["state"] as? String, "idle")
        XCTAssertEqual(kept?["stale"] as? Bool, false)

        // Archived while the app was away: it is not put back.
        try restart(after: 60) { $0.desktopSessions = { ["d1": DesktopSession(archived: true)] } }
        let gone = try await session("d1")
        XCTAssertNil(gone)
    }

    // MARK: a file that is not what was written

    func testAMissingDamagedOrOlderFileStartsEmpty() async throws {
        bus.stop()
        let good: [String: Any] = ["id": "ok", "agent": "claude", "state": "idle", "started_at": SavedSessionsTests.iso.string(from: clock.now), "last_heard": SavedSessionsTests.iso.string(from: clock.now)]
        func holding(_ sessions: Any, version: Any = 1) throws -> Data { try JSONSerialization.data(withJSONObject: ["version": version, "sessions": sessions]) }
        let empty: [Data] = try [
            Data(), Data("not json".utf8), Data("[]".utf8), Data("{\"version\": 1, \"sessions\": [".utf8), Data("{\"version\": 1}".utf8),
            holding([good], version: 0), holding([good], version: 2), holding([good], version: "1"), holding(["id": "ok"]), holding("sessions"),
        ]
        for data in empty {
            try data.write(to: file)
            try start()
            let found = try await sessions()
            XCTAssertTrue(found.isEmpty, String(decoding: data.prefix(60), as: UTF8.self))
            let health = try await send("GET", "/api/health")
            XCTAssertEqual(health.status, 200)
            bus.stop()
        }
        try FileManager.default.removeItem(at: file)
        try start()
        let none = try await sessions()
        XCTAssertTrue(none.isEmpty)
        // And it goes on to keep its own.
        try await send("POST", "/hooks/agent/grok", ["session_id": "new", "state": "idle"])
        try restart()
        let kept = try await sessions()
        XCTAssertEqual(kept.count, 1)
    }

    func testAnEntryThatIsNotASessionIsLeftOutAndTheRestKept() async throws {
        bus.stop()
        let now = SavedSessionsTests.iso.string(from: clock.now)
        func entry(_ id: Any, _ change: [String: Any] = [:]) -> [String: Any] {
            var entry: [String: Any] = ["id": id, "agent": "claude", "state": "idle", "started_at": now, "last_heard": now, "cwd": "/Users/example/code/wm-demo"]
            for (key, value) in change { entry[key] = value }
            return entry
        }
        let entries: [Any] = [
            entry("good"), "text", 7, NSNull(), ["id": "bare"], entry(""), entry(9), entry("agent", ["agent": "Not A Name"]), entry("state", ["state": "dancing"]),
            entry("started", ["started_at": "yesterday"]), entry("heard", ["last_heard": 1_800_000_000]), entry("good", ["cwd": "/Users/example/twice"]),
            entry("odd", ["cwd": 5, "model": ["a"], "terminal": "tty", "put_away": "yes", "context_pct": "high", "lines_added": -4, "end_lingers": true, "ended_at": 3]),
        ]
        try JSONSerialization.data(withJSONObject: ["version": 1, "sessions": entries]).write(to: file)
        try start()
        let found = try await sessions()
        XCTAssertEqual(found.compactMap { $0["id"] as? String }.sorted(), ["good", "odd"])
        XCTAssertEqual(found.first { $0["id"] as? String == "good" }?["project"] as? String, "wm-demo", "the first of two with one id")
        let odd = found.first { $0["id"] as? String == "odd" }
        XCTAssertTrue(odd?["cwd"] is NSNull, "a value of the wrong kind is left out, not guessed at")
        XCTAssertTrue(odd?["context_pct"] is NSNull)
        XCTAssertTrue(odd?["lines_added"] is NSNull)
    }

    func testATimeLaterThanNowIsNotBelieved() async throws {
        bus.stop()
        let later = SavedSessionsTests.iso.string(from: clock.now.addingTimeInterval(86_400))
        try JSONSerialization.data(withJSONObject: ["version": 1, "sessions": [["id": "s1", "agent": "claude", "state": "idle", "started_at": later, "last_heard": later, "status_line": true]]]).write(to: file)
        try start()
        let found = try await session("s1")
        XCTAssertEqual(found?["started_at"] as? String, SavedSessionsTests.iso.string(from: clock.now))
        clock.advance(601)
        let gone = try await session("s1")
        XCTAssertNil(gone, "it is given no longer than any other for a clock that was put back")
    }

    // MARK: the tally and the timeline

    func testARestoredSessionIsNotCountedAsANewOne() async throws {
        bus.stop()
        let tally = folder.appendingPathComponent("tally.json")
        try start { $0.tallyURL = tally }
        func today() async throws -> [String: Any] {
            (((try await state()["tally"] as? [String: Any])?["days"] as? [[String: Any]])?.last?["sessions"] as? [String: Any]) ?? [:]
        }
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "needs_input"])
        let before = try await today()
        XCTAssertEqual(before["total"] as? Int, 2)

        try restart(after: 5) { $0.tallyURL = tally }
        let restored = try await today()
        XCTAssertEqual(restored["total"] as? Int, 2, "putting a session back counts nothing")
        try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "needs_input"])
        let heard = try await today()
        XCTAssertEqual(heard["total"] as? Int, 2, "and hearing from it again the same day does not count it twice")
        XCTAssertEqual(heard["by_agent"] as? [String: Int], ["claude": 1, "grok": 1])

        // The next day it is put back but has said nothing: it is not one of that day's sessions.
        try restart(after: 86_400) { $0.tallyURL = tally }
        let waiting = try await session("agent/grok/g1")
        XCTAssertNotNil(waiting, "a session that needs you is kept however quiet")
        let tomorrow = try await today()
        XCTAssertEqual(tomorrow["total"] as? Int, 0)
        let seen = ((try await state()["connections"] as? [String: Any])?["other"] as? [String: Any])?["seen"] as? Bool
        XCTAssertEqual(seen, false, "nor has its agent been heard from since the app opened")
        try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "idle"])
        let spoke = try await today()
        XCTAssertEqual(spoke["total"] as? Int, 1)
    }

    func testWithNoTallyOnDiskAPutBackSessionCountsOnlyWhenItSpeaks() async throws {
        try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "idle"])
        try restart()
        func today() async throws -> Int? {
            (((try await state()["tally"] as? [String: Any])?["days"] as? [[String: Any]])?.last?["sessions"] as? [String: Any])?["total"] as? Int
        }
        let restored = try await today()
        XCTAssertEqual(restored, 0)
        try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "idle"])
        try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "idle"])
        let heard = try await today()
        XCTAssertEqual(heard, 1)
    }

    func testTheTimelineBeginsAgainAtTheRestartWithNothingMadeUp() async throws {
        try await send("POST", "/hooks/claude/turn", ["session_id": "busy", "cwd": "/Users/example/code/wm-demo", "hook_event_name": "UserPromptSubmit"])
        try await send("POST", "/hooks/agent/grok", ["session_id": "resting", "state": "idle"])
        try await send("POST", "/hooks/claude/turn", ["session_id": "over", "hook_event_name": "Stop"])
        try await send("POST", "/hooks/claude/session-end", ["session_id": "over", "hook_event_name": "SessionEnd", "reason": "other"])
        let resting = try await session("agent/grok/resting")

        try restart(after: 200)
        let opened = SavedSessionsTests.iso.string(from: clock.now)
        clock.advance(100)
        let activity = (try await state()["activity"] as? [[String: Any]]) ?? []
        XCTAssertEqual(activity.compactMap { $0["id"] as? String }.sorted(), ["agent/grok/resting", "busy"], "no line for a session that was not put back")
        for line in activity {
            let segments = (line["segments"] as? [[String: Any]]) ?? []
            XCTAssertEqual(segments.count, 1, "\(line["id"] ?? "?")")
            XCTAssertEqual(segments.first?["state"] as? String, "idle", "no work is drawn that nobody saw")
            XCTAssertEqual(segments.first?["from"] as? String, opened, "and nothing is drawn across the time the app was away")
            XCTAssertTrue(segments.first?["to"] is NSNull)
        }
        XCTAssertEqual(activity.first { $0["id"] as? String == "busy" }?["project"] as? String, "wm-demo")
        // The card of a session in the state it was left in says how long it has really been so.
        let after = try await session("agent/grok/resting")
        XCTAssertEqual(after?["state_since"] as? String, resting?["state_since"] as? String)

        // What it does next follows on from there.
        try await send("POST", "/hooks/claude/turn", ["session_id": "busy", "hook_event_name": "UserPromptSubmit"])
        let later = (try await state()["activity"] as? [[String: Any]])?.first { $0["id"] as? String == "busy" }
        let segments = (later?["segments"] as? [[String: Any]]) ?? []
        XCTAssertEqual(segments.compactMap { $0["state"] as? String }, ["idle", "running"])
        XCTAssertEqual(segments.first?["to"] as? String, SavedSessionsTests.iso.string(from: clock.now))
    }

    func testProgressCanWaitButAStateOrTerminalChangeCannot() {
        let time = clock.now
        let saved = SavedSession(id: "a", agent: "codex", state: "running", startedAt: time, updatedAt: time, lastHeard: time)
        var next = saved
        next.updatedAt = time.addingTimeInterval(1)
        next.lastHeard = time.addingTimeInterval(2)
        next.contextPct = 21
        next.costUSD = 0.5
        next.linesAdded = 8
        next.linesRemoved = 3
        XCTAssertNotEqual(next, saved)
        XCTAssertEqual(next.withoutProgress, saved.withoutProgress)
        next.terminal = ["tty": "/dev/ttys003"]
        XCTAssertNotEqual(next.withoutProgress, saved.withoutProgress)
        next.terminal = [:]
        next.state = "needs_input"
        XCTAssertNotEqual(next.withoutProgress, saved.withoutProgress)
    }

    func testSnapshotRefreshesTallyAtMidnightWithoutAnEvent() async throws {
        let before = try await state()
        func day(_ state: [String: Any]) -> String? {
            let tally = state["tally"] as? [String: Any]
            return (tally?["days"] as? [[String: Any]])?.last?["day"] as? String
        }
        XCTAssertEqual(day(before), Tally.day(clock.now))
        clock.advance(86400)
        let after = try await state()
        XCTAssertEqual(day(after), Tally.day(clock.now))
        XCTAssertNotEqual(day(before), day(after))
    }

    // MARK: the file by itself

    func testWhatIsWrittenIsWhatIsReadBack() throws {
        var session = SavedSession(id: "s1", agent: "claude", state: "completed", startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                   updatedAt: Date(timeIntervalSince1970: 1_800_000_050), lastHeard: Date(timeIntervalSince1970: 1_800_000_060.5))
        session.cwd = "/Users/example/code/wm-demo"
        session.model = "Opus"
        session.stateSince = Date(timeIntervalSince1970: 1_800_000_040)
        session.terminal = ["program": "iTerm.app", "tty": "/dev/ttys001", "session": "w1t0p0"]
        session.hasStatusLine = true
        session.keepsQuiet = true
        session.putAway = true
        session.interrupted = true
        session.endedAt = Date(timeIntervalSince1970: 1_800_000_055)
        session.endLingers = 20
        session.turnEndedAt = Date(timeIntervalSince1970: 1_800_000_045)
        session.contextPct = 61.5
        session.costUSD = 3.75
        session.linesAdded = 40
        session.linesRemoved = 9
        let bare = SavedSession(id: "s2", agent: "my-agent", state: "idle", startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                updatedAt: Date(timeIntervalSince1970: 1_800_000_000), lastHeard: Date(timeIntervalSince1970: 1_800_000_000))
        let data = try XCTUnwrap(SavedSession.data([session, bare], at: Date(timeIntervalSince1970: 1_800_000_100)))
        XCTAssertEqual(SavedSession.read(data), [session, bare])
        XCTAssertTrue(SavedSession.read(nil).isEmpty)

        // No more than the limit, in or out.
        let many = (0..<(SavedSession.most + 50)).map { SavedSession(id: "s\($0)", agent: "claude", state: "idle", startedAt: bare.startedAt, updatedAt: bare.updatedAt, lastHeard: bare.lastHeard) }
        XCTAssertEqual(SavedSession.read(SavedSession.data(many, at: bare.startedAt)).count, SavedSession.most)
    }

    func testTheFileIsItsOwnersAloneAndReplacedWhole() throws {
        bus.stop()
        bus = nil
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Even over a file that anyone could read.
        try Data("old".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertTrue(SavedSession.write(Data("new".utf8), to: file))
        XCTAssertEqual(try mode(), 0o600)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "new")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["sessions.json"])
        // A folder that is not there yet is made; one that cannot be written to is no failure.
        XCTAssertTrue(SavedSession.write(Data("deep".utf8), to: folder.appendingPathComponent("a/b/sessions.json")))
        XCTAssertFalse(SavedSession.write(Data("no".utf8), to: URL(fileURLWithPath: "/dev/null/sessions.json")))
    }
}
