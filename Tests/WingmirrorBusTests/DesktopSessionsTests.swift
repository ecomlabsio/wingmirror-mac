import XCTest
@testable import WingmirrorBus

/// What the Claude desktop app lists, for a test to change while a bus is asking.
final class DesktopList: @unchecked Sendable {
    private let lock = NSLock()
    private var listed: [String: DesktopSession] = [:]
    var sessions: [String: DesktopSession] {
        get { lock.lock(); defer { lock.unlock() }; return listed }
        set { lock.lock(); listed = newValue; lock.unlock() }
    }
}

/// The reader of the Claude desktop app's records, pinned to a record from a real installation
/// (Tests/fixtures/claude-desktop, with its ids and folder replaced and everything that is not
/// read here, or is the owner's own words, taken out).
final class DesktopSessionsReaderTests: XCTestCase {
    let cliID = "11111111-2222-4333-8444-555555555555"
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wm-desktop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func fixture() throws -> [String: Any] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/claude-desktop/local-session.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    /// Puts a record where the desktop app keeps them, two folders down, and says where.
    @discardableResult
    func put(_ record: Any, named name: String = "local_aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee.json", raw: Data? = nil) throws -> URL {
        let inner = folder.appendingPathComponent("cccccccc-1111-4222-8333-444444444444/dddddddd-1111-4222-8333-444444444444", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let file = inner.appendingPathComponent(name)
        try (raw ?? JSONSerialization.data(withJSONObject: record)).write(to: file)
        return file
    }

    func testARecordIsReadByTheIdItsHooksCarry() throws {
        try put(fixture())
        let found = DesktopSessions(folder: folder).read()
        XCTAssertEqual(Array(found.keys), [cliID], "known by the id Claude Code's hooks carry, not the desktop app's own")
        XCTAssertEqual(found[cliID]?.archived, false)
        XCTAssertEqual(found[cliID]?.lastActive, Date(timeIntervalSince1970: 1_795_600_900))
    }

    func testAnArchivedRecordSaysSo() throws {
        var record = try fixture()
        record["isArchived"] = true
        try put(record)
        XCTAssertEqual(DesktopSessions(folder: folder).read()[cliID]?.archived, true)
    }

    func testARecordWithAKeyMissingIsNotOne() throws {
        for key in ["cliSessionId", "isArchived"] {
            var record = try fixture()
            record[key] = nil
            try put(record)
            XCTAssertTrue(DesktopSessions(folder: folder).read().isEmpty, "without \(key)")
        }
        // When it was last active is not needed to know it is there.
        var record = try fixture()
        record["lastActivityAt"] = nil
        try put(record)
        let found = DesktopSessions(folder: folder).read()
        XCTAssertEqual(found[cliID]?.archived, false)
        XCTAssertNil(found[cliID]?.lastActive)
    }

    func testARecordWithAValueOfTheWrongKindIsNotOne() throws {
        let wrong: [(String, Any)] = [("cliSessionId", 7), ("cliSessionId", ""), ("cliSessionId", NSNull()), ("isArchived", "false"), ("isArchived", 0),
                                      ("isArchived", NSNull()), ("lastActivityAt", "yesterday")]
        for (key, value) in wrong {
            var record = try fixture()
            record[key] = value
            try put(record)
            XCTAssertTrue(DesktopSessions(folder: folder).read().isEmpty, "\(key) as \(value)")
        }
        for raw in ["", "{", "[]", "\"local\"", "{\"cliSessionId\": "] {
            try put([:], raw: Data(raw.utf8))
            XCTAssertTrue(DesktopSessions(folder: folder).read().isEmpty, raw)
        }
    }

    func testAFolderThatIsEmptyOrNotThereListsNothing() throws {
        XCTAssertTrue(DesktopSessions(folder: folder).read().isEmpty)
        XCTAssertTrue(DesktopSessions(folder: folder.appendingPathComponent("nowhere")).read().isEmpty)
        // Folders with no records in them, and a record that is not where records are kept.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("a/b"), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: fixture()).write(to: folder.appendingPathComponent("local_stray.json"))
        try JSONSerialization.data(withJSONObject: fixture()).write(to: folder.appendingPathComponent("a/local_stray.json"))
        XCTAssertTrue(DesktopSessions(folder: folder).read().isEmpty)
    }

    func testOnlyRecordFilesAreRead() throws {
        // The desktop app keeps other files beside its records.
        try put(fixture(), named: "scheduled-tasks.json")
        try put(fixture(), named: "local_notes.txt")
        XCTAssertTrue(DesktopSessions(folder: folder).read().isEmpty)
    }

    func testAChangeIsSeenAndADeletedRecordIsGone() throws {
        let reader = DesktopSessions(folder: folder)
        var record = try fixture()
        let file = try put(record)
        XCTAssertEqual(reader.read()[cliID]?.archived, false)
        XCTAssertEqual(reader.read()[cliID]?.archived, false, "asked again with nothing changed")

        record["isArchived"] = true
        record["lastActivityAt"] = 1_795_600_950_000
        try put(record)
        XCTAssertEqual(reader.read()[cliID]?.archived, true)

        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(reader.read().isEmpty)
    }

    func testARecordThatCannotBeReadForAMomentKeepsItsLastAnswer() throws {
        let reader = DesktopSessions(folder: folder)
        let whole = try JSONSerialization.data(withJSONObject: fixture())
        try put([:], raw: whole)
        XCTAssertEqual(reader.read()[cliID]?.archived, false)
        // Caught half written.
        try put([:], raw: whole.prefix(whole.count / 2))
        XCTAssertEqual(reader.read()[cliID]?.archived, false, "what it said before stands")
        // A file that never was a record gets no such allowance.
        try put([:], named: "local_other.json", raw: whole.prefix(whole.count / 2))
        XCTAssertEqual(reader.read().count, 1)
    }

    func testTwoRecordsOfOneSessionAreArchivedOnlyWhenBothAre() throws {
        var record = try fixture()
        record["isArchived"] = true
        try put(record)
        try put(fixture(), named: "local_ffffffff-bbbb-4ccc-8ddd-eeeeeeeeeeee.json")
        XCTAssertEqual(DesktopSessions(folder: folder).read()[cliID]?.archived, false)
    }
}

/// How the bus treats a Claude Code session the Claude desktop app lists, and that it treats
/// every other session as it did.
final class DesktopSessionLifecycleTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    var clock: TestClock!
    var desktop: DesktopList!
    var endsAsked = 0

