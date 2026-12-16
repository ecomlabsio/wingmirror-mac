import XCTest
@testable import WingmirrorBus

/// Replays the payloads captured from a real Claude Code session (Tests/fixtures/claude) through
/// the bus, so the parsers are pinned to what Claude Code actually sends.
final class FixtureTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    let sessionID = "11111111-2222-4333-8444-555555555555"

    override func setUpWithError() throws {
        var config = BusConfig()
        config.port = 0
        config.mainHoldSeconds = 5
        // Replay while the fixture's weekly quota is current, regardless of today's date.
        config.now = { Date(timeIntervalSince1970: 1_799_900_000) }
        // No wait after a session says it has ended: this test follows one real session through.
        config.endGrace = 0
        bus = Bus(config: config)
        port = try bus.start()
    }

    override func tearDown() {
        bus.stop()
    }

    func fixture(_ name: String) throws -> Data {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/claude")
        return try Data(contentsOf: folder.appendingPathComponent(name + ".json"))
    }

    func post(_ path: String, _ name: String) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = "POST"
        request.httpBody = try fixture(name)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, data)
    }

    func state() async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func session() async throws -> [String: Any]? {
        (try await state()["sessions"] as? [[String: Any]])?.first { $0["id"] as? String == sessionID }
    }

    func testARealSessionFromStartToFinish() async throws {
        // Status line: the session appears, idle, with its model, folder, context and quota.
        let statusLine = try await post("/hooks/claude/statusline", "status-line")
        XCTAssertEqual(statusLine.status, 204)
        let found = try await session()
        var record = try XCTUnwrap(found)
        XCTAssertEqual(record["agent"] as? String, "claude")
        XCTAssertEqual(record["project"] as? String, "wm-demo")
        XCTAssertEqual(record["cwd"] as? String, "/private/tmp/wm-demo")
        XCTAssertEqual(record["model"] as? String, "Fable 5.2")
        XCTAssertEqual(record["context_pct"] as? Double, 10)
        XCTAssertEqual(record["context_history"] as? [Double], [10])
        XCTAssertEqual(record["cost_usd"] as? Double, 0.05)
        XCTAssertEqual(record["lines_added"] as? Int, 0)
        XCTAssertEqual(record["lines_removed"] as? Int, 0)
        XCTAssertEqual((record["recent_tools"] as? [Any])?.count, 0)
        XCTAssertEqual(record["state"] as? String, "idle")
        let usage = ((try await state()["usage"] as? [String: Any])?["raw"] as? [String: Any])?["rate_limits"] as? [String: Any]
        XCTAssertNil(usage?["five_hour"], "this status line reports only the weekly window")
        XCTAssertEqual((usage?["seven_day"] as? [String: Any])?["used_percentage"] as? Double, 24)

        // A prompt starts the turn.
        let prompt = try await post("/hooks/claude/turn", "user-prompt-submit")
        XCTAssertEqual(prompt.status, 204)
        let afterPrompt = try await session()
        XCTAssertEqual(afterPrompt?["state"] as? String, "running")

        // The permission request is held; the matching tool completion (a keyboard answer) releases it.
        async let held = post("/hooks/claude/permission", "permission-request")
        var pending: [[String: Any]] = []
        for _ in 0..<100 where pending.isEmpty {
            pending = (try await state()["pending"] as? [[String: Any]]) ?? []
            if pending.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        XCTAssertEqual(pending.first?["tool"] as? String, "Bash")
        XCTAssertEqual(pending.first?["summary"] as? String, "echo again > b.txt")
        XCTAssertEqual(pending.first?["detail"] as? String, "# Write \"again\" to b.txt\necho again > b.txt")
        XCTAssertEqual(pending.first?["truncated"] as? Bool, false)
        XCTAssertTrue(pending.first?["agent_id"] is NSNull)
        let waiting = try await session()
        XCTAssertEqual(waiting?["state"] as? String, "waiting_permission")

        // The real PostToolUse carries the same tool_input as the PermissionRequest, which is what the match relies on.
        let done = try await post("/hooks/claude/tool-done", "post-tool-use")
        XCTAssertEqual(done.status, 204)
        let reply = try await held
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.data.count, 0)
        let resumed = try await session()
        XCTAssertEqual(resumed?["state"] as? String, "running")
        let recent = resumed?["recent_tools"] as? [[String: Any]]
        XCTAssertEqual(recent?.count, 1)
        XCTAssertEqual(recent?.first?["tool"] as? String, (resumed?["last_tool"] as? [String: Any])?["tool"] as? String)
        let remaining = try await state()["pending"] as? [Any]
        XCTAssertEqual(remaining?.count, 0)

        // The turn ends, the idle notice arrives, the session closes.
        _ = try await post("/hooks/claude/turn", "stop")
        let stopped = try await session()
        XCTAssertEqual(stopped?["state"] as? String, "idle")
        let notice = try await post("/hooks/claude/notification", "notification-idle-prompt")
        XCTAssertEqual(notice.status, 200)
        let afterNotice = try await session()
        record = try XCTUnwrap(afterNotice)
        XCTAssertEqual(record["state"] as? String, "idle")
        let end = try await post("/hooks/claude/session-end", "session-end")
        XCTAssertEqual(end.status, 204)
        let gone = try await session()
        XCTAssertNil(gone)
    }

    /// The tool-start payload is the captured finish without the fields that exist only once
    /// the tool has run; it has not been captured itself.
    func testAToolStartSaysWhatTheSessionIsDoingUntilItsFinish() async throws {
        _ = try await post("/hooks/claude/statusline", "status-line")
        _ = try await post("/hooks/claude/turn", "user-prompt-submit")
        let started = try await post("/hooks/claude/tool-start", "pre-tool-use")
        XCTAssertEqual(started.status, 204)
        XCTAssertEqual(started.data.count, 0, "the reply never decides anything about the tool")
        let working = try await session()
        let current = working?["current_tool"] as? [String: Any]
        XCTAssertEqual(current?["tool"] as? String, "Bash")
        XCTAssertEqual(current?["summary"] as? String, "echo again > b.txt")
        // The finish carries the same tool_use_id, which is what ends it.
        _ = try await post("/hooks/claude/tool-done", "post-tool-use")
        let finished = try await session()
        XCTAssertTrue(finished?["current_tool"] is NSNull)
        XCTAssertEqual((finished?["last_tool"] as? [String: Any])?["tool"] as? String, "Bash")
    }

    func testHooksCarryNoOriginHeader() throws {
        let headers = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("request-headers")) as? [String: [String: String]])
        for (sender, sent) in headers {
            XCTAssertNil(sent["origin"], sender)
            XCTAssertEqual(sent["host"], "127.0.0.1:7317", sender)
            XCTAssertEqual(sent["content-type"], "application/json", sender)
        }
    }
}
