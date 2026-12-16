import XCTest
@testable import WingmirrorBus

/// Token totals read from a transcript captured from a real session (Tests/fixtures/claude-transcripts).
final class TranscriptUsageTests: XCTestCase {
    var root: URL!
    var transcript: URL!
    var utc = Calendar(identifier: .gregorian)
    let recordedDay = Date(timeIntervalSince1970: 1_794_852_000)   // 16 Nov 2026, 18:00 UTC

    override func setUpWithError() throws {
        utc.timeZone = TimeZone(identifier: "UTC")!
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/claude-transcripts")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: fixtures, to: root)
        transcript = root.appendingPathComponent("-private-tmp-wm-demo/11111111-2222-4333-8444-555555555555.jsonl")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func scanner(at date: Date) -> TranscriptUsage {
        TranscriptUsage(root: root, now: { date }, calendar: utc)
    }

    func append(_ text: String) throws {
        let handle = try FileHandle(forWritingTo: transcript)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func line(id: String, request: String, at stamp: String, model: String = "claude-fable-5-2", input: Int = 1, output: Int = 10) -> String {
        "{\"type\":\"assistant\",\"timestamp\":\"\(stamp)\",\"requestId\":\"\(request)\",\"message\":{\"id\":\"\(id)\",\"model\":\"\(model)\",\"usage\":{\"input_tokens\":\(input),\"output_tokens\":\(output),\"cache_creation_input_tokens\":0,\"cache_read_input_tokens\":100}}}\n"
    }

    func testAddsUpTheRecordedSession() {
        let totals = scanner(at: recordedDay).scan()
        XCTAssertEqual(totals.input, 20)
        XCTAssertEqual(totals.output, 402)
        XCTAssertEqual(totals.cacheCreation, 63334)
        XCTAssertEqual(totals.cacheRead, 646_768)
        XCTAssertEqual(totals.messages, 7)
    }

    func testAMessageWrittenSeveralTimesCountsOnce() throws {
        // Claude Code writes one line per content block, each with the message's usage.
        let lines = try String(contentsOf: transcript, encoding: .utf8).split(separator: "\n").filter { $0.contains("\"assistant\"") }
        try append(lines.joined(separator: "\n") + "\n" + lines.joined(separator: "\n") + "\n")
        let totals = scanner(at: recordedDay).scan()
        XCTAssertEqual(totals.output, 402)
        XCTAssertEqual(totals.messages, 7)
    }

    func testReadsOnlyWhatWasAppended() throws {
        let usage = scanner(at: recordedDay)
        XCTAssertEqual(usage.scan().messages, 7)
        XCTAssertEqual(usage.scan().messages, 7, "a second scan with nothing new changes nothing")

        try append(line(id: "msg_new", request: "req_new", at: "2026-11-16T17:59:00.000Z", input: 5, output: 50))
        let after = usage.scan()
        XCTAssertEqual(after.messages, 8)
        XCTAssertEqual(after.input, 25)
        XCTAssertEqual(after.output, 452)

        // A line still being written is left until its newline arrives.
        let partial = line(id: "msg_partial", request: "req_partial", at: "2026-11-16T17:59:30.000Z", output: 7)
        try append(String(partial.dropLast(20)))
        XCTAssertEqual(usage.scan().messages, 8)
        try append(String(partial.suffix(20)))
        let complete = usage.scan()
        XCTAssertEqual(complete.messages, 9)
        XCTAssertEqual(complete.output, 459)
    }

    func testIgnoresOtherDaysSyntheticMessagesAndOtherLineTypes() throws {
        try append(line(id: "msg_yesterday", request: "req_y", at: "2026-11-15T23:59:59.000Z", output: 999))
        try append(line(id: "msg_synthetic", request: "req_s", at: "2026-11-16T12:00:00.000Z", model: "<synthetic>", output: 999))
        try append("{\"type\":\"user\",\"timestamp\":\"2026-11-16T12:00:00.000Z\",\"message\":{\"usage\":{\"output_tokens\":999}}}\n")
        try append("not json at all \"usage\"\n")
        let totals = scanner(at: recordedDay).scan()
        XCTAssertEqual(totals.output, 402)
        XCTAssertEqual(totals.messages, 7)
    }

    func testANewDayStartsFromZero() {
        var date = recordedDay
        let usage = TranscriptUsage(root: root, now: { date }, calendar: utc)
        XCTAssertEqual(usage.scan().messages, 7)
        date = recordedDay.addingTimeInterval(86_400)
        XCTAssertEqual(usage.scan(), TokenTotals())
    }

    func testAMissingFolderIsJustEmpty() {
        let usage = TranscriptUsage(root: root.appendingPathComponent("nope"), now: { self.recordedDay }, calendar: utc)
        XCTAssertEqual(usage.scan(), TokenTotals())
    }
}

/// What the Usage page reads from the snapshot.
final class UsageSnapshotTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    var clock: TestClock!

    override func tearDown() {
        bus?.stop()
    }

    func start(_ adjust: (inout BusConfig) -> Void = { _ in }) throws {
        clock = TestClock()
        var config = BusConfig()
        config.port = 0
        config.now = { [clock] in clock!.now }
        adjust(&config)
        bus = Bus(config: config)
        port = try bus.start()
    }

    func post(_ path: String, _ body: [String: Any]) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await URLSession.shared.data(for: request)
    }