    override func setUpWithError() throws {
        clock = TestClock()
        desktop = DesktopList()
        desktop.sessions = ["d1": DesktopSession(archived: false)]
        var config = BusConfig()
        config.port = 0
        config.tickSeconds = 0.1
        config.desktopCheckSeconds = 0.05
        config.now = { [clock] in clock!.now }
        config.desktopSessions = { [desktop] in desktop!.sessions }
        config.endSession = { [weak self] _, _, _ in
            self?.endsAsked += 1
            return true
        }
        bus = Bus(config: config)
        port = try bus.start()
    }

    override func tearDown() {
        bus.stop()
        bus = nil
    }

    @discardableResult
    func send(_ method: String, _ path: String, _ body: Any? = nil) async throws -> Reply {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        request.timeoutInterval = 10
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return Reply(status: (response as! HTTPURLResponse).statusCode, data: data)
    }

    func session(_ id: String) async throws -> [String: Any]? {
        (try await send("GET", "/api/state").json["sessions"] as? [[String: Any]])?.first { $0["id"] as? String == id }
    }

    /// A turn as its hooks tell it: a prompt, a tool, and the stop.
    func turn(_ id: String) async throws {
        try await send("POST", "/hooks/claude/turn", ["session_id": id, "cwd": "/Users/example/code/wm-demo", "hook_event_name": "UserPromptSubmit"])
        try await send("POST", "/hooks/claude/tool-start", ["session_id": id, "hook_event_name": "PreToolUse", "tool_name": "Read", "tool_use_id": "t1", "tool_input": ["file_path": "/a/b.swift"]])
        try await send("POST", "/hooks/claude/tool-done", ["session_id": id, "hook_event_name": "PostToolUse", "tool_name": "Read", "tool_use_id": "t1", "tool_input": ["file_path": "/a/b.swift"]])
        try await send("POST", "/hooks/claude/turn", ["session_id": id, "hook_event_name": "Stop"])
    }

