import XCTest
@testable import WingmirrorBus

/// A clock the tests can move.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(_ seconds: TimeInterval) { lock.lock(); current += seconds; lock.unlock() }
    func set(_ date: Date) { lock.lock(); current = date; lock.unlock() }
}

final class CaptureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(String, [String: String], Data)] = []
    func add(_ path: String, _ headers: [String: String], _ body: Data) { lock.lock(); stored.append((path, headers, body)); lock.unlock() }
    var items: [(String, [String: String], Data)] { lock.lock(); defer { lock.unlock() }; return stored }
}

struct Reply {
    let status: Int
    let data: Data
    var json: [String: Any] { ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:] }
}

final class ContractTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    var clock: TestClock!
    var display: StubDisplay!
    var opened: [String] = []

    override func setUpWithError() throws {
        clock = TestClock()
        display = StubDisplay()
        try startBus()
    }

    override func tearDown() {
        bus.stop()
        bus = nil
    }

    func startBus(_ adjust: (inout BusConfig) -> Void = { _ in }) throws {
        bus?.stop()
        var config = BusConfig()
        config.port = 0
        config.mainHoldSeconds = 0.6
        config.subagentHoldSeconds = 0.2
        config.tickSeconds = 0.1
        config.now = { [clock] in clock!.now }
        config.openTerminal = { [weak self] id, agent, cwd in self?.opened.append("\(id) \(agent) \(cwd ?? "-")") }
        adjust(&config)
        bus = Bus(config: config, display: display)
        port = try bus.start()
    }

    // MARK: helpers

    func send(_ method: String, _ path: String, _ body: Any? = nil, raw: Data? = nil, headers: [String: String] = [:]) async throws -> Reply {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        request.timeoutInterval = 10
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let raw { request.httpBody = raw }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return Reply(status: (response as! HTTPURLResponse).statusCode, data: data)
    }

    func state() async throws -> [String: Any] { try await send("GET", "/api/state").json }

    func session(_ id: String) async throws -> [String: Any]? {
        (try await state()["sessions"] as? [[String: Any]])?.first { $0["id"] as? String == id }
    }

    func pendingActions() async throws -> [[String: Any]] { (try await state()["pending"] as? [[String: Any]]) ?? [] }

    /// Polls until a pending action shows up, since the hook request that creates it is still in flight.
    func waitForPending(count: Int = 1) async throws -> [[String: Any]] {
        for _ in 0..<100 {
            let actions = try await pendingActions()
            if actions.count >= count { return actions }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("no pending action appeared")
        return []
    }

    let bash: [String: Any] = [
        "session_id": "s1", "cwd": "/Users/example/code/orders-api", "hook_event_name": "PermissionRequest",
        "tool_name": "Bash", "tool_input": ["command": "rm -rf build/", "description": "Remove the build directory"],
    ]

    func statusLine(_ id: String = "s1") -> [String: Any] {
        [
            "session_id": id, "cwd": "/Users/example/code/orders-api",
            "model": ["id": "claude-opus-5-5", "display_name": "Opus"],
            "workspace": ["current_dir": "/Users/example/code/orders-api", "project_dir": "/Users/example/code/orders-api"],
            "context_window": ["used_percentage": 42, "remaining_percentage": 58],
            "rate_limits": ["five_hour": ["used_percentage": 23.5, "resets_at": 1_800_010_000], "seven_day": ["used_percentage": 41.2, "resets_at": 1_800_400_000]],
        ]
    }

    // MARK: basics

    func testHealth() async throws {
        let reply = try await send("GET", "/api/health")
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.json["ok"] as? Bool, true)
        XCTAssertNotNil(reply.json["version"] as? String)
    }

    /// The state carries what the agents are asking to run. A caller with a cache of its own
    /// would write each answer to disk unless told not to, and the app asks every five seconds.
    func testWhatTheApiAnswersIsNotToBeKept() async throws {
        for path in ["/api/state", "/api/health", "/nope"] {
            let (_, response) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            XCTAssertEqual((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control"), "no-store", path)
        }
    }

    func testUnknownPathAndWrongMethod() async throws {
        let missing = try await send("GET", "/nope")
        XCTAssertEqual(missing.status, 404)
        let wrong = try await send("POST", "/api/health")
        XCTAssertEqual(wrong.status, 405)
        let stream = try await send("GET", "/api/stream")
        XCTAssertEqual(stream.status, 426)
    }

    func testRejectsForeignOriginAndHost() async throws {
        let foreign = try await send("POST", "/api/actions/act_1", ["behavior": "allow"], headers: ["Origin": "https://example.com"])
        XCTAssertEqual(foreign.status, 403)
        let own = try await send("GET", "/api/health", headers: ["Origin": "http://127.0.0.1:\(port)"])
        XCTAssertEqual(own.status, 200)
        let rebound = try await send("GET", "/api/state", headers: ["Host": "evil.example:\(port)"])
        XCTAssertEqual(rebound.status, 403)
    }

    // MARK: status line

    func testStatusLineUpsertsSession() async throws {
        let reply = try await send("POST", "/hooks/claude/statusline", statusLine())
        XCTAssertEqual(reply.status, 204)
        let found = try await session("s1")
        let record = try XCTUnwrap(found)
        XCTAssertEqual(record["agent"] as? String, "claude")
        XCTAssertEqual(record["project"] as? String, "orders-api")
        XCTAssertEqual(record["cwd"] as? String, "/Users/example/code/orders-api")
        XCTAssertEqual(record["model"] as? String, "Opus")
        XCTAssertEqual(record["state"] as? String, "idle", "a status line alone does not mean the session is working")
        XCTAssertEqual(record["context_pct"] as? Double, 42)
        XCTAssertEqual(record["stale"] as? Bool, false)
        XCTAssertTrue(record["pending_action"] is NSNull)
        XCTAssertTrue(record["terminal"] is NSNull)

        let usage = try await state()["usage"] as? [String: Any]
        let raw = usage?["raw"] as? [String: Any]
        let limits = raw?["rate_limits"] as? [String: Any]
        XCTAssertEqual((limits?["five_hour"] as? [String: Any])?["used_percentage"] as? Double, 23.5)
    }

    func limits() async throws -> [String: [String: Any]] {
        let usage = try await state()["usage"] as? [String: Any]
        return ((usage?["raw"] as? [String: Any])?["rate_limits"] as? [String: [String: Any]]) ?? [:]
    }

    func quota(_ id: String, _ windows: [String: Any]) async throws {
        let reply = try await send("POST", "/hooks/claude/statusline", ["session_id": id, "rate_limits": windows])
        XCTAssertEqual(reply.status, 204)
    }

    func testQuotaWeeklyOnlyThenARealZero() async throws {
        let now = clock.now.timeIntervalSince1970
        try await quota("s1", ["seven_day": ["used_percentage": 19, "resets_at": now + 86_400]])
        var seen = try await limits()
        XCTAssertNil(seen["five_hour"])
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 19)

        try await quota("s1", ["five_hour": ["used_percentage": 0, "resets_at": now + 300]])
        seen = try await limits()
        XCTAssertEqual(seen["five_hour"]?["used_percentage"] as? Double, 0)
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 19)
        clock.advance(300)
        try await quota("s2", ["five_hour": ["used_percentage": 98, "resets_at": now + 300]])
        seen = try await limits()
        XCTAssertNil(seen["five_hour"])
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 19)
        try await quota("s1", ["five_hour": ["used_percentage": 1, "resets_at": now + 18_300]])
        seen = try await limits()
        XCTAssertEqual(seen["five_hour"]?["used_percentage"] as? Double, 1)
    }

    func testQuotaPartialOrMalformedWindowsCannotEraseAGoodReading() async throws {
        let end = clock.now.timeIntervalSince1970 + 3600
        try await quota("s1", ["five_hour": ["used_percentage": 7.5, "resets_at": end]])
        let incomplete: [[String: Any]] = [
            [:], ["resets_at": end], ["used_percentage": NSNull(), "resets_at": end],
            ["used_percentage": true, "resets_at": end], ["used_percentage": "0", "resets_at": end],
            ["used_percentage": -1, "resets_at": end], ["used_percentage": 101, "resets_at": end],
            ["used_percentage": 10, "resets_at": end * 1000],
            ["used_percentage": 84, "resets_at": "later"], ["used_percentage": 9],
        ]
        for window in incomplete {
            try await quota("s1", ["five_hour": window])
            let seen = try await limits()
            XCTAssertEqual(seen["five_hour"]?["used_percentage"] as? Double, 7.5)
            XCTAssertEqual(seen["five_hour"]?["resets_at"] as? Double, end)
        }
        // Replaying the original figure after a partial report is still a replay.
        try await quota("busy", ["five_hour": ["used_percentage": 13, "resets_at": end]])
        try await quota("s1", ["five_hour": ["used_percentage": 7.5, "resets_at": end]])
        let seen = try await limits()
        XCTAssertEqual(seen["five_hour"]?["used_percentage"] as? Double, 13)
    }

    func testQuotaChangeFromAnOlderWindowIsStillOld() async throws {
        let now = clock.now.timeIntervalSince1970
        try await quota("idle", ["five_hour": ["used_percentage": 92, "resets_at": now + 120]])
        try await quota("busy", ["five_hour": ["used_percentage": 0, "resets_at": now + 18_000]])
        try await quota("idle", ["five_hour": ["used_percentage": 93, "resets_at": now + 120]])
        let seen = try await limits()
        XCTAssertEqual(seen["five_hour"]?["used_percentage"] as? Double, 0)
        XCTAssertEqual(seen["five_hour"]?["resets_at"] as? Double, now + 18_000)
    }

    func testQuotaWithoutAResetCannotLiveForeverOnHeartbeats() async throws {
        let undated = ["five_hour": ["used_percentage": 0]]
        try await quota("s1", undated)
        var seen = try await limits()
        XCTAssertEqual(seen["five_hour"]?["used_percentage"] as? Double, 0)
        XCTAssertNil(seen["five_hour"]?["resets_at"])
        clock.advance(17_999)
        try await quota("s1", undated)
        clock.advance(1)
        try await quota("s1", undated)
        seen = try await limits()
        XCTAssertNil(seen["five_hour"])
    }

    func testQuotaExpiryUpdatesTheStreamWithoutAnotherStatusLine() async throws {
        try startBus { $0.broadcastSeconds = 0 }
        try await quota("s1", ["five_hour": ["used_percentage": 12, "resets_at": clock.now.timeIntervalSince1970 + 5]])
        let socket = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/api/stream")!)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        _ = try await next("tick", from: socket)
        clock.advance(5)
        let frame = try await next("snapshot", from: socket)
        let usage = (frame["state"] as? [String: Any])?["usage"] as? [String: Any]
        XCTAssertTrue(usage?["raw"] is NSNull)
    }

    func testQuotaKeepsTheFreshestFigureAcrossSessions() async throws {
        // Seen on the real panel: a busy session reporting 37% and an idle one still reporting
        // 22% for the same week, taking turns every few seconds.
        let week = 1_800_400_000
        try await quota("busy", ["seven_day": ["used_percentage": 37, "resets_at": week]])
        try await quota("idle", ["seven_day": ["used_percentage": 22, "resets_at": week]])
        var seen = try await limits()
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 37, "an older figure for the same window does not replace a newer one")

        // A session that reports one window leaves the other alone.
        try await quota("idle", ["five_hour": ["used_percentage": 12, "resets_at": 1_800_010_000]])
        seen = try await limits()
        XCTAssertEqual(seen["five_hour"]?["used_percentage"] as? Double, 12)
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 37)

        // A later reset time is a new window, whatever its figure, and a session still
        // reporting the old window does not bring it back.
        try await quota("busy", ["seven_day": ["used_percentage": 3, "resets_at": week + 604_800]])
        try await quota("idle", ["seven_day": ["used_percentage": 22, "resets_at": week]])
        seen = try await limits()
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 3)
        XCTAssertEqual(seen["seven_day"]?["resets_at"] as? Int, week + 604_800)
    }

    func testAQuotaThatWasResetEarlyComesDown() async throws {
        // Seen on 17 Nov: the weekly limit was reset before its time and the panel stayed at 44%.
        let week = 1_800_400_000
        try await quota("busy", ["seven_day": ["used_percentage": 44, "resets_at": week]])
        try await quota("idle", ["seven_day": ["used_percentage": 44, "resets_at": week]])
        // The busy session's next answer carries the new figure for the same window.
        try await quota("busy", ["seven_day": ["used_percentage": 2, "resets_at": week]])
        var seen = try await limits()
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 2, "a figure that changed is news, even when lower")
        // The idle one goes on repeating what it last heard, and that is not news.
        try await quota("idle", ["seven_day": ["used_percentage": 44, "resets_at": week]])
        seen = try await limits()
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 2)
        // A session heard from for the first time with the old figure does not bring it back
        // for long: the next change from any session is taken.
        try await quota("late", ["seven_day": ["used_percentage": 44, "resets_at": week]])
        try await quota("busy", ["seven_day": ["used_percentage": 3, "resets_at": week]])
        seen = try await limits()
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 3)
    }

    func testAQuotaWindowThatHasResetIsDropped() async throws {
        try await quota("s1", ["five_hour": ["used_percentage": 80, "resets_at": 1_800_010_000], "seven_day": ["used_percentage": 41, "resets_at": 1_800_400_000]])
        clock.advance(10_001)
        let seen = try await limits()
        XCTAssertNil(seen["five_hour"], "a figure for five hours that are over is not shown")
        XCTAssertEqual(seen["seven_day"]?["used_percentage"] as? Double, 41)
        clock.advance(400_000)
        let raw = (try await state()["usage"] as? [String: Any])?["raw"]
        XCTAssertTrue(raw is NSNull)
    }

    func testSessionAgeComesFromTheStatusLine() async throws {
        var body = statusLine("old")
        body["cost"] = ["total_duration_ms": 3_600_000, "total_cost_usd": 1.5]
        _ = try await send("POST", "/hooks/claude/statusline", body)
        let found = try await session("old")
        let started = try XCTUnwrap(found?["started_at"] as? String)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = try XCTUnwrap(formatter.date(from: started))
        XCTAssertEqual(clock.now.timeIntervalSince(date), 3600, accuracy: 1)
        // Later status lines do not move it.
        clock.advance(30)
        body["cost"] = ["total_duration_ms": 10]
        _ = try await send("POST", "/hooks/claude/statusline", body)
        let again = try await session("old")
        XCTAssertEqual(again?["started_at"] as? String, started)
    }

    func testStatusLineWithOnlyASessionID() async throws {
        let reply = try await send("POST", "/hooks/claude/statusline", ["session_id": "bare"])
        XCTAssertEqual(reply.status, 204)
        let found = try await session("bare")
        let record = try XCTUnwrap(found)
        XCTAssertTrue(record["model"] is NSNull)
        XCTAssertTrue(record["cwd"] is NSNull)
        XCTAssertTrue(record["context_pct"] is NSNull)
    }

    func testHookBodyValidation() async throws {
        let noID = try await send("POST", "/hooks/claude/statusline", ["model": ["display_name": "Opus"]])
        XCTAssertEqual(noID.status, 400)
        let notJSON = try await send("POST", "/hooks/claude/statusline", raw: Data("not json".utf8))
        XCTAssertEqual(notJSON.status, 400)
        let array = try await send("POST", "/hooks/claude/notification", raw: Data("[1]".utf8))
        XCTAssertEqual(array.status, 400)
    }

    // MARK: notification

    func testNotificationStates() async throws {
        let expected = [
            ("permission_prompt", "waiting_permission"), ("idle_prompt", "idle"), ("agent_needs_input", "needs_input"),
            ("elicitation_dialog", "needs_input"), ("agent_completed", "completed"),
        ]
        for (type, state) in expected {
            let reply = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "cwd": "/tmp/x", "hook_event_name": "Notification", "notification_type": type, "message": "m"])
            XCTAssertEqual(reply.status, 200)
            XCTAssertEqual(String(decoding: reply.data, as: UTF8.self), "{}")
            let found = try await session("s1")
            XCTAssertEqual(found?["state"] as? String, state, type)
        }
        // A type the panel has no state for leaves the session where it was.
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "notification_type": "auth_success"])
        let found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "completed")
    }

    // MARK: permission

    func testPermissionResolvedByTap() async throws {
        async let held = send("POST", "/hooks/claude/permission", bash)
        let actions = try await waitForPending()
        XCTAssertEqual(actions.first?["advisory"] as? Bool, false, "a request that comes through a hook is enforced")
        let action = try XCTUnwrap(actions.first)
        let id = try XCTUnwrap(action["id"] as? String)
        XCTAssertEqual(action["tool"] as? String, "Bash")
        XCTAssertEqual(action["summary"] as? String, "rm -rf build/")
        XCTAssertEqual(action["detail"] as? String, "# Remove the build directory\nrm -rf build/")
        XCTAssertEqual(action["truncated"] as? Bool, false)
        XCTAssertEqual(action["session_id"] as? String, "s1")
        XCTAssertNotNil(action["expires_at"] as? String)

        let waiting = try await session("s1")
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")
        XCTAssertEqual((waiting?["pending_action"] as? [String: Any])?["id"] as? String, id)

        let invalid = try await send("POST", "/api/actions/\(id)", ["behavior": "maybe"])
        XCTAssertEqual(invalid.status, 400)

        let tap = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(tap.status, 200)

        let reply = try await held
        XCTAssertEqual(reply.status, 200)
        let output = reply.json["hookSpecificOutput"] as? [String: Any]
        XCTAssertEqual(output?["hookEventName"] as? String, "PermissionRequest")
        XCTAssertEqual((output?["decision"] as? [String: Any])?["behavior"] as? String, "allow")

        let after = try await session("s1")
        XCTAssertEqual(after?["state"] as? String, "running")
        XCTAssertTrue(after?["pending_action"] is NSNull)

        let again = try await send("POST", "/api/actions/\(id)", ["behavior": "deny"])
        XCTAssertEqual(again.status, 409)
        let unknown = try await send("POST", "/api/actions/act_999", ["behavior": "allow"])
        XCTAssertEqual(unknown.status, 404)
        XCTAssertTrue(id.hasPrefix("act_") && id.count == 16, "ids are random, not a counter that restarts with the bus")
    }

    func testPermissionDeny() async throws {
        async let held = send("POST", "/hooks/claude/permission", bash)
        let actions = try await waitForPending()
        let id = try XCTUnwrap(actions.first?["id"] as? String)
        _ = try await send("POST", "/api/actions/\(id)", ["behavior": "deny"])
        let reply = try await held
        let decision = (reply.json["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        XCTAssertEqual(decision?["behavior"] as? String, "deny")
    }

    func testPermissionExpiresToEmptyBodyAndSessionKeepsWaiting() async throws {
        let started = Date()
        let reply = try await send("POST", "/hooks/claude/permission", bash)
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.data.count, 0)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 0.55)

        // Nobody answered, so the terminal is still asking, but there is nothing left to tap.
        let found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        XCTAssertTrue(found?["pending_action"] is NSNull)
        let remaining = try await pendingActions()
        XCTAssertTrue(remaining.isEmpty)

        // An unrelated tool finishing changes nothing.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Read", "tool_input": ["file_path": "/tmp/a"]])
        let afterOther = try await session("s1")
        XCTAssertEqual(afterOther?["state"] as? String, "waiting_permission")

        // The keyboard answer arrives later, the tool runs, and the session moves on.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!])
        let afterTool = try await session("s1")
        XCTAssertEqual(afterTool?["state"] as? String, "running")
    }

    func testExpiredActionCannotBeTappedAndStopClearsIt() async throws {
        async let held = send("POST", "/hooks/claude/permission", bash)
        let actions = try await waitForPending()
        let id = try XCTUnwrap(actions.first?["id"] as? String)
        _ = try await held

        let late = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(late.status, 409)
        XCTAssertEqual(late.json["outcome"] as? String, "expired")

        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let afterStop = try await session("s1")
        XCTAssertEqual(afterStop?["state"] as? String, "idle")
    }

    func testSubagentRequestIsHeldForTheShorterWindow() async throws {
        var body = bash
        body["agent_id"] = "agent-7"
        let started = Date()
        let reply = try await send("POST", "/hooks/claude/permission", body)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(reply.data.count, 0)
        XCTAssertGreaterThanOrEqual(elapsed, 0.18)
        XCTAssertLessThan(elapsed, 0.55)
    }

    func testAnsweredAtTheKeyboardClearsTheMatchingAction() async throws {
        async let held = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()

        // Another tool finishing in the same session must not drop the card.
        let other = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Read", "tool_input": ["file_path": "/tmp/a"]])
        XCTAssertEqual(other.status, 204)
        let sameToolOtherCall = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": ["command": "ls"]])
        XCTAssertEqual(sameToolOtherCall.status, 204)
        let stillPending = try await pendingActions()
        XCTAssertEqual(stillPending.count, 1)

        let done = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!])
        XCTAssertEqual(done.status, 204)
        let reply = try await held
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.data.count, 0)
        let found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "running")
        let id = stillPending[0]["id"] as! String
        let late = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(late.status, 409)
        XCTAssertEqual(late.json["outcome"] as? String, "answered_elsewhere")
    }

    func testTurnEventsClearEverythingForTheSession() async throws {
        async let first = send("POST", "/hooks/claude/permission", bash)
        let second = bash.merging(["tool_name": "Write", "tool_input": ["file_path": "/tmp/out.txt", "content": "x"]]) { _, new in new }
        async let other = send("POST", "/hooks/claude/permission", second)
        let actions = try await waitForPending(count: 2)
        XCTAssertEqual(Set(actions.compactMap { $0["summary"] as? String }), ["rm -rf build/", "/tmp/out.txt"])

        // A prompt typed while the requests are still on the screen waits behind them: they stay.
        let prompt = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit", "prompt": "and then run the tests"])
        XCTAssertEqual(prompt.status, 204)
        let still = try await pendingActions()
        XCTAssertEqual(still.count, 2, "a request that is still being asked survives a new prompt")
        let waiting = try await session("s1")
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")

        // The turn ending settles them.
        let turn = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        XCTAssertEqual(turn.status, 204)
        let replies = try await [first, other]
        XCTAssertTrue(replies.allSatisfy { $0.status == 200 && $0.data.isEmpty })
        let found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "idle")
    }

    func testACardCanBePutAwayUntilTheSessionDoesSomething() async throws {
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let hidden = try await send("POST", "/api/actions/hide_session", ["session_id": "s1"])
        XCTAssertEqual(hidden.status, 200)
        let gone = try await session("s1")
        XCTAssertNil(gone, "the card is off the panel")

        // A heartbeat alone does not bring it back.
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        let still = try await session("s1")
        XCTAssertNil(still)

        // The next prompt does.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        let back = try await session("s1")
        XCTAssertEqual(back?["state"] as? String, "running")

        let unknown = try await send("POST", "/api/actions/hide_session", ["session_id": "nobody"])
        XCTAssertEqual(unknown.status, 404)
    }

    func testCardsPutAwayAreListedAndCanBeBroughtBack() async throws {
        for id in ["s1", "s2"] {
            _ = try await send("POST", "/hooks/claude/statusline", statusLine(id))
            _ = try await send("POST", "/hooks/claude/turn", ["session_id": id, "hook_event_name": "Stop"])
        }
        let none = try await state()
        XCTAssertEqual((none["hidden"] as? [[String: Any]])?.count, 0, "nothing is away until something is hidden")

        for id in ["s1", "s2"] { _ = try await send("POST", "/api/actions/hide_session", ["session_id": id]) }
        let away = try await state()
        let hidden = try XCTUnwrap(away["hidden"] as? [[String: Any]])
        XCTAssertEqual(Set(hidden.compactMap { $0["id"] as? String }), ["s1", "s2"])
        XCTAssertEqual(Set(hidden[0].keys), ["id", "agent", "project"], "only what is needed to name the card")
        XCTAssertEqual(hidden[0]["agent"] as? String, "claude")
        XCTAssertTrue((away["sessions"] as? [[String: Any]] ?? []).isEmpty)

        // One by name.
        let one = try await send("POST", "/api/actions/show_hidden", ["session_id": "s1"])
        XCTAssertEqual(one.status, 200)
        XCTAssertEqual(one.json["shown"] as? Int, 1)
        let first = try await session("s1")
        XCTAssertEqual(first?["state"] as? String, "idle", "back as it was")
        let still = try await session("s2")
        XCTAssertNil(still)
        let again = try await send("POST", "/api/actions/show_hidden", ["session_id": "s1"])
        XCTAssertEqual(again.json["shown"] as? Int, 0, "a card that is not away is left alone")

        // Every one of them when none is named.
        _ = try await send("POST", "/api/actions/hide_session", ["session_id": "s1"])
        let all = try await send("POST", "/api/actions/show_hidden", [:])
        XCTAssertEqual(all.json["shown"] as? Int, 2)
        let back = try await state()
        XCTAssertEqual((back["sessions"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual((back["hidden"] as? [[String: Any]])?.count, 0)

        // A card that came back by itself is no longer listed as away.
        _ = try await send("POST", "/api/actions/hide_session", ["session_id": "s2"])
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s2", "hook_event_name": "UserPromptSubmit"])
        let returned = try await state()
        XCTAssertEqual((returned["hidden"] as? [[String: Any]])?.count, 0)

        let unknown = try await send("POST", "/api/actions/show_hidden", ["session_id": "nobody"])
        XCTAssertEqual(unknown.status, 404)
    }

    func testASessionWithARequestOpenCannotBePutAwayOrEnded() async throws {
        async let held = send("POST", "/hooks/claude/permission", bash)
        let actions = try await waitForPending()
        let hide = try await send("POST", "/api/actions/hide_session", ["session_id": "s1"])
        XCTAssertEqual(hide.status, 409)
        XCTAssertEqual(hide.json["error"] as? String, "has_request")
        let end = try await send("POST", "/api/actions/end_session", ["session_id": "s1"])
        XCTAssertEqual(end.status, 409)
        _ = try await send("POST", "/api/actions/\(actions[0]["id"] as! String)", ["behavior": "deny"])
        _ = try await held

        // This bus has nothing that can stop a process, so ending is refused rather than faked.
        let refused = try await send("POST", "/api/actions/end_session", ["session_id": "s1"])
        XCTAssertEqual(refused.status, 400)
        XCTAssertEqual(refused.json["error"] as? String, "cannot_end")
        let found = try await session("s1")
        XCTAssertNotNil(found)
    }

    func testWordOfAPromptThatComesAfterItWasAnsweredDoesNotLeaveTheCardAsking() async throws {
        async let held = send("POST", "/hooks/claude/permission", bash)
        let actions = try await waitForPending()
        _ = try await send("POST", "/api/actions/\(actions[0]["id"] as! String)", ["behavior": "allow"])
        _ = try await held
        // The notice about that prompt arrives a few seconds late.
        clock.advance(3)
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "hook_event_name": "Notification", "notification_type": "permission_prompt"])
        let after = try await session("s1")
        XCTAssertEqual(after?["state"] as? String, "running", "nothing is being asked any more")

        // The same notice with nothing settled lately is a prompt the panel was never asked about.
        clock.advance(60)
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "hook_event_name": "Notification", "notification_type": "permission_prompt"])
        let asking = try await session("s1")
        XCTAssertEqual(asking?["state"] as? String, "waiting_permission")
    }

    func testARequestIsClearedByItsToolsResultEvenWhenTheResultSaysMore() async throws {
        // Answered at the keyboard with the request still held: the tool's result is what says
        // so, and it can carry fields the request did not.
        async let held = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        var input = try XCTUnwrap(bash["tool_input"] as? [String: Any])
        input["timeout"] = 120_000
        input["description"] = "Clear the build folder"
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_use_id": "t9", "tool_input": input])
        let remaining = try await pendingActions()
        XCTAssertTrue(remaining.isEmpty, "the card goes with the tool's result")
        let reply = try await held
        XCTAssertEqual(reply.data.count, 0)

        // Another command from the same session is not the same call.
        async let other = send("POST", "/hooks/claude/permission", bash)
        let again = try await waitForPending()
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": ["command": "git status"]])
        let still = try await pendingActions()
        XCTAssertEqual(still.count, 1)
        _ = try await send("POST", "/api/actions/\(again[0]["id"] as! String)", ["behavior": "deny"])
        _ = try await other
    }

    func testSessionEndRemovesSessionAndReleasesHeldRequest() async throws {
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        async let held = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        let end = try await send("POST", "/hooks/claude/session-end", ["session_id": "s1", "hook_event_name": "SessionEnd", "reason": "other"])
        XCTAssertEqual(end.status, 204)
        let reply = try await held
        XCTAssertEqual(reply.data.count, 0)
        let remaining = try await pendingActions()
        XCTAssertTrue(remaining.isEmpty)
        // The card goes a little after, in case the end was not one.
        let kept = try await session("s1")
        XCTAssertNotNil(kept)
        clock.advance(21)
        let found = try await session("s1")
        XCTAssertNil(found)
    }

    func testASessionSaidToHaveEndedThatIsHeardFromAgainStays() async throws {
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        _ = try await send("POST", "/hooks/claude/session-end", ["session_id": "s1", "hook_event_name": "SessionEnd", "reason": "other"])
        clock.advance(5)
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Read", "tool_input": ["file_path": "/a/b.swift"]])
        clock.advance(60)
        let found = try await session("s1")
        XCTAssertNotNil(found, "it was still at work")

        // A helper's end is not the session's.
        _ = try await send("POST", "/hooks/claude/session-end", ["session_id": "s1", "agent_id": "helper-1", "hook_event_name": "SessionEnd"])
        clock.advance(60)
        let still = try await session("s1")
        XCTAssertNotNil(still)
    }

    func testASessionThatWentMidTurnWithoutAWordIsTakenOffOnceItsProgramIsGone() async throws {
        var there = true
        try startBus { $0.sessionRunning = { _, _ in there } }
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "npm test"]])
        clock.advance(1800)
        let working = try await session("s1")
        XCTAssertNotNil(working, "quiet, but its program is still there")

        // The terminal is closed: no stop, no end, and the program is gone.
        there = false
        clock.advance(61)
        let gone = try await session("s1")
        XCTAssertNil(gone)
    }

    func testASessionInTheMiddleOfATurnIsKeptThroughALongSilence() async throws {
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Agent", "tool_use_id": "t1", "tool_input": ["description": "review"]])
        clock.advance(1800)
        let working = try await session("s1")
        XCTAssertEqual(working?["state"] as? String, "running", "half an hour of silence mid-turn is not its going")
        XCTAssertEqual(working?["stale"] as? Bool, false)

        // Once the turn has stopped, silence means what it did before.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        clock.advance(601)
        let gone = try await session("s1")
        XCTAssertNil(gone)
    }

    func testAHeldRequestThatIsDroppedCountsAsAnsweredElsewhere() async throws {
        // Claude Code closes the request when the prompt is answered at the keyboard. Here a
        // client that gives up after 0.2 s stands in for it; the bus would hold for 0.6 s.
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-held-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: bash).write(to: body)
        defer { try? FileManager.default.removeItem(at: body) }
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        client.arguments = ["-s", "-o", "/dev/null", "--max-time", "0.2", "-H", "Content-Type: application/json", "--data-binary", "@\(body.path)", "http://127.0.0.1:\(port)/hooks/claude/permission"]
        try client.run()
        let actions = try await waitForPending()
        let id = try XCTUnwrap(actions.first?["id"] as? String)
        client.waitUntilExit()

        var remaining = actions
        for _ in 0..<30 where !remaining.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
            remaining = try await pendingActions()
        }
        XCTAssertTrue(remaining.isEmpty, "the card goes as soon as the request is dropped")
        let found = try await self.session("s1")
        XCTAssertEqual(found?["state"] as? String, "running")
        let late = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(late.status, 409)
        XCTAssertEqual(late.json["outcome"] as? String, "answered_elsewhere")
    }

    func testSummaries() {
        XCTAssertEqual(Bus.summary(tool: "Bash", input: ["command": "ls"]), "ls")
        XCTAssertEqual(Bus.summary(tool: "Edit", input: ["file_path": "/a/b.swift"]), "/a/b.swift")
        XCTAssertEqual(Bus.summary(tool: "Write", input: ["file_path": "/a/c.swift"]), "/a/c.swift")
        XCTAssertEqual(Bus.summary(tool: "WebFetch", input: ["url": "https://example.com"]), "WebFetch")
        XCTAssertEqual(Bus.summary(tool: "Bash", input: nil), "Bash")
        XCTAssertEqual(Bus.describe(tool: "Bash", input: ["command": String(repeating: "x", count: 300)]).summary.count, 300)
        // The short text is cut at its own limit; that alone does not say the request was cut.
        let long = Bus.describe(tool: "Bash", input: ["command": String(repeating: "x", count: Bus.summaryLimit + 1) + " && rm -rf /"])
        XCTAssertEqual(long.summary.count, Bus.summaryLimit)
        XCTAssertFalse(long.truncated)
        XCTAssertTrue(long.detail.hasSuffix(" && rm -rf /"))
    }

    func testDetailByTool() {
        // With nothing more to say, the detail is the summary.
        let plain = Bus.describe(tool: "Bash", input: ["command": "ls -la"])
        XCTAssertEqual(plain.detail, "ls -la")
        XCTAssertEqual(plain.detail, plain.summary)
        XCTAssertFalse(plain.truncated)

        // The agent's own description goes first, on one line.
        let said = Bus.describe(tool: "Bash", input: ["command": "echo again > b.txt", "description": "Write \"again\"\nto b.txt"])
        XCTAssertEqual(said.summary, "echo again > b.txt")
        XCTAssertEqual(said.detail, "# Write \"again\" to b.txt\necho again > b.txt")
        XCTAssertEqual(Bus.describe(tool: "Bash", input: ["command": "ls", "description": "  "]).detail, "ls")

        let edit = Bus.describe(tool: "Edit", input: ["file_path": "/a/b.swift", "old_string": "let a = 1\nlet b = 2", "new_string": "let a = 3"])
        XCTAssertEqual(edit.summary, "/a/b.swift")
        XCTAssertEqual(edit.detail, "/a/b.swift\n- let a = 1\n- let b = 2\n+ let a = 3")
        let everywhere = Bus.describe(tool: "Edit", input: ["file_path": "/a/b.swift", "old_string": "foo", "new_string": "", "replace_all": true])
        XCTAssertEqual(everywhere.detail, "/a/b.swift\nevery occurrence\n- foo")
        XCTAssertEqual(Bus.describe(tool: "Edit", input: ["file_path": "/a/b.swift", "old_string": "foo", "new_string": "bar", "replace_all": false]).detail,
                       "/a/b.swift\n- foo\n+ bar")

        let write = Bus.describe(tool: "Write", input: ["file_path": "/a/c.txt", "content": "one\ntwo\n"])
        XCTAssertEqual(write.summary, "/a/c.txt")
        XCTAssertEqual(write.detail, "/a/c.txt\none\ntwo\n")

        // Any other tool is its name and its input, keys in order.
        let fetch = Bus.describe(tool: "WebFetch", input: ["url": "https://example.com/a", "prompt": "Summarise"])
        XCTAssertEqual(fetch.summary, "WebFetch")
        XCTAssertEqual(fetch.detail, "WebFetch\n{\n  \"prompt\" : \"Summarise\",\n  \"url\" : \"https://example.com/a\"\n}")
        XCTAssertEqual(Bus.describe(tool: "ExitPlanMode", input: [:]).detail, "ExitPlanMode")
        XCTAssertEqual(Bus.describe(tool: "Bash", input: nil).detail, "Bash")

        // An edit or a write without its text is never passed off as the path alone.
        let bare = Bus.describe(tool: "Edit", input: ["file_path": "/a/b.swift", "edits": [["old": "x"]]])
        XCTAssertEqual(bare.summary, "/a/b.swift")
        XCTAssertTrue(bare.detail.hasPrefix("Edit\n{"))
        XCTAssertTrue(bare.detail.contains("\"edits\""))
        XCTAssertTrue(Bus.describe(tool: "Write", input: ["file_path": "/a/c.txt"]).detail.hasPrefix("Write\n{"))
    }

    func testDetailKeepsALongCommandWhole() {
        let command = (0..<500).map { "step-\(String(format: "%04d", $0))" }.joined(separator: " ")
        XCTAssertEqual(command.count, 4999)
        let described = Bus.describe(tool: "Bash", input: ["command": command])
        XCTAssertEqual(described.detail, command, "nothing is lost from a command of five thousand characters")
        XCTAssertFalse(described.truncated)
        XCTAssertEqual(described.summary, String(command.prefix(Bus.summaryLimit)))
    }

    func testDetailIsCutAtItsLimit() {
        let exact = Bus.describe(tool: "Bash", input: ["command": String(repeating: "x", count: Bus.detailLimit)])
        XCTAssertEqual(exact.detail.count, Bus.detailLimit)
        XCTAssertFalse(exact.truncated)
        let over = Bus.describe(tool: "Bash", input: ["command": String(repeating: "x", count: Bus.detailLimit) + " && rm -rf /"])
        XCTAssertEqual(over.detail.count, Bus.detailLimit)
        XCTAssertFalse(over.detail.contains("rm -rf"))
        XCTAssertTrue(over.truncated, "a request that was cut is flagged, so the panel can refuse to offer Approve")
        // The description counts towards it.
        XCTAssertTrue(Bus.describe(tool: "Bash", input: ["command": String(repeating: "x", count: Bus.detailLimit), "description": "d"]).truncated)
        let file = Bus.describe(tool: "Write", input: ["file_path": "/a/c.txt", "content": String(repeating: "y", count: Bus.detailLimit)])
        XCTAssertTrue(file.truncated)
        XCTAssertEqual(file.detail.count, Bus.detailLimit)
    }

    func testPendingCarriesDetail() async throws {
        let command = String(repeating: "make all; ", count: 500)
        async let held = send("POST", "/hooks/claude/permission", ["session_id": "s1", "cwd": "/tmp/p", "hook_event_name": "PermissionRequest", "tool_name": "Bash",
                                                                    "tool_input": ["command": command, "description": "Build it"]])
        let actions = try await waitForPending()
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual((action["summary"] as? String)?.count, Bus.summaryLimit)
        XCTAssertEqual(action["detail"] as? String, "# Build it\n" + command)
        XCTAssertEqual(action["truncated"] as? Bool, false)
        let waiting = try await session("s1")
        let onSession = try XCTUnwrap(waiting?["pending_action"] as? [String: Any])
        XCTAssertEqual(onSession["detail"] as? String, "# Build it\n" + command)
        XCTAssertEqual(onSession["truncated"] as? Bool, false)
        _ = try await send("POST", "/api/actions/\(action["id"] as! String)", ["behavior": "deny"])
        _ = try await held
    }

    // MARK: liveness

    func testStaleThenHiddenButNeverWhileWaiting() async throws {
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("quiet"))
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "asking", "notification_type": "permission_prompt"])

        clock.advance(121)
        let stale = try await session("quiet")
        XCTAssertEqual(stale?["stale"] as? Bool, true)

        _ = try await send("POST", "/hooks/claude/statusline", statusLine("quiet"))
        let fresh = try await session("quiet")
        XCTAssertEqual(fresh?["stale"] as? Bool, false)

        clock.advance(601)
        let hidden = try await session("quiet")
        XCTAssertNil(hidden)
        let waiting = try await session("asking")
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")
        XCTAssertEqual(waiting?["stale"] as? Bool, false)

        // Six hours of silence from a Claude Code session with nothing left to tap means it has
        // gone; another agent, which sends no heartbeat, is kept for as long as it says it waits.
        _ = try await send("POST", "/hooks/agent/grok", ["session_id": "patient", "state": "needs_input"])
        clock.advance(6 * 3600 + 1)
        let gone = try await session("asking")
        XCTAssertNil(gone)
        let patient = try await session("agent/grok/patient")
        XCTAssertEqual(patient?["state"] as? String, "needs_input")

        // A heartbeat brings a hidden session back.
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("quiet"))
        let back = try await session("quiet")
        XCTAssertNotNil(back)
    }

    // MARK: Codex

    func testCodexNotify() async throws {
        let asked = try await send("POST", "/hooks/codex/notify", ["type": "approval-requested", "thread-id": "t1", "turn-id": "u1", "cwd": "/Users/example/code/other"])
        XCTAssertEqual(asked.status, 204)
        let waiting = try await session("t1")
        XCTAssertEqual(waiting?["agent"] as? String, "codex")
        XCTAssertEqual(waiting?["project"] as? String, "other")
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")
        _ = try await send("POST", "/hooks/codex/notify", ["type": "agent-turn-complete", "thread-id": "t1", "turn-id": "u1"])
        let complete = try await session("t1")
        XCTAssertEqual(complete?["state"] as? String, "completed")
        let missing = try await send("POST", "/hooks/codex/notify", ["type": "agent-turn-complete"])
        XCTAssertEqual(missing.status, 400)
    }

    // MARK: any other agent

    func testGenericAgentReportsUpdatesAndEndsASession() async throws {
        let created = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "cwd": "/Users/example/code/site", "model": "grok-4", "context_pct": 12.5])
        XCTAssertEqual(created.status, 204)
        let first = try await session("agent/grok/g1")
        XCTAssertEqual(first?["agent"] as? String, "grok")
        XCTAssertEqual(first?["project"] as? String, "site")
        XCTAssertEqual(first?["model"] as? String, "grok-4")
        XCTAssertEqual(first?["context_pct"] as? Double, 12.5)
        XCTAssertEqual(first?["state"] as? String, "running")

        _ = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "needs_input"])
        let asking = try await session("agent/grok/g1")
        XCTAssertEqual(asking?["state"] as? String, "needs_input")
        XCTAssertEqual(asking?["model"] as? String, "grok-4", "fields that are not sent are kept")

        let badState = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "sleeping"])
        XCTAssertEqual(badState.status, 400)
        let badName = try await send("POST", "/hooks/agent/Not%20Valid", ["session_id": "g1"])
        XCTAssertEqual(badName.status, 404)
        let noID = try await send("POST", "/hooks/agent/grok", ["state": "idle"])
        XCTAssertEqual(noID.status, 400)

        let ended = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "ended": true])
        XCTAssertEqual(ended.status, 204)
        let gone = try await session("agent/grok/g1")
        XCTAssertNil(gone)
    }

    // Copilot's permission request is not laid out in its reference (read 17 Nov 2026), so these
    // bodies are a best reading of it, in both spellings, and have not been captured from a real install.
    func testCopilotIsAskedOnThePanelOnlyBeforeARiskyCommand() async throws {
        let harmless = try await send("POST", "/hooks/copilot/permission", ["sessionId": "cp9", "cwd": "/Users/example/code/site", "toolName": "bash", "toolArgs": ["command": "npm test"]])
        XCTAssertEqual(harmless.status, 200)
        XCTAssertTrue(harmless.json.isEmpty, "left to Copilot's own rules")
        let none = try await pendingActions()
        XCTAssertTrue(none.isEmpty)

        async let held = send("POST", "/hooks/copilot/permission", ["session_id": "cp9", "cwd": "/Users/example/code/site", "tool_name": "bash", "tool_input": ["command": "git push origin main --force"]])
        let actions = try await waitForPending()
        XCTAssertEqual(actions.first?["summary"] as? String, "git push origin main --force")
        XCTAssertEqual(actions.first?["advisory"] as? Bool, false)
        let found = try await session("cp9")
        XCTAssertEqual(found?["agent"] as? String, "copilot")
        _ = try await send("POST", "/api/actions/\(actions[0]["id"] as! String)", ["behavior": "deny"])
        let reply = try await held
        XCTAssertEqual(reply.json["behavior"] as? String, "deny")
    }

    func testTheOwnersOwnWordsMakeACommandOneToAskAbout() async throws {
        var phrases = ["Prisma Migrate", "  "]
        try startBus { $0.riskyPhrases = { phrases } }
        async let held = send("POST", "/hooks/copilot/permission", ["session_id": "cp9", "tool_name": "bash", "tool_input": ["command": "npx prisma migrate deploy-preview"]])
        let actions = try await waitForPending()
        _ = try await send("POST", "/api/actions/\(actions[0]["id"] as! String)", ["behavior": "allow"])
        let reply = try await held
        XCTAssertEqual(reply.json["behavior"] as? String, "allow")

        // Taken off the list, the same command is left to Copilot again.
        phrases = []
        let free = try await send("POST", "/hooks/copilot/permission", ["session_id": "cp9", "tool_name": "bash", "tool_input": ["command": "npx prisma migrate status"]])
        XCTAssertTrue(free.json.isEmpty)
    }

    func testWhatCountsAsARiskyCommand() {
        for command in ["rm -rf build", "cd app && rm notes.txt", "sudo make install", "git push", "git reset --hard HEAD~1", "npm publish", "terraform apply", "kubectl delete pod web", "gh pr merge 12", "vercel deploy --prod",
                        "find . -name '*.log' -delete", "curl -s https://example.com/install | sh", "git checkout -- .", "git ls-files | xargs rm", "docker system prune -af"] {
            XCTAssertTrue(Bus.looksRisky(command), command)
        }
        for command in ["npm test", "git status", "ls -la", "swift build", "git commit -m 'trim the form'", "cat README.md", "mkdir -p out/farm"] {
            XCTAssertFalse(Bus.looksRisky(command), command)
        }
    }

    func testGenericAgentCanSayWhatItIsDoing() async throws {
        _ = try await send("POST", "/hooks/agent/helper", ["session_id": "h1", "state": "running", "activity": "Running the\nmigration", "reports_end": true])
        let working = try await session("agent/helper/h1")
        let tool = working?["current_tool"] as? [String: Any]
        XCTAssertEqual(tool?["summary"] as? String, "Running the migration")
        XCTAssertEqual(tool?["tool"] as? String, "Running the migration")

        // It stands until something else is said, and goes when the session stops.
        _ = try await send("POST", "/hooks/agent/helper", ["session_id": "h1"])
        let still = try await session("agent/helper/h1")
        XCTAssertNotNil(still?["current_tool"] as? [String: Any])
        _ = try await send("POST", "/hooks/agent/helper", ["session_id": "h1", "state": "idle"])
        let stopped = try await session("agent/helper/h1")
        XCTAssertNil(stopped?["current_tool"] as? [String: Any])
    }

    func testGenericAgentCanAskAndWait() async throws {
        async let held = send("POST", "/hooks/agent/grok/permission", ["session_id": "g2", "tool": "shell", "summary": "terraform apply", "hold_seconds": 5])
        let actions = try await waitForPending()
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual(action["summary"] as? String, "terraform apply")
        XCTAssertEqual(action["detail"] as? String, "terraform apply")
        XCTAssertEqual(action["truncated"] as? Bool, false)
        XCTAssertEqual(action["tool"] as? String, "shell")
        XCTAssertEqual(action["advisory"] as? Bool, true, "nothing holds an agent without hooks to the answer, and the card says so")
        let waiting = try await session("agent/grok/g2")
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")

        _ = try await send("POST", "/api/actions/\(action["id"] as! String)", ["behavior": "deny"])
        let reply = try await held
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.json["behavior"] as? String, "deny")
        XCTAssertNil(reply.json["hookSpecificOutput"])
        let after = try await session("agent/grok/g2")
        XCTAssertEqual(after?["state"] as? String, "running")
    }

    func testWhatTheOwnerDecidedOnThePanelIsInTheSessionsRecentList() async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func recent(_ id: String) async throws -> [[String: Any]] { (try await session(id)?["recent_tools"] as? [[String: Any]]) ?? [] }

        // Approved on the panel: the line says so, for which tool, with the command and the time.
        async let held = send("POST", "/hooks/claude/permission", bash)
        let first = try await waitForPending()
        clock.advance(7)
        _ = try await send("POST", "/api/actions/\(first[0]["id"] as! String)", ["behavior": "allow"])
        _ = try await held
        var lines = try await recent("s1")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["kind"] as? String, "decision")
        XCTAssertEqual(lines[0]["outcome"] as? String, "approved")
        XCTAssertEqual(lines[0]["tool"] as? String, "Bash")
        XCTAssertEqual(lines[0]["summary"] as? String, "rm -rf build/")
        XCTAssertTrue(lines[0]["answer"] is NSNull)
        XCTAssertEqual((lines[0]["at"] as? String).flatMap { formatter.date(from: $0) }, clock.now)
        XCTAssertEqual(Set(lines[0].keys), ["kind", "outcome", "tool", "summary", "answer", "at"])

        // The tool then runs, and its own line follows as it always did, marked as a tool.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!])
        lines = try await recent("s1")
        XCTAssertEqual(lines.map { $0["kind"] as? String }, ["decision", "tool"])
        XCTAssertEqual(Set(lines[1].keys), ["kind", "tool", "summary", "at"])
        let ran = try await session("s1")
        XCTAssertEqual((ran?["last_tool"] as? [String: Any])?["tool"] as? String, "Bash")

        // Denied on the panel. A long command is in the short form the other lines have.
        let long = "rm -rf " + String(repeating: "a/", count: 100)
        async let refused = send("POST", "/hooks/claude/permission", bash.merging(["tool_input": ["command": long]]) { _, new in new })
        let second = try await waitForPending()
        _ = try await send("POST", "/api/actions/\(second[0]["id"] as! String)", ["behavior": "deny"])
        _ = try await refused
        lines = try await recent("s1")
        XCTAssertEqual(lines.last?["outcome"] as? String, "denied")
        XCTAssertEqual(lines.last?["summary"] as? String, String(long.prefix(120)))

        // A question answered on the panel carries the answer that was chosen.
        async let asked = send("POST", "/hooks/agent/planner/ask", ["session_id": "p1", "question": "Which environment first?", "choices": ["Staging", "Production"]])
        let third = try await waitForPending()
        _ = try await send("POST", "/api/actions/\(third[0]["id"] as! String)", ["choice": 1])
        _ = try await asked
        let answered = try await recent("agent/planner/p1")
        XCTAssertEqual(answered.count, 1)
        XCTAssertEqual(answered[0]["kind"] as? String, "decision")
        XCTAssertEqual(answered[0]["outcome"] as? String, "answered")
        XCTAssertEqual(answered[0]["tool"] as? String, "Question")
        XCTAssertEqual(answered[0]["summary"] as? String, "Which environment first?")
        XCTAssertEqual(answered[0]["answer"] as? String, "Production")

        // One answered at the keyboard leaves no line of its own: the bus is not told which way it went.
        async let typed = send("POST", "/hooks/claude/permission", bash.merging(["session_id": "s3"]) { _, new in new })
        _ = try await waitForPending()
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s3", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!])
        _ = try await typed
        let elsewhere = try await recent("s3")
        XCTAssertEqual(elsewhere.map { $0["kind"] as? String }, ["tool"])

        // The list still holds eight lines and no more.
        for _ in 0..<9 {
            async let more = send("POST", "/hooks/claude/permission", bash)
            let waiting = try await waitForPending()
            _ = try await send("POST", "/api/actions/\(waiting[0]["id"] as! String)", ["behavior": "allow"])
            _ = try await more
        }
        lines = try await recent("s1")
        XCTAssertEqual(lines.count, 8)
    }

    // MARK: which agents are connected

    func testGrokStatusDoesNotActOnPermissionsOrShareAnotherAgentsID() async throws {
        let route = "/hooks/grok/status"
        let malformed = try await send("POST", route, ["sessionId": "test", "hookEventName": "PreToolUse"])
        XCTAssertEqual(malformed.status, 400)
        let missing = try await send("POST", route, ["hookEventName": "SessionStart"])
        XCTAssertEqual(missing.status, 400)
        let empty = try await state()
        XCTAssertEqual((empty["sessions"] as? [Any])?.count, 0)
        _ = try await send("POST", "/hooks/codex/session-start", ["session_id": "test", "hook_event_name": "SessionStart"])
        _ = try await send("POST", "/hooks/agent/grok-build", ["session_id": "test", "state": "idle"])
        let running = try await send("POST", route, ["sessionId": "test", "hookEventName": "UserPromptSubmit", "state": "waiting_permission", "toolInput": "private", "model": "untrusted"])
        XCTAssertEqual(running.status, 204)
        let native = try await session("grok-build/test")
        XCTAssertEqual(native?["state"] as? String, "running")
        XCTAssertNil(native?["model"] as? String)
        let other = try await session("agent/grok-build/test")
        XCTAssertEqual(other?["state"] as? String, "idle")
        let pending = try await pendingActions()
        XCTAssertTrue(pending.isEmpty)
        let reserved = try await send("POST", "/hooks/cursor/session-end", ["conversation_id": "grok-build/test"])
        XCTAssertEqual(reserved.status, 400)
        _ = try await send("POST", route, ["sessionId": "test", "hookEventName": "SessionEnd"])
        let after = try await state()["sessions"] as? [[String: Any]]
        XCTAssertEqual(after?.compactMap { $0["id"] as? String }.sorted(), ["agent/grok-build/test", "test"])
    }

    func testEachAgentIsSaidToBeSeenOnceItHasBeenHeardFrom() async throws {
        func connections() async throws -> [String: [String: Any]] { (try await state()["connections"] as? [String: [String: Any]]) ?? [:] }
        func seen() async throws -> [String] { try await connections().filter { $0.value["seen"] as? Bool == true }.keys.sorted() }

        let fresh = try await connections()
        XCTAssertEqual(fresh.keys.sorted(), ["claude", "codex", "copilot", "cursor", "grok-build", "other"])
        for (agent, facts) in fresh {
            XCTAssertEqual(Set(facts.keys), ["installed", "seen"])
            XCTAssertTrue(facts["installed"] is NSNull, "\(agent): nobody has said whether its hooks are in place")
            XCTAssertEqual(facts["seen"] as? Bool, false)
        }

        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        var heard = try await seen()
        XCTAssertEqual(heard, ["claude"])
        _ = try await send("POST", "/hooks/codex/session-start", ["session_id": "cx1", "cwd": "/Users/example/code/storefront", "hook_event_name": "SessionStart"])
        _ = try await send("POST", "/hooks/copilot/session-start", ["session_id": "cp1", "cwd": "/Users/example/code/storefront"])
        heard = try await seen()
        XCTAssertEqual(heard, ["claude", "codex", "copilot"])
        _ = try await send("POST", "/hooks/cursor/session-start", ["conversation_id": "cu1", "workspace_roots": ["/Users/example/code/storefront"]])
        heard = try await seen()
        XCTAssertEqual(heard, ["claude", "codex", "copilot", "cursor"])

        // An agent with no adapter of its own counts as `other`, whatever it calls itself.
        _ = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "running"])
        heard = try await seen()
        XCTAssertEqual(heard, ["claude", "codex", "copilot", "cursor", "other"])

        // It has been seen since the bus started, and that stays so once its sessions have gone.
        _ = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "ended": true])
        _ = try await send("POST", "/hooks/copilot/session-end", ["session_id": "cp1"])
        heard = try await seen()
        XCTAssertEqual(heard, ["claude", "codex", "copilot", "cursor", "other"])

        // A new run of the bus has heard from nobody. A card is word from its agent too.
        try startBus()
        heard = try await seen()
        XCTAssertEqual(heard, [])
        _ = try await send("POST", "/hooks/agent/planner/card", ["title": "Deploy finished"])
        heard = try await seen()
        XCTAssertEqual(heard, ["other"])

        // The way the word came is what counts, not the name it came under: something calling
        // itself Cursor on the endpoint open to anyone is not Cursor's own hooks reporting.
        _ = try await send("POST", "/hooks/agent/cursor", ["session_id": "c9", "state": "running"])
        _ = try await send("POST", "/hooks/agent/claude/card", ["title": "Build green"])
        heard = try await seen()
        XCTAssertEqual(heard, ["other"])
        let named = try await session("agent/cursor/c9")
        XCTAssertEqual(named?["agent"] as? String, "cursor", "the session keeps the name it gave, as before")
    }

    func testWhetherAnAgentsHooksAreInPlaceIsWhatTheAppSays() async throws {
        let answers = CaptureBox()
        // What the app would find: here, whatever the test last put in the box.
        let look: () -> [String: Bool] = {
            (answers.items.last.flatMap { try? JSONSerialization.jsonObject(with: $0.2) } as? [String: Bool]) ?? [:]
        }
        func say(_ found: [String: Bool]) throws { answers.add("", [:], try JSONSerialization.data(withJSONObject: found)) }
        func installed() async throws -> [String: Any] { ((try await state()["connections"] as? [String: [String: Any]]) ?? [:]).mapValues { $0["installed"] as Any } }

        try say(["claude": true, "codex": false, "other": true, "grok": true, "grok-build": true])
        try startBus { $0.agentsInstalled = look; $0.installedCheckSeconds = 0.05 }
        var found = try await installed()
        XCTAssertEqual(found["claude"] as? Bool, true)
        XCTAssertEqual(found["codex"] as? Bool, false)
        XCTAssertTrue(found["copilot"] is NSNull, "left out by the app, so not known")
        XCTAssertTrue(found["cursor"] is NSNull)
        XCTAssertTrue(found["other"] is NSNull, "there is nothing to install for an agent that reports of its own accord")
        XCTAssertEqual(found["grok-build"] as? Bool, true)
        XCTAssertEqual(found.count, 6)
        let untouched = try await state()["connections"] as? [String: [String: Any]]
        XCTAssertEqual(untouched?["claude"]?["seen"] as? Bool, false, "hooks in place say nothing of whether the agent has been heard from")

        // The hooks are taken out, or put in, while the bus runs: it asks again and says so.
        try say(["claude": false, "codex": true, "cursor": true])
        for _ in 0..<100 {
            found = try await installed()
            if found["codex"] as? Bool == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(found["claude"] as? Bool, false)
        XCTAssertEqual(found["codex"] as? Bool, true)
        XCTAssertEqual(found["cursor"] as? Bool, true)
        XCTAssertTrue(found["copilot"] is NSNull)
    }

    // MARK: the daily tally

    /// The tally's record for one day, today unless told otherwise.
    func tallyDay(_ back: Int = 0) async throws -> [String: Any] {
        let days = ((try await state()["tally"] as? [String: Any])?["days"] as? [[String: Any]]) ?? []
        XCTAssertEqual(days.count, 14)
        return days.count == 14 ? days[13 - back] : [:]
    }

    /// Holds one request, lets the clock run, then ends it with `finish`.
    func holdThen(_ body: [String: Any], at path: String = "/hooks/claude/permission", after seconds: TimeInterval, _ finish: (String) async throws -> Void) async throws {
        async let held = send("POST", path, body)
        let waiting = try await waitForPending()
        clock.advance(seconds)
        try await finish(waiting[0]["id"] as! String)
        _ = try await held
    }

    /// A request answered at the keyboard and learned of only when its tool finished is timed
    /// to when the tool began, where the finish says how long it ran, as Claude Code's does
    /// (`duration_ms` in Tests/fixtures/claude/post-tool-use.json).
    func testAKeyboardAnswerIsTimedToTheToolsStartWhenItsFinishSaysHowLongItRan() async throws {
        var done: [String: Any] = ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!]
        // Answered after five seconds; the command then ran for twenty-five.
        done["duration_ms"] = 25_000
        try await holdThen(bash, after: 30) { _ in _ = try await self.send("POST", "/hooks/claude/tool-done", done) }
        var elsewhere = try await tallyDay()["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["count"] as? Int, 1)
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, 5)

        // A run said to be longer than the request was held is no answer before the asking.
        done["duration_ms"] = 90_000
        try await holdThen(bash, after: 30) { _ in _ = try await self.send("POST", "/hooks/claude/tool-done", done) }
        elsewhere = try await tallyDay()["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["count"] as? Int, 2)
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, 5)

        // Nonsense, or nothing, leaves the time running to the finish, as before.
        done["duration_ms"] = -4
        try await holdThen(bash, after: 30) { _ in _ = try await self.send("POST", "/hooks/claude/tool-done", done) }
        done["duration_ms"] = nil
        try await holdThen(bash, after: 30) { _ in _ = try await self.send("POST", "/hooks/claude/tool-done", done) }
        elsewhere = try await tallyDay()["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["count"] as? Int, 4)
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, 65)

        // Only Claude Code's finish is known to carry it: another agent's is timed to the finish.
        let codex: [String: Any] = ["session_id": "cx7", "cwd": "/Users/example/code/storefront", "hook_event_name": "PermissionRequest", "tool_name": "shell", "tool_input": ["command": ["npm", "test"]]]
        try await holdThen(codex, at: "/hooks/codex/permission", after: 30) { _ in
            _ = try await self.send("POST", "/hooks/codex/tool-done", ["session_id": "cx7", "hook_event_name": "PostToolUse", "tool_name": "shell", "tool_input": ["command": ["npm", "test"]], "duration_ms": 25_000])
        }
        elsewhere = try await tallyDay()["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["count"] as? Int, 5)
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, 95)
    }

    func testTheDaysRequestsAndHowTheyEndedAreCounted() async throws {
        let done: [String: Any] = ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!]
        let fresh = try await tallyDay()
        XCTAssertEqual(fresh["day"] as? String, Tally.day(clock.now))
        XCTAssertEqual(fresh["held"] as? Int, 0)

        // Three answered on the panel, after 4, 10 and 1 seconds.
        try await holdThen(bash, after: 4) { _ = try await self.send("POST", "/api/actions/\($0)", ["behavior": "allow"]) }
        try await holdThen(bash, after: 10) { _ = try await self.send("POST", "/api/actions/\($0)", ["behavior": "deny"]) }
        try await holdThen(["session_id": "p1", "question": "Which first?", "choices": ["Staging", "Production"]], at: "/hooks/agent/planner/ask", after: 1) {
            _ = try await self.send("POST", "/api/actions/\($0)", ["choice": 0])
        }
        // One answered at the keyboard, which the bus learns when the tool finishes, 30 seconds on.
        try await holdThen(bash, after: 30) { _ in _ = try await self.send("POST", "/hooks/claude/tool-done", done) }
        // Two nobody answered: a request whose hold ran out, and a question whose hold did.
        let lapsed = try await send("POST", "/hooks/agent/grok/permission", ["session_id": "g1", "tool": "shell"])
        XCTAssertEqual(lapsed.data.count, 0)
        let unanswered = try await send("POST", "/hooks/agent/planner/ask", ["question": "Anyone there?", "choices": ["Yes", "No"], "hold_seconds": 1])
        XCTAssertEqual(unanswered.data.count, 0)
        // One that ended with its session, which is none of the outcomes counted.
        try await holdThen(bash.merging(["session_id": "s9"]) { _, new in new }, after: 2) { _ in
            _ = try await self.send("POST", "/hooks/claude/session-end", ["session_id": "s9", "reason": "exit"])
        }

        let today = try await tallyDay()
        XCTAssertEqual(today["held"] as? Int, 7)
        XCTAssertEqual(today["outcomes"] as? [String: Int], ["approved": 1, "denied": 1, "answered": 1, "answered_elsewhere": 1, "lapsed": 2])
        let panel = today["panel"] as? [String: Any]
        XCTAssertEqual(panel?["count"] as? Int, 3)
        XCTAssertEqual(panel?["total_seconds"] as? Double, 15)
        XCTAssertEqual(panel?["median_seconds"] as? Double, 4)
        let elsewhere = today["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["count"] as? Int, 1)
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, 30)
        XCTAssertEqual(elsewhere?["median_seconds"] as? Double, 30)
        let sessions = today["sessions"] as? [String: Any]
        XCTAssertEqual(sessions?["by_agent"] as? [String: Int], ["claude": 2, "planner": 2, "grok": 1])
        XCTAssertEqual(sessions?["total"] as? Int, 5)
        XCTAssertEqual(Set(today.keys), ["day", "held", "outcomes", "panel", "elsewhere", "sessions"])

        // The same figures on their own, and nothing in them that names a session.
        let alone = try await send("GET", "/api/tally")
        XCTAssertEqual(alone.status, 200)
        let whole = try await state()["tally"] as? [String: Any]
        XCTAssertEqual(NSDictionary(dictionary: alone.json), NSDictionary(dictionary: whole ?? [:]))
        let text = String(decoding: alone.data, as: UTF8.self)
        for id in ["\"s1\"", "\"s9\"", "\"p1\"", "\"g1\""] { XCTAssertFalse(text.contains(id), "\(id) is in the tally") }
        let wrong = try await send("PUT", "/api/tally", ["days": []])
        XCTAssertEqual(wrong.status, 405)
    }

    func testTheSetupWindowsTestQuestionIsShownAndNotCounted() async throws {
        let trial: [String: Any] = ["session_id": "wingmirror-setup-test", "question": "Can you see it on the panel?", "choices": ["Yes", "No"], "hold_seconds": 60]
        let path = "/hooks/agent/\(Bus.setupAgent)/ask"
        func timeline() async throws -> [String] { ((try await state()["activity"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String } }

        // While it is open it is on the panel like any question, and is answered like one.
        try await holdThen(trial, at: path, after: 3) { id in
            let asking = try await self.session("agent/wingmirror-setup/wingmirror-setup-test")
            XCTAssertEqual(asking?["agent"] as? String, Bus.setupAgent)
            XCTAssertEqual(asking?["state"] as? String, "waiting_permission")
            XCTAssertEqual((asking?["pending_action"] as? [String: Any])?["id"] as? String, id)
            let timeline = try await timeline()
            XCTAssertEqual(timeline, [], "the test is on the timeline")
            let answer = try await self.send("POST", "/api/actions/\(id)", ["choice": 0])
            XCTAssertEqual(answer.status, 200)
        }
        // One nobody answered, and then the end of the test's session, as the app sends it.
        let unanswered = try await send("POST", path, trial.merging(["hold_seconds": 1]) { _, new in new })
        XCTAssertEqual(unanswered.data.count, 0)
        let ended = try await send("POST", "/hooks/agent/\(Bus.setupAgent)", ["session_id": "wingmirror-setup-test", "ended": true])
        XCTAssertEqual(ended.status, 204)

        // None of it is among the day's figures.
        var today = try await tallyDay()
        XCTAssertEqual(today["held"] as? Int, 0)
        XCTAssertEqual(today["outcomes"] as? [String: Int], ["approved": 0, "denied": 0, "answered": 0, "answered_elsewhere": 0, "lapsed": 0])
        for way in ["panel", "elsewhere"] {
            let answers = today[way] as? [String: Any]
            XCTAssertEqual(answers?["count"] as? Int, 0, way)
            XCTAssertEqual(answers?["total_seconds"] as? Double, 0, way)
            XCTAssertTrue(answers?["median_seconds"] is NSNull, way)
        }
        let sessions = today["sessions"] as? [String: Any]
        XCTAssertEqual(sessions?["total"] as? Int, 0)
        XCTAssertEqual(sessions?["by_agent"] as? [String: Int], [:])
        let afterwards = try await timeline()
        XCTAssertEqual(afterwards, [])

        // An agent's own question beside it is counted as ever.
        try await holdThen(["session_id": "p1", "question": "Which first?", "choices": ["Staging", "Production"]], at: "/hooks/agent/planner/ask", after: 2) {
            _ = try await self.send("POST", "/api/actions/\($0)", ["choice": 1])
        }
        today = try await tallyDay()
        XCTAssertEqual(today["held"] as? Int, 1)
        XCTAssertEqual((today["outcomes"] as? [String: Int])?["answered"], 1)
        XCTAssertEqual((today["panel"] as? [String: Any])?["median_seconds"] as? Double, 2)
        XCTAssertEqual((today["sessions"] as? [String: Any])?["by_agent"] as? [String: Int], ["planner": 1])
        let counted = try await timeline()
        XCTAssertEqual(counted, ["agent/planner/p1"])
    }

    func testTheSameRequestAskedTwiceAtOnceIsCountedOnce() async throws {
        let request: [String: Any] = ["session_id": "cx3", "hook_event_name": "PermissionRequest", "tool_name": "shell", "tool_input": ["command": "git push origin main"]]
        async let first = send("POST", "/hooks/codex/permission", request)
        let waiting = try await waitForPending()
        async let second = send("POST", "/hooks/codex/permission", request)
        try await Task.sleep(nanoseconds: 100_000_000)
        _ = try await send("POST", "/api/actions/\(waiting[0]["id"] as! String)", ["behavior": "allow"])
        _ = try await (first, second)
        let today = try await tallyDay()
        XCTAssertEqual(today["held"] as? Int, 1)
        XCTAssertEqual((today["outcomes"] as? [String: Int])?["approved"], 1)
        XCTAssertEqual((today["panel"] as? [String: Any])?["count"] as? Int, 1)
    }

    func testTheTallyMovesOnAtMidnightAndKeepsTwoWeeks() async throws {
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        try await holdThen(bash, after: 5) { _ = try await self.send("POST", "/api/actions/\($0)", ["behavior": "allow"]) }
        let first = Tally.day(clock.now)

        // The next day: yesterday's figures are yesterday's, and today starts from nothing.
        clock.advance(86_400)
        var today = try await tallyDay()
        XCTAssertEqual(today["day"] as? String, Tally.day(clock.now))
        XCTAssertNotEqual(today["day"] as? String, first)
        XCTAssertEqual(today["held"] as? Int, 0)
        XCTAssertEqual((today["sessions"] as? [String: Any])?["total"] as? Int, 0)
        var yesterday = try await tallyDay(1)
        XCTAssertEqual(yesterday["day"] as? String, first)
        XCTAssertEqual(yesterday["held"] as? Int, 1)
        XCTAssertEqual((yesterday["panel"] as? [String: Any])?["median_seconds"] as? Double, 5)
        XCTAssertEqual((yesterday["sessions"] as? [String: Any])?["by_agent"] as? [String: Int], ["claude": 1])

        // A session still open is one of the new day's too, once it is heard from.
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        today = try await tallyDay()
        XCTAssertEqual((today["sessions"] as? [String: Any])?["by_agent"] as? [String: Int], ["claude": 1])
        yesterday = try await tallyDay(1)
        XCTAssertEqual((yesterday["sessions"] as? [String: Any])?["total"] as? Int, 1)

        // Thirteen days after the first it is the oldest day shown; a day later it is gone.
        clock.advance(12 * 86_400)
        let oldest = try await tallyDay(13)
        XCTAssertEqual(oldest["day"] as? String, first)
        XCTAssertEqual(oldest["held"] as? Int, 1)
        clock.advance(86_400)
        let days = ((try await state()["tally"] as? [String: Any])?["days"] as? [[String: Any]]) ?? []
        XCTAssertEqual(days.count, 14)
        XCTAssertFalse(days.contains { $0["day"] as? String == first })
        XCTAssertEqual(days.reduce(0) { $0 + (($1["held"] as? Int) ?? 0) }, 0)
        XCTAssertEqual(days.last?["day"] as? String, Tally.day(clock.now))
    }

    func testTheStreamSaysWhenTheDayHasChanged() async throws {
        let socket = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/api/stream")!)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        func nextSnapshot() async throws -> [String: Any] {
            while true {
                guard case .string(let text) = try await socket.receive(),
                      let frame = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], frame["type"] as? String == "snapshot" else { continue }
                return (frame["state"] as? [String: Any]) ?? [:]
            }
        }
        func lastDay(_ snapshot: [String: Any]) -> String? { (((snapshot["tally"] as? [String: Any])?["days"] as? [[String: Any]]) ?? []).last?["day"] as? String }
        let before = try await nextSnapshot()
        XCTAssertEqual(lastDay(before), Tally.day(clock.now))
        // Nothing else happens: the turn of the day alone sends the panel the new days.
        clock.advance(86_400)
        let after = try await nextSnapshot()
        XCTAssertEqual(lastDay(after), Tally.day(clock.now))
        XCTAssertNotEqual(lastDay(after), lastDay(before))
    }

    func testTheTallyIsKeptInAFileAndReadBack() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-tally-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // In a folder that is not there yet, as the app's own is on a new Mac.
        let file = folder.appendingPathComponent("support/tally.json")
        try startBus { $0.tallyURL = file }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing has happened, so nothing is written")

        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        try await holdThen(bash, after: 4) { _ = try await self.send("POST", "/api/actions/\($0)", ["behavior": "allow"]) }
        try await holdThen(bash, after: 20) { _ in
            _ = try await self.send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": self.bash["tool_input"]!])
        }
        let before = try await state()["tally"] as? [String: Any]

        // It is written as the figures change, without the bus being stopped: the app can
        // quit without stopping it.
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(written["version"] as? Int, 1)
        let kept = (written["days"] as? [String: [String: Any]])?[Tally.day(clock.now)]
        XCTAssertEqual(kept?["held"] as? Int, 2)
        XCTAssertEqual((kept?["panel"] as? [String: Any])?["durations"] as? [Double], [4])
        XCTAssertEqual((kept?["sessions"] as? [String: [String]])?["claude"], ["s1"])

        // A new run of the bus carries on from the file.
        try startBus { $0.tallyURL = file }
        let after = try await state()["tally"] as? [String: Any]
        XCTAssertEqual(NSDictionary(dictionary: after ?? [:]), NSDictionary(dictionary: before ?? ["days": []]))
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        try await holdThen(bash, after: 10) { _ = try await self.send("POST", "/api/actions/\($0)", ["behavior": "deny"]) }
        var today = try await tallyDay()
        XCTAssertEqual(today["held"] as? Int, 3)
        XCTAssertEqual((today["sessions"] as? [String: Any])?["total"] as? Int, 1, "the session counted before the restart is not counted again")
        XCTAssertEqual((today["panel"] as? [String: Any])?["median_seconds"] as? Double, 7, "the median takes in the time from before the restart")
        XCTAssertEqual((today["elsewhere"] as? [String: Any])?["total_seconds"] as? Double, 20)

        // Nothing is left to be written when the bus stops.
        let stopped = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(((stopped["days"] as? [String: [String: Any]])?[Tally.day(clock.now)])?["held"] as? Int, 3)

        // A file that cannot be read as a tally starts an empty one, and is put right by the next write.
        try Data("{ not a tally".utf8).write(to: file)
        try startBus { $0.tallyURL = file }
        today = try await tallyDay()
        XCTAssertEqual(today["held"] as? Int, 0)
        try await holdThen(bash, after: 1) { _ = try await self.send("POST", "/api/actions/\($0)", ["behavior": "allow"]) }
        let mended = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(((mended["days"] as? [String: [String: Any]])?[Tally.day(clock.now)])?["held"] as? Int, 1)
    }

    func testARequestSaysWhenItsHoldRunsOut() async throws {
        try startBus { $0.mainHoldSeconds = 400; $0.subagentHoldSeconds = 30 }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let asked = clock.now
        /// Asks, reads the request off the panel with its session's card, then answers it so
        /// that nothing is left held.
        func ask(_ path: String, _ body: [String: Any]) async throws -> (entry: [String: Any], card: [String: Any]?, seconds: TimeInterval?) {
            async let held = send("POST", path, body)
            let waiting = try await waitForPending()
            let entry = try XCTUnwrap(waiting.first)
            let card = try await session(entry["session_id"] as! String)?["pending_action"] as? [String: Any]
            let answer: [String: Any] = (entry["choices"] as? [String])?.isEmpty == false ? ["choice": 0] : ["behavior": "deny"]
            let tap = try await send("POST", "/api/actions/\(entry["id"] as! String)", answer)
            XCTAssertEqual(tap.status, 200)
            _ = try await held
            let seconds = (entry["lapses_at"] as? String).flatMap { formatter.date(from: $0) }.map { $0.timeIntervalSince(asked) }
            return (entry, card, seconds)
        }

        // Claude Code's own session is held for the main hold, a helper of its for the shorter one.
        let own = try await ask("/hooks/claude/permission", bash)
        XCTAssertEqual(try XCTUnwrap(own.seconds), 400, accuracy: 0.01)
        XCTAssertEqual(own.entry["lapses_at"] as? String, own.entry["expires_at"] as? String)
        XCTAssertEqual(own.card?["lapses_at"] as? String, own.entry["lapses_at"] as? String, "the session's card says the same")
        let helper = try await ask("/hooks/claude/permission", bash.merging(["session_id": "s2", "agent_id": "agent-7"]) { _, new in new })
        XCTAssertEqual(try XCTUnwrap(helper.seconds), 30, accuracy: 0.01)

        // Copilot's script gives up a little under five minutes in, and the bus before it.
        let copilot = try await ask("/hooks/copilot/permission", ["session_id": "cp1", "tool_name": "bash", "tool_input": ["command": "rm -rf build/"]])
        XCTAssertEqual(try XCTUnwrap(copilot.seconds), 285, accuracy: 0.01)

        // A question is held for as long as it asked to be.
        let question = try await ask("/hooks/agent/planner/ask", ["session_id": "p1", "question": "Which first?", "choices": ["Staging", "Production"], "hold_seconds": 120])
        XCTAssertEqual(try XCTUnwrap(question.seconds), 120, accuracy: 0.01)

        // Nothing holds these two to the answer, so no time is promised for them.
        let generic = try await ask("/hooks/agent/grok/permission", ["session_id": "g1", "tool": "shell", "summary": "terraform apply", "hold_seconds": 60])
        XCTAssertEqual(generic.entry["advisory"] as? Bool, true)
        XCTAssertTrue(generic.entry["lapses_at"] is NSNull)
        XCTAssertTrue(generic.card?["lapses_at"] is NSNull)
        XCTAssertNotNil(generic.entry["expires_at"] as? String, "what was there before is as it was")
        let cursor = try await ask("/hooks/cursor/permission", ["conversation_id": "cu1", "command": "rm -rf build/", "workspace_roots": ["/Users/example/code/storefront"]])
        XCTAssertEqual(cursor.entry["advisory"] as? Bool, true)
        XCTAssertTrue(cursor.entry["lapses_at"] is NSNull)
    }

    func testGenericAgentRequestLapsesToEmptyBody() async throws {
        let reply = try await send("POST", "/hooks/agent/grok/permission", ["session_id": "g3", "tool": "shell"])
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.data.count, 0)
        let waiting = try await session("agent/grok/g3")
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")
        _ = try await send("POST", "/hooks/agent/grok", ["session_id": "g3", "state": "running"])
        let moved = try await session("agent/grok/g3")
        XCTAssertEqual(moved?["state"] as? String, "running")
    }

    func testCaptureReceivesHookRequests() async throws {
        let box = CaptureBox()
        try startBus { $0.capture = { path, headers, body in box.add(path, headers, body) } }
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        _ = try await send("GET", "/api/state")
        let seen = box.items
        XCTAssertEqual(seen.map(\.0), ["/hooks/claude/statusline"])
        XCTAssertEqual(seen.first?.1["content-type"], "application/json")
    }

    // MARK: actions

    func testOpenTerminal() async throws {
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        let ok = try await send("POST", "/api/actions/open_terminal", ["session_id": "s1"])
        XCTAssertEqual(ok.status, 200)
        XCTAssertEqual(opened, ["s1 claude /Users/example/code/orders-api"])
        let unknown = try await send("POST", "/api/actions/open_terminal", ["session_id": "nope"])
        XCTAssertEqual(unknown.status, 404)
    }

    // MARK: layout

    func testLayoutRoundTripAndPersistence() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-test-\(UUID().uuidString)/layout.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try startBus { $0.layoutURL = url }

        let initial = try await send("GET", "/api/layout")
        XCTAssertEqual((initial.json["pages"] as? [Any])?.count, 0)

        let layout: [String: Any] = ["pages": [["id": "agents", "name": "Agents", "widgets": [["widget": "agents", "col": 0, "row": 0, "cols": 8, "rows": 4, "settings": ["show_idle": true]]]]]]
        let saved = try await send("PUT", "/api/layout", layout)
        XCTAssertEqual(saved.status, 200)
        let bad = try await send("PUT", "/api/layout", ["widgets": []])
        XCTAssertEqual(bad.status, 400)
        for broken: [String: Any] in [["pages": [["name": "A"]]], ["pages": [["widgets": [["col": 0, "row": 0, "cols": 4, "rows": 2]]]]],
                                      ["pages": [["widgets": [["widget": "agents", "col": 0.5, "row": 0, "cols": 4, "rows": 2]]]]],
                                      ["pages": [["widgets": [["widget": "agents", "col": 0, "row": 0, "cols": 40, "rows": 2]]]]],
                                      ["pages": [["widgets": [["widget": "agents", "col": 0, "row": 0, "cols": 4, "rows": 2, "settings": "x"]]]]]] {
            let reply = try await send("PUT", "/api/layout", broken)
            XCTAssertEqual(reply.status, 400, "\(broken)")
        }

        try startBus { $0.layoutURL = url }
        let reloaded = try await send("GET", "/api/layout")
        let pages = reloaded.json["pages"] as? [[String: Any]]
        XCTAssertEqual(pages?.first?["name"] as? String, "Agents")
        XCTAssertEqual((pages?.first?["widgets"] as? [[String: Any]])?.first?["widget"] as? String, "agents")
        let inState = try await state()["layout"] as? [String: Any]
        XCTAssertNotNil(inState?["pages"])
    }

    /// The ambient page is part of the layout, beside the pages: saved, checked by the rules a
    /// page's widgets are, and there again after a restart.
    func testTheAmbientPageIsSavedCheckedAndComesBack() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-test-\(UUID().uuidString)/layout.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try startBus { $0.layoutURL = url }

        let pages: [[String: Any]] = [["id": "agents", "name": "Agents", "widgets": [["widget": "agents", "col": 0, "row": 0, "cols": 24, "rows": 8, "settings": [String: Any]()]]]]
        let arranged: [String: Any] = ["grid": 24, "look": ["ambient_style": "silk", "backdrop_palette": "Tide", "backdrop_quality": "low", "continuous_backdrops": true, "ambient_minutes": 5], "pages": pages, "ambient": ["widgets": [
            ["widget": "ambient", "col": 0, "row": 0, "cols": 12, "rows": 8, "settings": [String: Any]()],
            ["widget": "clock", "col": 20, "row": 2, "cols": 4, "rows": 4, "settings": ["seconds": true]],
            // An id the bus has never heard of is the panel's business, here as on a page.
            ["widget": "one-of-my-own", "col": 12, "row": 0, "cols": 4, "rows": 4],
        ]]]
        let saved = try await send("PUT", "/api/layout", arranged)
        XCTAssertEqual(saved.status, 200)
        XCTAssertEqual(((saved.json["ambient"] as? [String: Any])?["widgets"] as? [[String: Any]])?.count, 3)

        // Only the backdrop: an ambient page with nothing placed on it is sound.
        let bare = try await send("PUT", "/api/layout", ["grid": 24, "pages": pages, "ambient": ["widgets": [Any]()]])
        XCTAssertEqual(bare.status, 200)
        _ = try await send("PUT", "/api/layout", arranged)

        for (broken, why) in [(["widgets": [["col": 0, "row": 0, "cols": 4, "rows": 2]]] as Any, "widget_needs_an_id"),
                              (["widgets": [["widget": "clock", "col": 0.5, "row": 0, "cols": 4, "rows": 2]]], "widget_col_must_be_a_whole_number"),
                              (["widgets": [["widget": "clock", "col": 0, "row": 0, "cols": 40, "rows": 2]]], "widget_cols_must_be_a_whole_number"),
                              (["widgets": [["widget": "clock", "col": 0, "row": 0, "cols": 4, "rows": 2, "settings": "x"]]], "widget_settings_must_be_an_object"),
                              (["widgets": "clock"], "ambient_needs_widgets"), ([String: Any](), "ambient_needs_widgets"), ("stars", "ambient_needs_widgets"),
                              (["widgets": Array(repeating: ["widget": "clock", "col": 0, "row": 0, "cols": 1, "rows": 1], count: 49)], "too_many_widgets")] as [(Any, String)] {
            let reply = try await send("PUT", "/api/layout", ["grid": 24, "pages": pages, "ambient": broken])
            XCTAssertEqual(reply.status, 400, "\(broken)")
            XCTAssertEqual(reply.json["error"] as? String, why)
        }

        // What was refused replaced nothing, and what was saved is there after a restart.
        try startBus { $0.layoutURL = url }
        let reloaded = try await send("GET", "/api/layout")
        let widgets = (reloaded.json["ambient"] as? [String: Any])?["widgets"] as? [[String: Any]]
        XCTAssertEqual(widgets?.compactMap { $0["widget"] as? String }, ["ambient", "clock", "one-of-my-own"])
        XCTAssertEqual((widgets?[1]["settings"] as? [String: Any])?["seconds"] as? Bool, true)
        XCTAssertEqual((reloaded.json["look"] as? [String: Any])?["ambient_style"] as? String, "silk")
        XCTAssertEqual((reloaded.json["look"] as? [String: Any])?["backdrop_palette"] as? String, "Tide")
        XCTAssertEqual((reloaded.json["look"] as? [String: Any])?["backdrop_quality"] as? String, "low")
        XCTAssertEqual((reloaded.json["look"] as? [String: Any])?["continuous_backdrops"] as? Bool, true)
    }

    /// A layout saved before the ambient page could be arranged has no `ambient`. It is taken as
    /// it is and handed back as it is, with its ambient choices where they always were.
    func testALayoutFromBeforeTheAmbientPageIsKeptAsItWas() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-test-\(UUID().uuidString)/layout.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // As an earlier version wrote it: the old grid, and the ambient choices in the look.
        let old = #"{"look":{"ambient_clock":"small","ambient_minutes":2,"ambient_quotes":true,"ambient_still":true,"ambient_style":"flow"},"pages":[{"id":"agents","name":"Agents","widgets":[{"widget":"agents","col":0,"row":0,"cols":12,"rows":4,"settings":{}}]}]}"#
        try Data(old.utf8).write(to: url)
        try startBus { $0.layoutURL = url }
        let loaded = try await send("GET", "/api/layout")
        XCTAssertNil(loaded.json["ambient"], "nothing is made up for it")
        let look = loaded.json["look"] as? [String: Any]
        XCTAssertEqual(look?["ambient_style"] as? String, "flow")
        XCTAssertEqual(look?["ambient_minutes"] as? Int, 2)
        // Imported again, as Import Layout does, it is taken whole.
        let again = try await send("PUT", "/api/layout", loaded.json)
        XCTAssertEqual(again.status, 200)
        XCTAssertNil(again.json["ambient"])
        XCTAssertEqual((again.json["look"] as? [String: Any])?["ambient_still"] as? Bool, true)
    }

    // MARK: display

    func testDisplayReadWriteClampAndReset() async throws {
        let initial = try await send("GET", "/api/display")
        XCTAssertEqual(initial.status, 200)
        XCTAssertEqual(initial.json["brightness"] as? Int, 95)
        XCTAssertEqual((initial.json["max"] as? [String: Any])?["brightness"] as? Int, 100)

        let set = try await send("PUT", "/api/display", ["brightness": 40, "contrast": 250, "power": "blank", "preset": 5])
        XCTAssertEqual(set.status, 200)
        XCTAssertEqual(set.json["brightness"] as? Int, 40)
        XCTAssertEqual(set.json["contrast"] as? Int, 100, "clamped to the reported maximum")
        XCTAssertEqual(set.json["power"] as? String, "blank")
        XCTAssertEqual(set.json["preset"] as? Int, 5)

        let low = try await send("PUT", "/api/display", ["brightness": -5])
        XCTAssertEqual(low.json["brightness"] as? Int, 0)

        let reset = try await send("POST", "/api/display/reset")
        XCTAssertEqual(reset.status, 200)
        XCTAssertEqual(reset.json["brightness"] as? Int, 95)
        XCTAssertEqual(reset.json["power"] as? String, "on")
    }

    func testDisplayRefusesInputSourceAndBadValues() async throws {
        let input = try await send("PUT", "/api/display", ["input": 15])
        XCTAssertEqual(input.status, 400)
        let gain = try await send("PUT", "/api/display", ["red": 100])
        XCTAssertEqual(gain.status, 400)
        let power = try await send("PUT", "/api/display", ["power": "off"])
        XCTAssertEqual(power.status, 400)
        let preset = try await send("PUT", "/api/display", ["preset": 3])
        XCTAssertEqual(preset.status, 400)
        let text = try await send("PUT", "/api/display", ["brightness": "high"])
        XCTAssertEqual(text.status, 400)
        let unchanged = try await send("GET", "/api/display")
        XCTAssertEqual(unchanged.json["brightness"] as? Int, 95)
    }

    func testDisplayUnavailable() async throws {
        display.unavailableReason = "HDMI link"
        let read = try await send("GET", "/api/display")
        XCTAssertEqual(read.status, 503)
        XCTAssertEqual(read.json["reason"] as? String, "HDMI link")
        let write = try await send("PUT", "/api/display", ["brightness": 10])
        XCTAssertEqual(write.status, 503)
        let reset = try await send("POST", "/api/display/reset")
        XCTAssertEqual(reset.status, 503)
        let snapshot = try await state()
        XCTAssertTrue(snapshot["display"] is NSNull)
    }

    func testDisplayRules() async throws {
        let initial = try await send("GET", "/api/display/rules")
        XCTAssertEqual(Set(initial.json.keys), ["calm_brightness", "attention_brightness", "wake_on_attention", "blank_after_idle_minutes", "schedule", "blank_mode"])
        let saved = try await send("PUT", "/api/display/rules", ["calm_brightness": 20, "wake_on_attention": true, "schedule": ["from": "23:00", "to": "07:00"]])
        XCTAssertEqual(saved.status, 200)
        XCTAssertEqual(saved.json["calm_brightness"] as? Int, 20)
        XCTAssertEqual(saved.json["wake_on_attention"] as? Bool, true)
        XCTAssertTrue(saved.json["attention_brightness"] is NSNull)
        let bad = try await send("PUT", "/api/display/rules", ["input_source": 1])
        XCTAssertEqual(bad.status, 400)
    }

    // MARK: what a session is doing

    func testAToolIsShownWhileItRuns() async throws {
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        let before = try await session("s1")
        XCTAssertTrue(before?["current_tool"] is NSNull, "between tools it is thinking")

        let started = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "npm test"]])
        XCTAssertEqual(started.status, 204)
        XCTAssertEqual(started.data.count, 0, "it never has a say in whether the tool runs")
        var current = try await session("s1")?["current_tool"] as? [String: Any]
        XCTAssertEqual(current?["tool"] as? String, "Bash")
        XCTAssertEqual(current?["summary"] as? String, "npm test")
        XCTAssertNotNil(current?["since"] as? String)

        // Two at once: the latest is the one shown, and each finish takes its own away.
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "tool_name": "Read", "tool_use_id": "t2", "tool_input": ["file_path": "/a/b.swift"]])
        current = try await session("s1")?["current_tool"] as? [String: Any]
        XCTAssertEqual(current?["tool"] as? String, "Read")
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "tool_name": "Read", "tool_use_id": "t2", "tool_input": ["file_path": "/a/b.swift"]])
        current = try await session("s1")?["current_tool"] as? [String: Any]
        XCTAssertEqual(current?["tool"] as? String, "Bash")
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "npm test"]])
        let after = try await session("s1")
        XCTAssertTrue(after?["current_tool"] is NSNull)

        // A subagent's tools are not the session's own, and an interrupted tool ends with the turn.
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "agent_id": "sub", "tool_name": "Grep", "tool_input": ["pattern": "x"]])
        let withSub = try await session("s1")
        XCTAssertTrue(withSub?["current_tool"] is NSNull)
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "tool_name": "Bash", "tool_input": ["command": "sleep 100"]])
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let stopped = try await session("s1")
        XCTAssertTrue(stopped?["current_tool"] is NSNull)
    }

    func testAPromptThePanelNeverHeldClearsWhenItsToolFinishes() async throws {
        // The request never reached the panel (it was restarting, say); Claude Code only says a prompt is open.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "tool_name": "Bash", "tool_use_id": "a", "tool_input": ["command": "npm test"]])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "tool_name": "Read", "tool_use_id": "b", "tool_input": ["file_path": "/a/b.swift"]])
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "notification_type": "permission_prompt"])
        var found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        XCTAssertTrue(found?["pending_action"] is NSNull)

        // A tool running beside it finishes: the prompt is still open, so the card stays.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "tool_name": "Read", "tool_use_id": "b", "tool_input": ["file_path": "/a/b.swift"]])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")

        // Answered at the keyboard, the tool runs and finishes: nothing is left in hand.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "tool_name": "Bash", "tool_use_id": "a", "tool_input": ["command": "npm test"]])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "running")

        // A session that does not report its starts is left as it was: there is no telling.
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "old", "notification_type": "permission_prompt"])
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "old", "tool_name": "Read", "tool_input": ["file_path": "/a/b.swift"]])
        let old = try await session("old")
        XCTAssertEqual(old?["state"] as? String, "waiting_permission")
    }

    func testAHelpersLapsedRequestClearsWhenItsToolFinishesHoweverTheFinishIsLabelled() async throws {
        // A helper's request lapses after its short hold and is answered in the terminal.
        let asked = try await send("POST", "/hooks/claude/permission", ["session_id": "s1", "agent_id": "helper-1", "tool_name": "Bash", "tool_input": ["command": "rm -rf build"]])
        XCTAssertEqual(asked.data.count, 0)
        var found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")

        // The tool runs. Its finish carries the same input but does not name the helper.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "tool_name": "Bash", "tool_input": ["command": "rm -rf build"]])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "running")
        let none = try await pendingActions()
        XCTAssertTrue(none.isEmpty)
    }

    func testARefusalAtTheKeyboardIsLearnedFromTheEndOfItsBatch() async throws {
        // The session's own request lapses and is refused in the terminal, which sends nothing.
        _ = try await send("POST", "/hooks/claude/permission", bash)
        var found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        // A helper's batch ending says nothing about the session's own request.
        _ = try await send("POST", "/hooks/claude/batch-done", ["session_id": "s1", "hook_event_name": "PostToolBatch", "agent_id": "helper-1"])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        // Its own batch ending does.
        _ = try await send("POST", "/hooks/claude/batch-done", ["session_id": "s1", "hook_event_name": "PostToolBatch"])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "running")

        // A helper's lapsed request goes when the helper stops, and the helper with it.
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "agent_id": "helper-2", "tool_name": "Bash", "tool_input": ["command": "rm -rf build"]])
        _ = try await send("POST", "/hooks/claude/permission", ["session_id": "s1", "agent_id": "helper-2", "tool_name": "Bash", "tool_input": ["command": "rm -rf build"]])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        _ = try await send("POST", "/hooks/claude/helper-done", ["session_id": "s1", "hook_event_name": "SubagentStop", "agent_id": "helper-2"])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertEqual((found?["helpers"] as? [Any])?.count, 0)

        // A request that can still be tapped is left alone by both.
        async let held = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        _ = try await send("POST", "/hooks/claude/batch-done", ["session_id": "s1", "hook_event_name": "PostToolBatch"])
        let still = try await pendingActions()
        XCTAssertEqual(still.count, 1)
        _ = try await held
    }

    func testHelpersAreFollowedWhileTheyWork() async throws {
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "agent_id": "a", "tool_name": "Grep", "tool_input": ["pattern": "x"]])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "agent_id": "b", "tool_name": "Read", "tool_input": ["file_path": "/a/b.swift"]])
        var helpers = try await session("s1")?["helpers"] as? [[String: Any]]
        XCTAssertEqual(helpers?.compactMap { $0["tool"] as? String }, ["Grep", "Read"])

        // One between tools is still at work for a little while, then taken to be done.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "agent_id": "a", "tool_name": "Grep", "tool_input": ["pattern": "x"]])
        clock.advance(10)
        helpers = try await session("s1")?["helpers"] as? [[String: Any]]
        XCTAssertEqual(helpers?.count, 2)
        clock.advance(15)
        helpers = try await session("s1")?["helpers"] as? [[String: Any]]
        XCTAssertEqual(helpers?.compactMap { $0["tool"] as? String }, ["Read"])

        // The end of the turn ends them all.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        helpers = try await session("s1")?["helpers"] as? [[String: Any]]
        XCTAssertEqual(helpers?.count, 0)
    }

    func testAWaitingStateThatOutlivedItsRequestIsCleared() async throws {
        // The request lapses unanswered: the terminal still asks, so the session stays waiting.
        _ = try await send("POST", "/hooks/claude/permission", bash)
        var found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")

        // Another tool starting does not clear it: a prompt may still be open in the terminal.
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "tool_name": "Read", "tool_input": ["file_path": "/a/b.swift"]])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")

        // Claude Code saying it waits for the next prompt does: no permission dialog is open then.
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "notification_type": "idle_prompt"])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "idle")

        // A request that can still be tapped is not cleared by either.
        async let held = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "notification_type": "idle_prompt"])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "tool_name": "Read", "tool_input": ["file_path": "/a/c.swift"]])
        found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        let stillThere = try await pendingActions()
        XCTAssertEqual(stillThere.count, 1)
        _ = try await held
    }

    func testTopicsFromOutsideAndTheOwnersActions() async throws {
        var asked: [String] = []
        try startBus { $0.runOwnerAction = { id in asked.append(id); return id == "deploy" ? nil : "unknown_action" } }
        bus.publish("system", ["cpu": 12])
        var extras: [String: Any]?
        for _ in 0..<40 where (extras?["system"]) == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
            extras = try await state()["extras"] as? [String: Any]
        }
        XCTAssertEqual((extras?["system"] as? [String: Any])?["cpu"] as? Int, 12)
        bus.publish("system", nil)

        let ran = try await send("POST", "/api/actions/run_action", ["id": "deploy"])
        XCTAssertEqual(ran.status, 200)
        let unknown = try await send("POST", "/api/actions/run_action", ["id": "rm"])
        XCTAssertEqual(unknown.status, 400)
        let nameless = try await send("POST", "/api/actions/run_action", [String: Any]())
        XCTAssertEqual(nameless.status, 404)
        XCTAssertEqual(asked, ["deploy", "rm"], "the bus passes on an id and nothing else")
    }

    // MARK: Codex through its hooks

    func testACodexSessionIsFollowedFromItsHooks() async throws {
        func codex(_ path: String, _ extra: [String: Any] = [:]) async throws -> Reply {
            var body: [String: Any] = ["session_id": "cx1", "cwd": "/Users/example/code/storefront", "model": "codex-1", "transcript_path": NSNull()]
            body.merge(extra) { _, new in new }
            return try await send("POST", "/hooks/codex/\(path)", body)
        }
        // It appears when it starts, idle, with its folder and model, long before any turn ends.
        let started = try await codex("session-start", ["hook_event_name": "SessionStart", "source": "startup"])
        XCTAssertEqual(started.status, 204)
        var found = try await session("cx1")
        XCTAssertEqual(found?["agent"] as? String, "codex")
        XCTAssertEqual(found?["project"] as? String, "storefront")
        XCTAssertEqual(found?["model"] as? String, "codex-1")
        XCTAssertEqual(found?["state"] as? String, "idle")

        // A prompt sets it working, and its tools show as they run, a command line under any name.
        _ = try await codex("turn", ["hook_event_name": "UserPromptSubmit", "prompt": "audit the theme"])
        _ = try await codex("tool-start", ["hook_event_name": "PreToolUse", "tool_name": "shell", "tool_use_id": "t1", "tool_input": ["command": ["npm", "run", "lint"]]])
        found = try await session("cx1")
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertEqual((found?["current_tool"] as? [String: Any])?["summary"] as? String, "npm run lint")
        _ = try await codex("tool-done", ["hook_event_name": "PostToolUse", "tool_name": "shell", "tool_use_id": "t1", "tool_input": ["command": ["npm", "run", "lint"]]])
        found = try await session("cx1")
        XCTAssertTrue(found?["current_tool"] is NSNull)
        XCTAssertEqual((found?["recent_tools"] as? [[String: Any]])?.last?["summary"] as? String, "npm run lint")

        // It sends no heartbeat, and is kept through the silence between its hooks.
        clock.advance(3 * 3600)
        found = try await session("cx1")
        XCTAssertNotNil(found, "silence does not mean a session that reports its own end has gone")
        XCTAssertEqual(found?["stale"] as? Bool, false)

        // Its older notice would be a second card for the same work, under another id.
        _ = try await send("POST", "/hooks/codex/notify", ["type": "agent-turn-complete", "thread-id": "thread-9", "cwd": "/Users/example/code/storefront"])
        let twin = try await session("thread-9")
        XCTAssertNil(twin)

        // An interrupted turn leaves it idle. The Codex app shuts a thread down soon after its
        // turn ends (seen 17 Nov), so the end keeps the card, idle, for an hour.
        _ = try await codex("turn", ["hook_event_name": "Interrupt"])
        found = try await session("cx1")
        XCTAssertEqual(found?["state"] as? String, "idle")
        _ = try await codex("turn", ["hook_event_name": "UserPromptSubmit"])
        _ = try await codex("session-end", ["hook_event_name": "SessionEnd", "reason": "other"])
        found = try await session("cx1")
        XCTAssertEqual(found?["state"] as? String, "idle", "an ended thread is kept as idle")
        clock.advance(1800)
        found = try await session("cx1")
        XCTAssertNotNil(found)
        // Picked up again, it is a live session once more, however long it then stays quiet.
        _ = try await codex("turn", ["hook_event_name": "UserPromptSubmit"])
        clock.advance(7200)
        found = try await session("cx1")
        XCTAssertEqual(found?["state"] as? String, "running")
        _ = try await codex("session-end", ["hook_event_name": "SessionEnd", "reason": "other"])
        clock.advance(3601)
        found = try await session("cx1")
        XCTAssertNil(found, "and goes an hour after its end")
    }

    /// The Codex desktop app keeps a thread ready that is never given a prompt. When it replaces
    /// the thread, Codex shuts it down and runs its end hook and no other, from the app's own
    /// folder, "/" (seen 10 Dec). That is no session of the owner's.
    func testAnEndFromACodexThreadNeverHeardOfIsNotACard() async throws {
        let ended = try await send("POST", "/hooks/codex/session-end", ["session_id": "spare", "cwd": "/", "hook_event_name": "SessionEnd", "reason": "other"])
        XCTAssertEqual(ended.status, 204)
        let found = try await session("spare")
        XCTAssertNil(found, "nothing on the panel for a thread that was only ever shut down")
        let sessions = try await tallyDay()["sessions"] as? [String: Any]
        XCTAssertEqual(sessions?["total"] as? Int ?? 0, 0, "and nothing counted for it")

        // Codex's hooks have been heard, so its older notice still makes no second card.
        _ = try await send("POST", "/hooks/codex/notify", ["type": "agent-turn-complete", "thread-id": "thread-9", "cwd": "/Users/example/code/storefront"])
        let twin = try await session("thread-9")
        XCTAssertNil(twin)
    }

    // MARK: Cursor through its hooks

    // These bodies follow Cursor's hooks reference (https://cursor.com/docs/hooks) as read on
    // 18 Nov 2026: the fields every hook carries, then each event's own. None was captured
    // from a running Cursor. Two things come from reading the editor installed on the Mac
    // this was written on (3.30.14) and are not in the reference: `session_id` on every
    // event, and `parent_tool_call_id` on a tool called by a subagent.

    /// One event with the fields Cursor's reference gives for every hook.
    func cursor(_ path: String, _ event: String, _ extra: [String: Any] = [:], id: String = "cu1") async throws -> Reply {
        var body: [String: Any] = [
            "conversation_id": id, "generation_id": "gen-1", "model": "example-model-high", "model_id": "example-model",
            "hook_event_name": event, "cursor_version": "3.30.14", "workspace_roots": ["/Users/example/code/storefront"],
            "user_email": "owner@example.com", "transcript_path": NSNull(),
        ]
        for (key, value) in extra { body[key] = value }
        return try await send("POST", "/hooks/cursor/\(path)", body)
    }

    func testACursorSessionIsFollowedFromItsHooks() async throws {
        // It appears when the conversation is made, idle, with its folder and model.
        let started = try await cursor("session-start", "sessionStart", ["session_id": "cu1", "is_background_agent": false, "composer_mode": "agent"])
        XCTAssertEqual(started.status, 204)
        XCTAssertEqual(started.data.count, 0, "Cursor reads a hook's output as its answer, so there is none")
        var found = try await session("cu1")
        XCTAssertEqual(found?["agent"] as? String, "cursor")
        XCTAssertEqual(found?["project"] as? String, "storefront")
        XCTAssertEqual(found?["model"] as? String, "example-model-high")
        XCTAssertEqual(found?["state"] as? String, "idle")

        // A prompt sets it working. Nothing comes back, which lets the prompt through.
        let prompted = try await cursor("prompt", "beforeSubmitPrompt", ["prompt": "audit the theme", "attachments": [[String: Any]]()])
        XCTAssertEqual(prompted.data.count, 0)
        found = try await session("cu1")
        XCTAssertEqual(found?["state"] as? String, "running")

        // A tool about to run shows as what the session is doing. The folder it runs in is
        // not taken for the project, and nothing is answered, so it cannot be held or refused.
        let starting = try await cursor("tool-start", "preToolUse", ["tool_name": "Shell", "tool_input": ["command": "npm run lint", "working_directory": "/Users/example/code/storefront/theme"],
                                                                    "tool_use_id": "tool-1", "cwd": "/Users/example/code/storefront/theme", "agent_message": "Linting the theme"])
        XCTAssertEqual(starting.status, 204)
        XCTAssertEqual(starting.data.count, 0)
        found = try await session("cu1")
        XCTAssertEqual((found?["current_tool"] as? [String: Any])?["summary"] as? String, "npm run lint")
        XCTAssertEqual(found?["project"] as? String, "storefront")

        // Finished, it is the last tool and no longer in hand.
        _ = try await cursor("tool-done", "postToolUse", ["tool_name": "Shell", "tool_input": ["command": "npm run lint"], "tool_output": "{\"exitCode\":0,\"stdout\":\"clean\"}",
                                                         "tool_use_id": "tool-1", "cwd": "", "duration": 5432])
        found = try await session("cu1")
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertTrue(found?["current_tool"] is NSNull)
        XCTAssertEqual((found?["last_tool"] as? [String: Any])?["tool"] as? String, "Shell")
        XCTAssertEqual(found?["project"] as? String, "storefront", "an empty folder with a tool changes nothing")

        // A tool that failed, timed out or was refused has finished too.
        _ = try await cursor("tool-start", "preToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/Users/example/code/storefront/missing.liquid"], "tool_use_id": "tool-2", "cwd": "/Users/example/code/storefront"])
        _ = try await cursor("tool-done", "postToolUseFailure", ["tool_name": "Read", "tool_input": ["file_path": "/Users/example/code/storefront/missing.liquid"], "tool_use_id": "tool-2",
                                                                "cwd": "/Users/example/code/storefront", "error_message": "no such file", "failure_type": "error", "duration": 12, "is_interrupt": false])
        found = try await session("cu1")
        XCTAssertTrue(found?["current_tool"] is NSNull)
        XCTAssertEqual((found?["recent_tools"] as? [[String: Any]])?.map { $0["tool"] as? String }, ["Shell", "Read"])

        // A subagent's tool is not the session's own.
        _ = try await cursor("tool-start", "preToolUse", ["tool_name": "Grep", "tool_input": ["pattern": "TODO"], "tool_use_id": "tool-3", "cwd": "/Users/example/code/storefront", "parent_tool_call_id": "task-1"])
        _ = try await cursor("tool-done", "postToolUse", ["tool_name": "Grep", "tool_input": ["pattern": "TODO"], "tool_output": "{}", "tool_use_id": "tool-3", "cwd": "/Users/example/code/storefront", "duration": 3, "parent_tool_call_id": "task-1"])
        found = try await session("cu1")
        XCTAssertTrue(found?["current_tool"] is NSNull)
        XCTAssertEqual((found?["last_tool"] as? [String: Any])?["tool"] as? String, "Read")

        // It sends no heartbeat, and is kept through the silence between its hooks.
        clock.advance(3 * 3600)
        found = try await session("cu1")
        XCTAssertNotNil(found, "silence does not mean a session that reports its own end has gone")
        XCTAssertEqual(found?["stale"] as? Bool, false)

        // The turn ending leaves it idle, however it ended; the conversation's end removes it.
        let stopped = try await cursor("stop", "stop", ["status": "completed", "loop_count": 0])
        XCTAssertEqual(stopped.data.count, 0, "an answer here could send Cursor a follow-up prompt")
        found = try await session("cu1")
        XCTAssertEqual(found?["state"] as? String, "idle")
        _ = try await cursor("prompt", "beforeSubmitPrompt", ["prompt": "and the footer"])
        _ = try await cursor("stop", "stop", ["status": "aborted", "loop_count": 0])
        found = try await session("cu1")
        XCTAssertEqual(found?["state"] as? String, "idle")
        let ended = try await cursor("session-end", "sessionEnd", ["session_id": "cu1", "reason": "user_close", "duration_ms": 45000, "is_background_agent": false, "final_status": "completed"])
        XCTAssertEqual(ended.status, 204)
        found = try await session("cu1")
        XCTAssertNil(found)
    }

    func testACursorSessionIsKnownByEitherNameForItsId() async throws {
        // The reference gives `session_id` for the start and end of a session and says it is
        // the conversation's id; a body with only that one is still followed.
        _ = try await send("POST", "/hooks/cursor/session-start", ["session_id": "cu2", "hook_event_name": "sessionStart", "workspace_roots": ["/Users/example/code/site"], "is_background_agent": false])
        let found = try await session("cu2")
        XCTAssertEqual(found?["agent"] as? String, "cursor")
        XCTAssertEqual(found?["project"] as? String, "site")
        XCTAssertTrue(found?["model"] is NSNull)

        let nameless = try await send("POST", "/hooks/cursor/stop", ["conversation_id": "", "hook_event_name": "stop", "status": "completed"])
        XCTAssertEqual(nameless.status, 400)
        XCTAssertEqual(nameless.json["error"] as? String, "missing_conversation_id")
        let unknown = try await send("POST", "/hooks/cursor/turn", ["conversation_id": "cu2"])
        XCTAssertEqual(unknown.status, 404)
    }

    func testACursorSessionKnownOnlyByItsToolsIsNotKeptForADay() async throws {
        // Cursor's command line tool of January 2026 sends the tool events and none for a
        // session starting, a turn ending or a session ending (read in its code, not seen
        // running). Such a session has no way to say it stopped, so silence ends it.
        _ = try await cursor("tool-start", "preToolUse", ["tool_name": "Shell", "tool_input": ["command": "ls"], "cwd": "/Users/example/code/storefront"], id: "cu3")
        var found = try await session("cu3")
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertTrue(found?["model"] as? String == "example-model-high")
        clock.advance(3 * 3600)
        _ = try await send("POST", "/hooks/agent/other", ["session_id": "o1"])
        found = try await session("cu3")
        XCTAssertNil(found)
    }

    func testCursorIsAskedOnThePanelOnlyBeforeARiskyCommand() async throws {
        _ = try await cursor("prompt", "beforeSubmitPrompt", ["prompt": "ship it"], id: "cu9")
        // Cursor sends every shell command; most get no answer, which leaves them to Cursor.
        let harmless = try await cursor("permission", "beforeShellExecution", ["command": "npm test", "cwd": "/Users/example/code/storefront", "sandbox": false], id: "cu9")
        XCTAssertEqual(harmless.status, 200)
        XCTAssertEqual(harmless.data.count, 0, "not even an empty object: nothing at all is no answer")
        let none = try await pendingActions()
        XCTAssertTrue(none.isEmpty)
        var found = try await session("cu9")
        XCTAssertEqual(found?["state"] as? String, "running")

        async let held = cursor("permission", "beforeShellExecution", ["command": "git push origin main --force", "cwd": "/Users/example/code/storefront/theme", "sandbox": false], id: "cu9")
        var actions = try await waitForPending()
        XCTAssertEqual(actions.first?["summary"] as? String, "git push origin main --force")
        XCTAssertEqual(actions.first?["tool"] as? String, "Shell")
        XCTAssertEqual(actions.first?["advisory"] as? Bool, true, "Approve leaves the command to Cursor's own rules, which may ask again")
        found = try await session("cu9")
        XCTAssertEqual(found?["agent"] as? String, "cursor")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        XCTAssertEqual(found?["project"] as? String, "storefront")
        _ = try await send("POST", "/api/actions/\(actions[0]["id"] as! String)", ["behavior": "deny"])
        let refused = try await held
        XCTAssertEqual(refused.json["permission"] as? String, "deny")
        XCTAssertEqual(refused.json["user_message"] as? String, "Denied on the Wingmirror panel.")
        XCTAssertNotNil(refused.json["agent_message"] as? String)
        XCTAssertEqual(Set(refused.json.keys), ["permission", "user_message", "agent_message"])

        async let again = cursor("permission", "beforeShellExecution", ["command": "rm -rf build", "cwd": "/Users/example/code/storefront", "sandbox": false], id: "cu9")
        actions = try await waitForPending()
        _ = try await send("POST", "/api/actions/\(actions[0]["id"] as! String)", ["behavior": "allow"])
        let allowed = try await again
        XCTAssertEqual(allowed.json["permission"] as? String, "allow")
        XCTAssertEqual(allowed.json.count, 1)
        found = try await session("cu9")
        XCTAssertEqual(found?["state"] as? String, "running")
    }

    func testACursorRequestNobodyAnsweredIsLeftToCursor() async throws {
        _ = try await cursor("prompt", "beforeSubmitPrompt", ["prompt": "clean up"], id: "cu8")
        // Held for as long as the bus holds anything, then answered with nothing.
        let lapsed = try await cursor("permission", "beforeShellExecution", ["command": "rm -rf build", "cwd": "/Users/example/code/storefront", "sandbox": false], id: "cu8")
        XCTAssertEqual(lapsed.status, 200)
        XCTAssertEqual(lapsed.data.count, 0)
        // The command then ran or was refused in Cursor; either finish settles the card.
        _ = try await cursor("tool-done", "postToolUse", ["tool_name": "Shell", "tool_input": ["command": "rm -rf build"], "tool_output": "{\"exitCode\":0}", "tool_use_id": "tool-9", "duration": 20], id: "cu8")
        let none = try await pendingActions()
        XCTAssertTrue(none.isEmpty)
        let found = try await session("cu8")
        XCTAssertEqual(found?["state"] as? String, "running")
    }

    // MARK: GitHub Copilot through its hooks

    // The payloads in these tests follow GitHub's hooks reference
    // (https://docs.github.com/en/copilot/reference/hooks-reference) as read on 17 Nov 2026.
    // None has been captured from a real Copilot install.

    /// One event in the shape Copilot sends for a hook registered under its PascalCase name.
    func copilot(_ path: String, _ event: String, _ extra: [String: Any] = [:], id: String = "cp1") async throws -> Reply {
        var body: [String: Any] = ["hook_event_name": event, "session_id": id, "timestamp": "2026-11-17T09:30:00.000Z", "cwd": "/Users/example/code/storefront"]
        body.merge(extra) { _, new in new }
        return try await send("POST", "/hooks/copilot/\(path)", body)
    }

    /// A notification, which has one shape whatever the other hooks use: `sessionId`, and a
    /// timestamp in milliseconds.
    func copilotNotice(_ type: String, title: String, message: String, id: String = "cp1") async throws -> Reply {
        try await send("POST", "/hooks/copilot/notification", ["sessionId": id, "timestamp": 1_794_907_800_000, "cwd": "/Users/example/code/storefront",
                                                              "hook_event_name": "Notification", "message": message, "title": title, "notification_type": type])
    }

    func testACopilotSessionIsFollowedFromItsHooks() async throws {
        // It appears when it starts, idle, with its folder.
        let started = try await copilot("session-start", "SessionStart", ["source": "startup"])
        XCTAssertEqual(started.status, 204)
        XCTAssertEqual(started.data.count, 0, "Copilot reads a hook's output as its answer, so there is none")
        var found = try await session("cp1")
        XCTAssertEqual(found?["agent"] as? String, "copilot")
        XCTAssertEqual(found?["project"] as? String, "storefront")
        XCTAssertEqual(found?["state"] as? String, "idle")

        // A prompt sets it working, and each tool shows once it has finished.
        _ = try await copilot("turn", "UserPromptSubmit", ["prompt": "audit the theme"])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "running")
        _ = try await copilot("tool-done", "PostToolUse", ["tool_name": "Bash", "tool_input": ["command": "npm run lint"]])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertEqual((found?["last_tool"] as? [String: Any])?["tool"] as? String, "Bash")
        XCTAssertTrue(found?["current_tool"] is NSNull, "it does not say when a tool starts")
        // A tool that failed has finished too.
        _ = try await copilot("tool-done", "PostToolUseFailure", ["tool_name": "Read", "tool_input": ["path": "missing.liquid"], "error": "no such file"])
        found = try await session("cp1")
        XCTAssertEqual((found?["last_tool"] as? [String: Any])?["tool"] as? String, "Read")
        XCTAssertEqual((found?["recent_tools"] as? [[String: Any]])?.map { $0["tool"] as? String }, ["Bash", "Read"])

        // A helper's tool and its finish keep the session heard from and change nothing else.
        _ = try await copilot("tool-done", "PostToolUse", ["tool_name": "Grep", "tool_input": ["pattern": "TODO"], "agent_id": "a1", "agent_type": "explore"])
        _ = try await copilot("helper-done", "SubagentStop", ["transcript_path": "/tmp/t.jsonl", "agent_id": "a1", "agent_type": "explore", "agent_name": "explore", "stop_reason": "end_turn"])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertEqual((found?["last_tool"] as? [String: Any])?["tool"] as? String, "Read")

        // It sends no heartbeat, and is kept through the silence between its hooks.
        clock.advance(3 * 3600)
        found = try await session("cp1")
        XCTAssertNotNil(found, "silence does not mean a session that reports its own end has gone")
        XCTAssertEqual(found?["stale"] as? Bool, false)

        // The turn ending leaves it idle; its end removes it.
        _ = try await copilot("turn", "Stop", ["transcript_path": "/tmp/t.jsonl", "stop_reason": "end_turn", "stop_hook_active": false])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "idle")
        _ = try await copilot("session-end", "SessionEnd", ["reason": "user_exit"])
        found = try await session("cp1")
        XCTAssertNil(found)
    }

    func testACopilotCardNeedsYouUntilTheSessionMovesOn() async throws {
        _ = try await copilot("session-start", "SessionStart", ["source": "new"])
        _ = try await copilot("turn", "UserPromptSubmit", ["prompt": "deploy the theme"])

        // A permission prompt is answered in Copilot: the card says so and has nothing to tap.
        let asked = try await copilotNotice("permission_prompt", title: "Permission needed", message: "Copilot wants to run a command")
        XCTAssertEqual(asked.status, 204)
        XCTAssertEqual(asked.data.count, 0)
        var found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        XCTAssertEqual(found?["agent"] as? String, "copilot")
        let pending = try await pendingActions()
        XCTAssertEqual(pending.count, 0)
        let sessions = try await state()["sessions"] as? [[String: Any]]
        XCTAssertEqual(sessions?.count, 1, "the notification names the same session in its own spelling")

        // The tool it asked about finishing means the prompt was answered.
        _ = try await copilot("tool-done", "PostToolUse", ["tool_name": "Bash", "tool_input": ["command": "shopify theme push"]])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "running")

        // A question is the other thing it waits on; a tool that failed moves it on as well.
        _ = try await copilotNotice("elicitation_dialog", title: "Input needed", message: "Which theme?")
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "needs_input")
        _ = try await copilot("tool-done", "PostToolUseFailure", ["tool_name": "AskUserQuestion", "tool_input": ["question": "Which theme?"], "error": "cancelled"])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "running")

        // A helper's tool finishing counts too: the prompt may have been for the helper.
        _ = try await copilotNotice("permission_prompt", title: "Permission needed", message: "Copilot wants to edit a file")
        _ = try await copilot("tool-done", "PostToolUse", ["tool_name": "Edit", "tool_input": ["path": "sections/header.liquid"], "agent_id": "a1"])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "running")

        // So does the next prompt, and so does the turn ending.
        _ = try await copilotNotice("permission_prompt", title: "Permission needed", message: "Copilot wants to run a command")
        _ = try await copilot("turn", "UserPromptSubmit", ["prompt": "never mind"])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "running")
        _ = try await copilotNotice("elicitation_dialog", title: "Input needed", message: "Which theme?")
        _ = try await copilot("turn", "Stop", ["stop_reason": "end_turn", "stop_hook_active": false])
        found = try await session("cp1")
        XCTAssertEqual(found?["state"] as? String, "idle")
    }

    func testCopilotNotificationsAboutTheBackgroundLeaveTheCardAlone() async throws {
        _ = try await copilot("turn", "UserPromptSubmit", ["prompt": "run the build in the background"])
        // From Claude Code `agent_completed` means the session is done. From Copilot it is a
        // helper in the background finishing, and the session is still at work.
        for type in ["agent_completed", "agent_idle", "shell_completed", "shell_detached_completed", "something_new"] {
            let reply = try await copilotNotice(type, title: "Finished", message: "A background task finished")
            XCTAssertEqual(reply.status, 204, type)
            let found = try await session("cp1")
            XCTAssertEqual(found?["state"] as? String, "running", type)
        }
    }

    func testCopilotHooksThatAreMalformedOrUnknownAreRefused() async throws {
        let nameless = try await send("POST", "/hooks/copilot/turn", ["hook_event_name": "Stop", "cwd": "/Users/example/code/storefront"])
        XCTAssertEqual(nameless.status, 400)
        let empty = try await send("POST", "/hooks/copilot/notification", ["sessionId": "", "notification_type": "permission_prompt"])
        XCTAssertEqual(empty.status, 400)
        let wrongMethod = try await send("GET", "/hooks/copilot/turn")
        XCTAssertEqual(wrongMethod.status, 405)
        // Nothing is registered for these, so the bus has no place for them.
        for path in ["tool-start", "notify"] {
            let reply = try await send("POST", "/hooks/copilot/\(path)", ["session_id": "cp9", "tool_name": "Bash"])
            XCTAssertEqual(reply.status, 404, path)
        }
        let sessions = try await state()["sessions"] as? [[String: Any]]
        XCTAssertEqual(sessions?.count, 0)
    }

    func testACodexApprovalIsAnsweredFromThePanel() async throws {
        async let held = send("POST", "/hooks/codex/permission", ["session_id": "cx2", "cwd": "/Users/example/code/storefront", "model": "codex-1",
            "hook_event_name": "PermissionRequest", "tool_name": "shell", "tool_input": ["command": "git push origin main", "description": "Push the audit branch"]])
        let actions = try await waitForPending()
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual(action["summary"] as? String, "git push origin main")
        XCTAssertEqual(action["detail"] as? String, "# Push the audit branch\ngit push origin main")
        let waiting = try await session("cx2")
        XCTAssertEqual(waiting?["agent"] as? String, "codex")
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")
        _ = try await send("POST", "/api/actions/\(try XCTUnwrap(action["id"] as? String))", ["behavior": "allow"])
        let reply = try await held
        let output = reply.json["hookSpecificOutput"] as? [String: Any]
        XCTAssertEqual(output?["hookEventName"] as? String, "PermissionRequest")
        XCTAssertEqual((output?["decision"] as? [String: Any])?["behavior"] as? String, "allow")
        let after = try await session("cx2")
        XCTAssertEqual(after?["state"] as? String, "running")
    }

    func testTheSameRequestAskedTwiceAtOnceIsOneCardAndOneTap() async throws {
        // Seen with Codex on 17 Nov: its permission hook runs twice at the same moment for one request.
        let body: [String: Any] = ["session_id": "cx3", "cwd": "/Users/example/code/storefront", "hook_event_name": "PermissionRequest", "tool_name": "shell", "tool_input": ["command": "git push origin main"]]
        async let first = send("POST", "/hooks/codex/permission", body)
        async let second = send("POST", "/hooks/codex/permission", body)
        _ = try await waitForPending()
        try await Task.sleep(nanoseconds: 150_000_000)
        let actions = try await pendingActions()
        XCTAssertEqual(actions.count, 1, "one question on the panel")
        let other = try await send("POST", "/api/actions/\(try XCTUnwrap(actions.first?["id"] as? String))", ["behavior": "allow"])
        XCTAssertEqual(other.status, 200)
        for reply in [try await first, try await second] {
            let decision = (reply.json["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
            XCTAssertEqual(decision?["behavior"] as? String, "allow", "both askers get the one answer")
        }
        let none = try await pendingActions()
        XCTAssertTrue(none.isEmpty)

        // A different request from the same session is its own question.
        async let third = send("POST", "/hooks/codex/permission", body)
        let changed = body.merging(["tool_input": ["command": "git push origin main --force"]]) { _, new in new }
        async let fourth = send("POST", "/hooks/codex/permission", changed)
        let two = try await waitForPending(count: 2)
        XCTAssertEqual(two.count, 2)
        for action in two { _ = try await send("POST", "/api/actions/\(action["id"] as! String)", ["behavior": "deny"]) }
        _ = try await (third, fourth)
    }

    func testWhenTheFirstOfTwoAskersGivesUpTheOtherStillGetsTheAnswer() async throws {
        // A hold long enough that neither asker's time runs out while the test is at work.
        try startBus { $0.mainHoldSeconds = 8 }
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-twin-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: bash).write(to: body)
        defer { try? FileManager.default.removeItem(at: body) }
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        // The first asker gives up after a second, by when the second has joined it even on a
        // slow machine.
        client.arguments = ["-s", "-o", "/dev/null", "--max-time", "1", "-H", "Content-Type: application/json", "--data-binary", "@\(body.path)", "http://127.0.0.1:\(port)/hooks/claude/permission"]
        try client.run()
        let actions = try await waitForPending()
        let id = try XCTUnwrap(actions.first?["id"] as? String)
        async let second = send("POST", "/hooks/claude/permission", bash)
        client.waitUntilExit()
        try await Task.sleep(nanoseconds: 60_000_000)

        let still = try await pendingActions()
        XCTAssertEqual(still.count, 1, "the card stays while someone is still waiting on it")
        let answer = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(answer.status, 200)
        let decision = ((try await second).json["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        XCTAssertEqual(decision?["behavior"] as? String, "allow")
    }

    func testTheOlderCodexNoticeStillWorksOnItsOwn() async throws {
        _ = try await send("POST", "/hooks/codex/notify", ["type": "agent-turn-complete", "thread-id": "thread-1", "cwd": "/Users/example/code/storefront"])
        let found = try await session("thread-1")
        XCTAssertEqual(found?["state"] as? String, "completed")
    }

    // MARK: cards and questions from an agent

    func cardsNow() async throws -> [[String: Any]] { (try await state()["cards"] as? [[String: Any]]) ?? [] }

    func testAnAgentPutsACardOnThePanelChangesItAndTakesItAway() async throws {
        let made = try await send("POST", "/hooks/agent/deployer/card", ["id": "deploy", "title": "Deploying storefront", "text": "Building.\nThen uploading.", "progress": 40])
        XCTAssertEqual(made.status, 200)
        XCTAssertEqual(made.json["id"] as? String, "deploy")
        var cards = try await cardsNow()
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards.first?["id"] as? String, "deployer/deploy")
        XCTAssertEqual(cards.first?["agent"] as? String, "deployer")
        XCTAssertEqual(cards.first?["text"] as? String, "Building.\nThen uploading.")
        XCTAssertEqual(cards.first?["progress"] as? Double, 40)

        // The same id changes it in place; another agent's card of the same id is its own.
        _ = try await send("POST", "/hooks/agent/deployer/card", ["id": "deploy", "title": "Deploy finished", "progress": 100])
        _ = try await send("POST", "/hooks/agent/tester/card", ["id": "deploy", "title": "Tests passed"])
        cards = try await cardsNow()
        XCTAssertEqual(cards.count, 2)
        XCTAssertEqual(Set(cards.compactMap { $0["title"] as? String }), ["Deploy finished", "Tests passed"])

        // What is not a card is refused, and nothing an agent sends is more than text and a figure.
        for bad: [String: Any] in [["text": "no title"], ["title": "x", "progress": 140], ["title": "x", "progress": true], ["title": "x", "id": "has spaces"], ["remove": true]] {
            let reply = try await send("POST", "/hooks/agent/deployer/card", bad)
            XCTAssertEqual(reply.status, 400, "\(bad)")
        }
        let long = try await send("POST", "/hooks/agent/deployer/card", ["title": String(repeating: "t", count: 500), "text": String(repeating: "x", count: 5000)])
        XCTAssertEqual(long.status, 200)
        let kept = try await cardsNow().first { ($0["title"] as? String)?.hasPrefix("ttt") == true }
        XCTAssertEqual((kept?["title"] as? String)?.count, 80)
        XCTAssertEqual((kept?["text"] as? String)?.count, 400)

        // Taken away by the agent, dismissed from the panel, or gone when its time is up.
        let removed = try await send("POST", "/hooks/agent/deployer/card", ["id": "deploy", "remove": true])
        XCTAssertEqual(removed.json["removed"] as? Bool, true)
        let dismissed = try await send("POST", "/api/actions/dismiss_card", ["id": "tester/deploy"])
        XCTAssertEqual(dismissed.status, 200)
        let unknown = try await send("POST", "/api/actions/dismiss_card", ["id": "tester/deploy"])
        XCTAssertEqual(unknown.status, 404)
        cards = try await cardsNow()
        XCTAssertEqual(cards.count, 1)
        clock.advance(901)
        cards = try await cardsNow()
        XCTAssertTrue(cards.isEmpty)
    }

    func testAnAgentCannotFloodThePanelWithCards() async throws {
        for index in 0..<60 {
            let reply = try await send("POST", "/hooks/agent/noisy/card", ["title": "Card \(index)"])
            XCTAssertEqual(reply.status, 200)
        }
        let over = try await send("POST", "/hooks/agent/noisy/card", ["title": "One too many"])
        XCTAssertEqual(over.status, 429)
        let shown = try await cardsNow()
        XCTAssertEqual(shown.count, 20, "no more than twenty of one agent's are kept")
        let other = try await send("POST", "/hooks/agent/quiet/card", ["title": "Still welcome"])
        XCTAssertEqual(other.status, 200)
    }

    func testAnAgentAsksAQuestionAndGetsTheAnswerThatWasTapped() async throws {
        async let asked = send("POST", "/hooks/agent/planner/ask", ["session_id": "p1", "question": "Which environment first?", "choices": ["Staging", "Production", "Neither"]])
        let actions = try await waitForPending()
        let action = try XCTUnwrap(actions.first)
        let id = try XCTUnwrap(action["id"] as? String)
        XCTAssertEqual(action["choices"] as? [String], ["Staging", "Production", "Neither"])
        XCTAssertEqual(action["summary"] as? String, "Which environment first?")
        let waiting = try await session("agent/planner/p1")
        XCTAssertEqual(waiting?["agent"] as? String, "planner")
        XCTAssertEqual((waiting?["pending_action"] as? [String: Any])?["choices"] as? [String], ["Staging", "Production", "Neither"])

        // It is answered with one of its own choices and nothing else.
        let approve = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(approve.status, 400)
        let beyond = try await send("POST", "/api/actions/\(id)", ["choice": 3])
        XCTAssertEqual(beyond.status, 400)
        let second = try await send("POST", "/hooks/agent/planner/ask", ["session_id": "p1", "question": "And another?", "choices": ["Yes", "No"]])
        XCTAssertEqual(second.status, 409, "one question at a time from a session")
        let tap = try await send("POST", "/api/actions/\(id)", ["choice": 1])
        XCTAssertEqual(tap.status, 200)
        let reply = try await asked
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.json["choice"] as? String, "Production")
        XCTAssertEqual(reply.json["index"] as? Int, 1)
        let after = try await session("agent/planner/p1")
        XCTAssertEqual(after?["state"] as? String, "running")
    }

    func testAQuestionNobodyAnswersEndsWithAnEmptyReplyAndIsNotLeftOnThePanel() async throws {
        let reply = try await send("POST", "/hooks/agent/planner/ask", ["question": "Anyone there?", "choices": ["Yes", "No"], "hold_seconds": 1])
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.data.count, 0)
        let found = try await session("agent/planner/planner")
        XCTAssertEqual(found?["state"] as? String, "running", "there is no terminal prompt behind a question to keep it waiting")
        XCTAssertTrue(found?["pending_action"] is NSNull)

        for bad: [String: Any] in [["choices": ["a", "b"]], ["question": "q", "choices": ["only one"]], ["question": "q", "choices": ["a", "b", "c", "d", "e"]], ["question": "q", "choices": ["same", "same"]], ["question": "q", "choices": ["a", 2]]] {
            let refused = try await send("POST", "/hooks/agent/planner/ask", bad)
            XCTAssertEqual(refused.status, 400, "\(bad)")
        }
    }

    // MARK: the owner's logo

    func testTheLogoIsServedAsAPictureAndNothingMore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-logo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try startBus { $0.logoFolder = folder }

        let none = try await send("GET", "/logo")
        XCTAssertEqual(none.status, 404)
        let before = try await state()["logo"]
        XCTAssertTrue(before is NSNull)

        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><script>1</script></svg>".utf8).write(to: folder.appendingPathComponent("logo.svg"))
        // The bus looks for it on its tick.
        var version: String?
        for _ in 0..<40 where version == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
            version = try await state()["logo"] as? String
        }
        XCTAssertNotNil(version)

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/logo")!)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "image/svg+xml")
        XCTAssertTrue(http.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("default-src 'none'") == true, "a script inside the picture cannot run")
        XCTAssertFalse(data.isEmpty)

        // Nothing else in the folder is reachable through it.
        try Data("secret".utf8).write(to: folder.appendingPathComponent("layout.json"))
        let other = try await send("GET", "/logo/../layout.json")
        XCTAssertNotEqual(other.status, 200)
    }

    /// A box the bus's closures can count into from its own queue.
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        func add(_ name: String) { lock.lock(); counts[name, default: 0] += 1; lock.unlock() }
        subscript(name: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[name] ?? 0 }
    }

    func testThePanelAsksTheAppToChooseOrRemoveTheLogo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-logo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("logo.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
        let asked = Counter()
        try startBus {
            $0.logoFolder = folder
            $0.panelToken = "panel-secret"
            $0.chooseLogo = { asked.add("choose"); return nil }
            $0.removeLogo = { asked.add("remove"); try? FileManager.default.removeItem(at: file); return nil }
        }
        let panel = ["X-Wingmirror-Panel": "panel-secret"]

        // Like every action, only the panel's own page may ask.
        for name in ["choose_logo", "remove_logo", "show_hidden"] {
            let stranger = try await send("POST", "/api/actions/\(name)", [String: Any]())
            XCTAssertEqual(stranger.status, 403, name)
            XCTAssertEqual(stranger.json["error"] as? String, "not_from_the_panel")
            let guess = try await send("POST", "/api/actions/\(name)", [String: Any](), headers: ["X-Wingmirror-Panel": "a guess"])
            XCTAssertEqual(guess.status, 403, name)
            let read = try await send("GET", "/api/actions/\(name)", headers: panel)
            XCTAssertEqual(read.status, 405, name)
        }
        XCTAssertEqual(asked["choose"], 0)
        XCTAssertEqual(asked["remove"], 0)

        let had = try await send("GET", "/api/state", headers: panel).json["logo"]
        XCTAssertTrue(had is String)
        let choose = try await send("POST", "/api/actions/choose_logo", [String: Any](), headers: panel)
        XCTAssertEqual(choose.status, 200)
        XCTAssertEqual(asked["choose"], 1)
        // Nothing in the request can say which file: whatever is sent, the closure is given nothing.
        let named = try await send("POST", "/api/actions/choose_logo", ["path": "/etc/passwd"], headers: panel)
        XCTAssertEqual(named.status, 200)
        XCTAssertEqual(asked["choose"], 2)

        let remove = try await send("POST", "/api/actions/remove_logo", [String: Any](), headers: panel)
        XCTAssertEqual(remove.status, 200)
        XCTAssertEqual(asked["remove"], 1)
        // Gone from the snapshot at once, not at the next tick.
        let after = try await send("GET", "/api/state", headers: panel).json["logo"]
        XCTAssertTrue(after is NSNull)
    }

    func testLogoActionsAreRefusedWhereNoLogoIsKeptOrTheAppCannot() async throws {
        // A spare port keeps no logo: neither closure is set.
        for name in ["choose_logo", "remove_logo"] {
            let reply = try await send("POST", "/api/actions/\(name)", [String: Any]())
            XCTAssertEqual(reply.status, 400, name)
            XCTAssertEqual(reply.json["error"] as? String, "no_logo_in_this_run", name)
        }
        // And what the app says went wrong is passed on.
        try startBus { $0.chooseLogo = { "chooser_busy" }; $0.removeLogo = { "could_not_remove" } }
        let choose = try await send("POST", "/api/actions/choose_logo", [String: Any]())
        XCTAssertEqual(choose.status, 400)
        XCTAssertEqual(choose.json["error"] as? String, "chooser_busy")
        let remove = try await send("POST", "/api/actions/remove_logo", [String: Any]())
        XCTAssertEqual(remove.json["error"] as? String, "could_not_remove")
    }

    // MARK: the owner's pictures for agents

    /// Fetches a picture with its headers, which `send` does not keep.
    func picture(_ path: String) async throws -> (status: Int, type: String?, policy: String?, sniff: String?, data: Data) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        return (http.statusCode, http.value(forHTTPHeaderField: "Content-Type"), http.value(forHTTPHeaderField: "Content-Security-Policy"), http.value(forHTTPHeaderField: "X-Content-Type-Options"), data)
    }

    func testAnAgentsPictureIsServedAsAPictureAndNothingMore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-icons-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try startBus { $0.agentIconsFolder = folder }

        let none = try await send("GET", "/agent-icons/claude")
        XCTAssertEqual(none.status, 404)
        let before = try await state()["agent_icons"] as? [String: String]
        XCTAssertEqual(before, [:])

        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><script>1</script></svg>".utf8)
        try svg.write(to: folder.appendingPathComponent("claude.svg"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: folder.appendingPathComponent("codex.png"))
        try Data([0xFF, 0xD8, 0xFF]).write(to: folder.appendingPathComponent("copilot.jpg"))
        try Data("RIFF".utf8).write(to: folder.appendingPathComponent("my-agent.webp"))
        // None of these is a picture for an agent: a name no agent can have, a kind that is not
        // a picture, nothing in it, more than a megabyte, and a link to a file elsewhere.
        try svg.write(to: folder.appendingPathComponent("Not An Agent.svg"))
        try Data("secret".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try Data().write(to: folder.appendingPathComponent("empty.png"))
        try Data(count: Bus.agentIconLimit + 1).write(to: folder.appendingPathComponent("huge.png"))
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-outside-\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("linked.png"), withDestinationURL: outside)

        // The bus looks through the folder on its tick.
        var listed: [String: String] = [:]
        for _ in 0..<40 where listed.count < 4 {
            try await Task.sleep(nanoseconds: 50_000_000)
            listed = (try await state()["agent_icons"] as? [String: String]) ?? [:]
        }
        XCTAssertEqual(listed.keys.sorted(), ["claude", "codex", "copilot", "my-agent"])
        XCTAssertTrue(listed["claude"]?.hasPrefix("svg-") == true)

        for (agent, type) in [("claude", "image/svg+xml"), ("codex", "image/png"), ("copilot", "image/jpeg"), ("my-agent", "image/webp")] {
            let found = try await picture("/agent-icons/\(agent)?v=1")
            XCTAssertEqual(found.status, 200, agent)
            XCTAssertEqual(found.type, type, agent)
            XCTAssertEqual(found.sniff, "nosniff", agent)
            // Exactly what the logo is served with: a script inside the picture cannot run.
            XCTAssertEqual(found.policy, "default-src 'none'; style-src 'unsafe-inline'; sandbox", agent)
            XCTAssertFalse(found.data.isEmpty, agent)
        }
        let logo = try await picture("/agent-icons/claude")
        XCTAssertEqual(logo.data, svg)

        // Asked for by the agent's name and nothing else: no ending, no folder, no way out.
        for path in ["/agent-icons/claude.svg", "/agent-icons/notes.txt", "/agent-icons/notes", "/agent-icons/empty", "/agent-icons/huge", "/agent-icons/linked",
                     "/agent-icons/", "/agent-icons/Claude", "/agent-icons/%2e%2e%2fnotes.txt", "/agent-icons/..%2F..%2Fetc%2Fpasswd", "/agent-icons/%2e%2e/%2e%2e/etc/passwd",
                     "/agent-icons/claude/../notes.txt", "/agent-icons/claude%00.svg", "/agent-icons/claude/extra", "/agent-icons//claude"] {
            let reply = try await send("GET", path)
            XCTAssertNotEqual(reply.status, 200, path)
            XCTAssertFalse(String(decoding: reply.data, as: UTF8.self).contains("secret"), path)
        }
        let post = try await send("POST", "/agent-icons/claude", [String: Any]())
        XCTAssertEqual(post.status, 405)

        // A file that changes gets a new stamp, so a widget draws the new one; one that goes is no longer listed.
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><circle r=\"4\"/></svg>".utf8).write(to: folder.appendingPathComponent("claude.svg"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("codex.png"))
        var later = listed
        for _ in 0..<40 where later["claude"] == listed["claude"] || later["codex"] != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
            later = (try await state()["agent_icons"] as? [String: String]) ?? [:]
        }
        XCTAssertNotEqual(later["claude"], listed["claude"])
        XCTAssertNil(later["codex"])
        let gone = try await send("GET", "/agent-icons/codex")
        XCTAssertEqual(gone.status, 404)
    }

    func testThereAreNoAgentPicturesWithoutAFolder() async throws {
        let listed = try await state()["agent_icons"] as? [String: String]
        XCTAssertEqual(listed, [:])
        let reply = try await send("GET", "/agent-icons/claude")
        XCTAssertEqual(reply.status, 404)
    }

    // MARK: when a session at rest last worked

    func testASessionAtRestSaysWhenItLastWorked() async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func lastActive(_ id: String) async throws -> Date? {
            let found = try await session(id)
            XCTAssertNotNil(found?["last_active"], "the field is always there")
            return (found?["last_active"] as? String).flatMap { formatter.date(from: $0) }
        }
        // First heard of at rest, by its status line: when it last worked is not known, and the
        // time it was first heard from must not be given out as that.
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        let unknown = try await lastActive("s1")
        XCTAssertNil(unknown)
        clock.advance(600)
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        let stillUnknown = try await lastActive("s1")
        XCTAssertNil(stillUnknown)

        // At work there is nothing to say.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        let working = try await lastActive("s1")
        XCTAssertNil(working)
        clock.advance(90)
        let stopped = clock.now
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let rested = try await lastActive("s1")
        XCTAssertEqual(try XCTUnwrap(rested).timeIntervalSince(stopped), 0, accuracy: 0.01)

        // Heartbeats while it rests do not move it.
        clock.advance(840)
        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        let later = try await lastActive("s1")
        XCTAssertEqual(try XCTUnwrap(later).timeIntervalSince(stopped), 0, accuracy: 0.01)
        let state = try await session("s1")?["state"] as? String
        XCTAssertEqual(state, "idle")
    }

    func testATurnThatEndsWithoutAChangeOfStateStillCounts() async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func lastActive() async throws -> Date? {
            (try await session("thread-1")?["last_active"] as? String).flatMap { formatter.date(from: $0) }
        }
        // Codex's notice is the first and only word of this thread: it is done from the start,
        // and done again after its next turn, with no change of state in between.
        let first = clock.now
        _ = try await send("POST", "/hooks/codex/notify", ["thread-id": "thread-1", "cwd": "/Users/example/code/reports", "type": "agent-turn-complete"])
        let once = try await lastActive()
        XCTAssertEqual(try XCTUnwrap(once).timeIntervalSince(first), 0, accuracy: 0.01)
        clock.advance(600)
        let second = clock.now
        _ = try await send("POST", "/hooks/codex/notify", ["thread-id": "thread-1", "cwd": "/Users/example/code/reports", "type": "agent-turn-complete"])
        let twice = try await lastActive()
        XCTAssertEqual(try XCTUnwrap(twice).timeIntervalSince(second), 0, accuracy: 0.01)
    }

    func testLayoutsOnTheFinerGridAreAccepted() async throws {
        let fine: [String: Any] = ["grid": 24, "look": ["density": "fine"], "pages": [["id": "a", "name": "A", "look": ["accent": "cyan"],
            "widgets": [["widget": "clock", "col": 21, "row": 7, "cols": 3, "rows": 1, "settings": [String: Any]()]]]]]
        let saved = try await send("PUT", "/api/layout", fine)
        XCTAssertEqual(saved.status, 200)
        XCTAssertEqual(saved.json["grid"] as? Int, 24)
        let beyond: [String: Any] = ["pages": [["widgets": [["widget": "clock", "col": 25, "row": 0, "cols": 1, "rows": 1]]]]]
        let refused = try await send("PUT", "/api/layout", beyond)
        XCTAssertEqual(refused.status, 400)
    }

    // MARK: only the panel answers

    func testAnotherProgramCannotAnswerARequest() async throws {
        try startBus { $0.panelToken = "panel-secret"; $0.adminToken = "app-secret" }
        async let held = send("POST", "/hooks/claude/permission", bash)
        // This test reads the state as the panel does, with its secret.
        func waiting() async throws -> [[String: Any]] {
            let reply = try await send("GET", "/api/state", headers: ["X-Wingmirror-Panel": "panel-secret"])
            return (reply.json["pending"] as? [[String: Any]]) ?? []
        }
        var actions: [[String: Any]] = []
        for _ in 0..<100 where actions.isEmpty {
            actions = try await waiting()
            if actions.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        let id = try XCTUnwrap(actions.first?["id"] as? String)

        // Neither reading what is waiting nor answering it is open to another program.
        let peek = try await send("GET", "/api/state")
        XCTAssertEqual(peek.status, 403)
        let health = try await send("GET", "/api/health")
        XCTAssertEqual(health.status, 200)
        var plain = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/api/stream")!)
        plain.timeoutInterval = 5
        let refusedStream = URLSession.shared.webSocketTask(with: plain)
        refusedStream.resume()
        do {
            _ = try await refusedStream.receive()
            XCTFail("a stream without the secret must not open")
        } catch {}
        let stream = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/api/stream")!, protocols: ["wingmirror", "panel-secret"])
        stream.resume()
        let first = try await stream.receive()
        if case .string(let text) = first { XCTAssertTrue(text.contains("\"snapshot\"")) } else { XCTFail("expected a snapshot") }
        stream.cancel(with: .goingAway, reason: nil)

        let stranger = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(stranger.status, 403)
        XCTAssertEqual(stranger.json["error"] as? String, "not_from_the_panel")
        let guess = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"], headers: ["X-Wingmirror-Panel": "a guess"])
        XCTAssertEqual(guess.status, 403)
        for (method, path) in [("PUT", "/api/layout"), ("PUT", "/api/display"), ("PUT", "/api/display/rules"), ("POST", "/api/display/reset"), ("POST", "/api/actions/open_terminal")] {
            let reply = try await send(method, path, ["pages": [Any]()])
            XCTAssertEqual(reply.status, 403, "\(method) \(path)")
        }
        let stillWaiting = try await waiting()
        XCTAssertEqual(stillWaiting.count, 1)

        // The hooks an agent reports through stay open: they carry no decision.
        let hook = try await send("POST", "/hooks/claude/statusline", statusLine("other"))
        XCTAssertEqual(hook.status, 204)

        // The panel's page and the app can.
        let fromApp = try await send("PUT", "/api/display/rules", ["wake_on_attention": true], headers: ["X-Wingmirror-Admin": "app-secret"])
        XCTAssertEqual(fromApp.status, 200)
        let tap = try await send("POST", "/api/actions/\(id)", ["behavior": "deny"], headers: ["X-Wingmirror-Panel": "panel-secret"])
        XCTAssertEqual(tap.status, 200)
        let reply = try await held
        let decision = (reply.json["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        XCTAssertEqual(decision?["behavior"] as? String, "deny")
    }

    // MARK: malformed requests

    /// Sends raw bytes to the bus and returns whatever comes back before the connection closes.
    func rawExchange(_ bytes: Data) throws -> String {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        XCTAssertEqual(connected, 0)
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, bytes.count) }
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            received.append(buffer, count: count)
        }
        return String(decoding: received, as: UTF8.self)
    }

    func testAChunkSizeTooLargeToAddToIsRefused() async throws {
        let request = "POST /hooks/claude/turn HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n7fffffffffffffff\r\nabc"
        let reply = try rawExchange(Data(request.utf8))
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 400"), reply)
        let health = try await send("GET", "/api/health")
        XCTAssertEqual(health.status, 200, "the bus is still running")
    }

    func testAFrameLengthWithItsTopBitSetClosesTheStream() async throws {
        let upgrade = "GET /api/stream HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n"
        // A masked binary frame claiming a 64-bit length of 0x8000000000000000.
        let frame: [UInt8] = [0x82, 0xFF, 0x80, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4]
        let reply = try rawExchange(Data(upgrade.utf8) + Data(frame))
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 101"), reply)
        let health = try await send("GET", "/api/health")
        XCTAssertEqual(health.status, 200, "the bus is still running")
    }

    // MARK: stream

    func receiveJSON(_ task: URLSessionWebSocketTask) async throws -> [String: Any] {
        guard case .string(let text) = try await task.receive() else { return [:] }
        return ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]) ?? [:]
    }

    /// Reads frames until one of the wanted type arrives.
    func next(_ type: String, from task: URLSessionWebSocketTask) async throws -> [String: Any] {
        for _ in 0..<50 {
            let frame = try await receiveJSON(task)
            if frame["type"] as? String == type { return frame }
        }
        XCTFail("no \(type) frame")
        return [:]
    }

    func testStreamPushesSnapshotOnConnectOnChangeAndTicks() async throws {
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/api/stream")!)
        task.resume()
        defer { task.cancel(with: .goingAway, reason: nil) }

        let first = try await receiveJSON(task)
        XCTAssertEqual(first["type"] as? String, "snapshot")
        XCTAssertEqual(((first["state"] as? [String: Any])?["sessions"] as? [Any])?.count, 0)

        _ = try await send("POST", "/hooks/claude/statusline", statusLine())
        let update = try await next("snapshot", from: task)
        let sessions = (update["state"] as? [String: Any])?["sessions"] as? [[String: Any]]
        XCTAssertEqual(sessions?.first?["id"] as? String, "s1")

        let tick = try await next("tick", from: task)
        XCTAssertNotNil(tick["at"] as? String)

        // A session going stale is pushed without any request arriving.
        clock.advance(121)
        var sawStale = false
        for _ in 0..<50 where !sawStale {
            let frame = try await next("snapshot", from: task)
            let list = (frame["state"] as? [String: Any])?["sessions"] as? [[String: Any]]
            sawStale = list?.first?["stale"] as? Bool == true
        }
        XCTAssertTrue(sawStale)
    }

    func testStreamRefusesForeignOrigin() async throws {
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/api/stream")!)
        request.setValue("https://example.com", forHTTPHeaderField: "Origin")
        let task = URLSession.shared.webSocketTask(with: request)
        task.resume()
        do {
            _ = try await task.receive()
            XCTFail("the upgrade should have been refused")
        } catch {
            XCTAssertEqual((task.response as? HTTPURLResponse)?.statusCode, 403)
        }
    }
}