    func state() async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testTokensAreAbsentUntilATranscriptFolderIsGiven() async throws {
        try start()
        let usage = try await state()["usage"] as? [String: Any]
        XCTAssertTrue(usage?["tokens"] is NSNull)
    }

    func testTokensAppearInTheSnapshot() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/claude-transcripts")
        // The bus uses the local calendar, so place "now" late on the recorded day in local time.
        var local = Calendar.current
        local.timeZone = .current
        let noon = local.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 23, minute: 30))!
        clock = TestClock()
        var config = BusConfig()
        config.port = 0
        config.now = { noon }
        config.claudeTranscripts = fixtures
        bus = Bus(config: config)
        port = try bus.start()

        var tokens: [String: Any]?
        for _ in 0..<100 where tokens == nil {
            tokens = (try await state()["usage"] as? [String: Any])?["tokens"] as? [String: Any]
            if tokens == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        let found = try XCTUnwrap(tokens)
        XCTAssertEqual(found["day"] as? String, "2026-11-16")
        XCTAssertEqual(found["estimate"] as? Bool, true)
        let claude = (found["agents"] as? [String: Any])?["claude"] as? [String: Any]
        // Messages stamped before local midnight on the 16th are counted; in any timezone the
        // recorded afternoon falls on that day or the totals are simply smaller, never larger.
        XCTAssertLessThanOrEqual(claude?["output"] as? Int ?? .max, 402)
        XCTAssertNotNil(claude?["cache_read"] as? Int)
    }

    func testActivityRecordsEachStateAndKeepsEndedSessions() async throws {
        try start()
        try await post("/hooks/claude/statusline", ["session_id": "s1", "cwd": "/Users/example/code/orders-api"])
        clock.advance(60)
        try await post("/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        clock.advance(120)
        try await post("/hooks/claude/notification", ["session_id": "s1", "notification_type": "agent_needs_input"])
        clock.advance(30)
        try await post("/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])

        let first = try await state()
        var activity = try XCTUnwrap(first["activity"] as? [[String: Any]])
        XCTAssertEqual(activity.count, 1)
        XCTAssertEqual(activity[0]["id"] as? String, "s1")
        XCTAssertEqual(activity[0]["project"] as? String, "orders-api")
        XCTAssertEqual(activity[0]["agent"] as? String, "claude")
        var segments = try XCTUnwrap(activity[0]["segments"] as? [[String: Any]])
        XCTAssertEqual(segments.map { $0["state"] as? String }, ["idle", "running", "needs_input", "idle"])
        XCTAssertEqual(segments[0]["to"] as? String, segments[1]["from"] as? String)
        XCTAssertTrue(segments[3]["to"] is NSNull, "the current state is still open")

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let from = try XCTUnwrap(formatter.date(from: segments[1]["from"] as! String))
        let to = try XCTUnwrap(formatter.date(from: segments[1]["to"] as! String))
        XCTAssertEqual(to.timeIntervalSince(from), 120, accuracy: 0.01)

        // After the session ends its timeline stays, closed off.
        clock.advance(10)
        try await post("/hooks/claude/session-end", ["session_id": "s1"])
        // The card goes a little after the end is said, in case it was not one.
        clock.advance(21)
        let snapshot = try await state()
        XCTAssertEqual((snapshot["sessions"] as? [Any])?.count, 0)
        activity = try XCTUnwrap(snapshot["activity"] as? [[String: Any]])
        segments = try XCTUnwrap(activity[0]["segments"] as? [[String: Any]])
        XCTAssertEqual(segments.count, 4)
        XCTAssertNotNil(segments[3]["to"] as? String)

        // And is dropped a day later.
        clock.advance(86_500)
        try await post("/hooks/claude/statusline", ["session_id": "s2"])
        let last = try await state()
        let later = try XCTUnwrap(last["activity"] as? [[String: Any]])
        XCTAssertEqual(later.map { $0["id"] as? String }, ["s2"])
    }
}