    func end(_ id: String) async throws {
        let reply = try await send("POST", "/hooks/claude/session-end", ["session_id": id, "hook_event_name": "SessionEnd", "reason": "other"])
        XCTAssertEqual(reply.status, 204)
    }

    /// Waits for the bus to have asked again what the desktop app lists.
    func waitUntilGone(_ id: String) async throws {
        for _ in 0..<200 {
            if try await session(id) == nil { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("\(id) is still on the panel")
    }

    func testADesktopSessionKeepsItsCardBetweenTurns() async throws {
        try await turn("d1")
        let first = try await session("d1")
        XCTAssertEqual(first?["state"] as? String, "idle")

        // Nothing is heard between turns, and that is not its having gone quiet.
        clock.advance(121)
        let resting = try await session("d1")
        XCTAssertEqual(resting?["stale"] as? Bool, false, "it has no status line to miss")

        // The desktop app stops the program a couple of minutes after the turn.
        try await end("d1")
        clock.advance(21)
        let kept = try await session("d1")
        XCTAssertEqual(kept?["state"] as? String, "idle", "the end that follows a turn is not the session's end")
        XCTAssertEqual(kept?["stale"] as? Bool, false)

        clock.advance(3 * 3600)
        let later = try await session("d1")
        XCTAssertEqual(later?["stale"] as? Bool, false)

        // The next turn is the same card.
        try await send("POST", "/hooks/claude/turn", ["session_id": "d1", "hook_event_name": "UserPromptSubmit"])
        let again = try await session("d1")
        XCTAssertEqual(again?["state"] as? String, "running")
        XCTAssertEqual(again?["started_at"] as? String, first?["started_at"] as? String, "the same card, not a new one")
        XCTAssertEqual(again?["project"] as? String, "wm-demo")
        let sessions = (try await send("GET", "/api/state").json["sessions"] as? [[String: Any]]) ?? []
        XCTAssertEqual(sessions.count, 1)
    }

    func testADesktopSessionGoesAfterSixHoursWithNothingHeard() async throws {
        try await turn("d1")
        try await end("d1")
        clock.advance(6 * 3600 - 60)
        let kept = try await session("d1")
        XCTAssertNotNil(kept)
        clock.advance(61)
        let gone = try await session("d1")
        XCTAssertNil(gone)

        // Its next hook brings it back.
        try await send("POST", "/hooks/claude/turn", ["session_id": "d1", "hook_event_name": "UserPromptSubmit"])
        let back = try await session("d1")
        XCTAssertEqual(back?["state"] as? String, "running")
    }

    func testADesktopSessionGoesWhenItIsArchived() async throws {
        try await turn("d1")
        try await end("d1")
        clock.advance(600)
        desktop.sessions = ["d1": DesktopSession(archived: true)]
        try await waitUntilGone("d1")
    }

    func testADesktopSessionGoesWhenItIsDeleted() async throws {
        try await turn("d1")
        clock.advance(30)
        desktop.sessions = [:]
        try await waitUntilGone("d1")
    }

    func testASessionTheDesktopAppComesToListIsKeptFromThen() async throws {
        // Its record was not there, or not complete, when the first turn was heard.
        try await turn("d2")
        desktop.sessions = ["d1": DesktopSession(archived: false), "d2": DesktopSession(archived: false)]
        clock.advance(121)
        for _ in 0..<200 {
            if try await session("d2")?["stale"] as? Bool == false { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await end("d2")
        clock.advance(1800)
        let kept = try await session("d2")
        XCTAssertEqual(kept?["state"] as? String, "idle")
        XCTAssertEqual(kept?["stale"] as? Bool, false)
    }

    func testAnEndInTheMiddleOfADesktopSessionsTurnIsBelieved() async throws {
        try await send("POST", "/hooks/claude/turn", ["session_id": "d1", "hook_event_name": "UserPromptSubmit"])
        try await end("d1")
        clock.advance(21)
        let gone = try await session("d1")
        XCTAssertNil(gone, "only the end that follows a finished turn is set aside")
    }

    func testARunWithNoTerminalThatTheDesktopAppDoesNotListEndsAsBefore() async throws {
        // `claude -p`, a script, a check on a build server: hooks and no status line.
        try await turn("headless")
        clock.advance(121)
        let quiet = try await session("headless")
        XCTAssertEqual(quiet?["stale"] as? Bool, true, "silence still means what it did")
        try await end("headless")
        let lingering = try await session("headless")
        XCTAssertNotNil(lingering)
        clock.advance(21)
        let gone = try await session("headless")
        XCTAssertNil(gone)

        // And one that never says it ended is dropped for its silence.
        try await turn("silent")
        clock.advance(601)
        let dropped = try await session("silent")
        XCTAssertNil(dropped)
    }

    func testATerminalSessionBehavesAsBeforeEvenWhenTheDesktopAppListsIt() async throws {
        // A session begun in a terminal can come to have a record in the desktop app.
        let line: [String: Any] = ["session_id": "d1", "cwd": "/Users/example/code/wm-demo", "workspace": ["current_dir": "/Users/example/code/wm-demo"]]
        try await send("POST", "/hooks/claude/statusline", line)
        try await turn("d1")
        clock.advance(121)
        let quiet = try await session("d1")
        XCTAssertEqual(quiet?["stale"] as? Bool, true, "its heartbeat has stopped")

        try await send("POST", "/hooks/claude/statusline", line)
        try await end("d1")
        clock.advance(21)
        let gone = try await session("d1")
        XCTAssertNil(gone, "its end is its end")

        // A status line heard after its hooks changes it back to a terminal session too.
        try await turn("d1")
        try await send("POST", "/hooks/claude/statusline", line)
        clock.advance(601)
        let dropped = try await session("d1")
        XCTAssertNil(dropped)
    }

    func testADesktopSessionsCardCanBePutAwayAndComesBackWithItsNextTurn() async throws {
        try await turn("d1")
        try await end("d1")
        let hidden = try await send("POST", "/api/actions/hide_session", ["session_id": "d1"])
        XCTAssertEqual(hidden.status, 200)
        let away = try await session("d1")
        XCTAssertNil(away)
        let listed = (try await send("GET", "/api/state").json["hidden"] as? [[String: Any]]) ?? []
        XCTAssertEqual(listed.compactMap { $0["id"] as? String }, ["d1"])

        try await send("POST", "/hooks/claude/turn", ["session_id": "d1", "hook_event_name": "UserPromptSubmit"])
        let back = try await session("d1")
        XCTAssertEqual(back?["state"] as? String, "running")
    }

    func testEndingADesktopSessionFromThePanelIsRefusedWithoutLookingForAProcess() async throws {
        try await turn("d1")
        let refused = try await send("POST", "/api/actions/end_session", ["session_id": "d1"])
        XCTAssertEqual(refused.status, 409)
        XCTAssertEqual(refused.json["error"] as? String, "in_desktop_app")
        XCTAssertEqual(endsAsked, 0, "no process is looked for: the only one in its folder would be some other session's")
        let still = try await session("d1")
        XCTAssertNotNil(still)

        // Any other Claude Code session is looked for as before.
        try await turn("headless")
        let ended = try await send("POST", "/api/actions/end_session", ["session_id": "headless"])
        XCTAssertEqual(ended.status, 200)
        XCTAssertEqual(endsAsked, 1)
    }

    func testAnArchivedRecordKeepsNothing() async throws {
        desktop.sessions = ["old": DesktopSession(archived: true)]
        try await Task.sleep(nanoseconds: 200_000_000)
        try await turn("old")
        clock.advance(121)
        let quiet = try await session("old")
        XCTAssertEqual(quiet?["stale"] as? Bool, true)
        try await end("old")
        clock.advance(21)
        let gone = try await session("old")
        XCTAssertNil(gone)
    }
}
