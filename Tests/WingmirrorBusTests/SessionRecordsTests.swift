import XCTest
@testable import WingmirrorBus

/// Claude Code's own record of a running session, pinned to two captured from a real session
/// (Tests/fixtures/claude/session-record*.json, with ids, names and folders replaced): one
/// taken while a permission prompt was open and one after it had been answered.
final class SessionRecordTests: XCTestCase {
    static func fixture(_ name: String) throws -> Data {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/claude/\(name).json")
        return try Data(contentsOf: file)
    }

    func testARecordWithAPromptOpenSaysSo() throws {
        let record = try XCTUnwrap(ClaudeSessionRecord.parse(Self.fixture("session-record-waiting")))
        XCTAssertEqual(record.pid, 41234)
        XCTAssertEqual(record.sessionID, "11111111-2222-4333-8444-555555555555")
        XCTAssertEqual(record.status, "waiting")
        XCTAssertEqual(record.waitingFor, "permission prompt")
        XCTAssertEqual(record.statusSince, Date(timeIntervalSince1970: 1_796_232_876.663))
        XCTAssertTrue(record.isAsking)
        XCTAssertFalse(record.isSettled)
    }

    func testARecordOfASessionAtWorkSaysNothingIsAsked() throws {
        let record = try XCTUnwrap(ClaudeSessionRecord.parse(Self.fixture("session-record")))
        XCTAssertEqual(record.status, "busy")
        XCTAssertNil(record.waitingFor)
        XCTAssertFalse(record.isAsking)
        XCTAssertTrue(record.isSettled)
    }

    func testWaitingForSomethingElseIsNotAPermissionPrompt() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Self.fixture("session-record-waiting")) as? [String: Any])
        object["waitingFor"] = "input needed"
        let record = try XCTUnwrap(ClaudeSessionRecord.parse(JSONSerialization.data(withJSONObject: object)))
        XCTAssertFalse(record.isAsking)
        XCTAssertFalse(record.isSettled, "a session waiting for anything is not at work or at rest")
    }

    func testAStatusThisWasNotWrittenForIsNeitherAskingNorSettled() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Self.fixture("session-record")) as? [String: Any])
        object["status"] = "paused"
        let record = try XCTUnwrap(ClaudeSessionRecord.parse(JSONSerialization.data(withJSONObject: object)))
        XCTAssertFalse(record.isAsking)
        XCTAssertFalse(record.isSettled)
    }

    func testWhatIsNotARecordIsNotRead() throws {
        let whole = try Self.fixture("session-record")
        XCTAssertNil(ClaudeSessionRecord.parse(whole.prefix(whole.count / 2)), "half a file")
        XCTAssertNil(ClaudeSessionRecord.parse(Data()))
        XCTAssertNil(ClaudeSessionRecord.parse(Data("[]".utf8)))
        for missing in ["pid", "sessionId", "status", "statusUpdatedAt"] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: whole) as? [String: Any])
            object[missing] = nil
            XCTAssertNil(ClaudeSessionRecord.parse(try JSONSerialization.data(withJSONObject: object)), "without \(missing)")
        }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: whole) as? [String: Any])
        object["statusUpdatedAt"] = "yesterday"
        XCTAssertNil(ClaudeSessionRecord.parse(try JSONSerialization.data(withJSONObject: object)))
    }
}

/// When a prompt is taken to have been answered, from what the record says each time it is
/// looked at. Nothing here touches a file or waits: the record and the clock are the test's.
final class PromptWatchTests: XCTestCase {
    let session = "11111111-2222-4333-8444-555555555555"
    let held = Date(timeIntervalSince1970: 1_796_232_876)
    var record: ClaudeSessionRecord?
    var waiting: [() -> Void] = []
    var answers: [Date] = []
    var watch: PromptWatch!

    override func setUp() {
        record = nil
        waiting = []
        answers = []
        watch = PromptWatch(sessionID: session, heldAt: held, read: { [unowned self] in self.record },
                            later: { [unowned self] _, work in self.waiting.append(work) }, answered: { [unowned self] in self.answers.append($0) })
    }

    /// The record says this, set so many seconds after the request was held, and is looked at.
    func says(_ status: String, _ waitingFor: String? = nil, at seconds: TimeInterval, of id: String? = nil) {
        record = ClaudeSessionRecord(pid: 41234, sessionID: id ?? session, status: status, waitingFor: waitingFor, statusSince: held.addingTimeInterval(seconds))
        watch.look()
    }

    func asking(at seconds: TimeInterval) { says("waiting", ClaudeSessionRecord.permissionPrompt, at: seconds) }

    /// The moment for the second look has come.
    func secondLook() {
        let due = waiting
        waiting = []
        due.forEach { $0() }
    }

    func testAPromptThatOpenedAndWentIsAnswered() {
        says("busy", at: -1)
        asking(at: 0.003)
        XCTAssertTrue(waiting.isEmpty)
        says("busy", at: 8.1)
        XCTAssertTrue(answers.isEmpty, "not on the first sight of it")
        secondLook()
        XCTAssertEqual(answers, [held.addingTimeInterval(8.1)], "timed to when the record says the prompt went")
        XCTAssertTrue(watch.finished)
        says("idle", at: 20)
        secondLook()
        XCTAssertEqual(answers.count, 1, "said once")
    }

    func testAPromptRefusedLeavesTheSessionAtRestAndIsAnsweredToo() {
        asking(at: 0.003)
        says("idle", at: 7)
        secondLook()
        XCTAssertEqual(answers, [held.addingTimeInterval(7)])
    }

    func testAPromptStillOpenIsNeverAnswered() {
        asking(at: 0.003)
        for _ in 0..<5 { watch.look() }
        secondLook()
        XCTAssertTrue(answers.isEmpty)
        XCTAssertTrue(waiting.isEmpty)
    }

    func testASessionNeverSeenAskingIsNeverAnswered() {
        // The record may never say a prompt is open, as when its prompts are shown by another
        // program. Then nothing is known, whatever else it says.
        says("busy", at: -1)
        says("busy", at: 2)
        says("idle", at: 9)
        secondLook()
        XCTAssertTrue(answers.isEmpty)
    }

    func testAPromptThatWasOpenBeforeTheRequestWasHeldIsNotThisOne() {
        // An older prompt, from before this request: its going says nothing of this one.
        asking(at: -30)
        says("busy", at: 4)
        secondLook()
        XCTAssertTrue(answers.isEmpty)
        // Then this request's own prompt opens and is answered.
        asking(at: 4.01)
        says("busy", at: 9)
        secondLook()
        XCTAssertEqual(answers, [held.addingTimeInterval(9)])
    }

    func testTheRecordMayBeStampedAMomentBeforeTheRequestIsSeen() {
        asking(at: -0.02)
        says("busy", at: 3)
        secondLook()
        XCTAssertEqual(answers.count, 1)
    }

    func testTheGapBetweenTwoPromptsIsNotAnAnswer() {
        // An earlier prompt is answered and this request's opens a few thousandths of a second
        // later: the record says "busy" in between, then "waiting" again.
        asking(at: 0.003)
        says("busy", at: 5)
        asking(at: 5.02)
        secondLook()
        XCTAssertTrue(answers.isEmpty, "the next prompt had opened by the second look")
        XCTAssertTrue(waiting.isEmpty)
        // And is still not, however long that one stays open.
        watch.look()
        secondLook()
        XCTAssertTrue(answers.isEmpty)
    }

    func testAPromptThatOpenedAndWentAgainBetweenTheTwoLooksIsNotAnswered() {
        asking(at: 0.003)
        says("busy", at: 5)
        asking(at: 5.02)
        says("busy", at: 5.1)
        XCTAssertEqual(waiting.count, 1, "one second look at a time")
        secondLook()
        XCTAssertTrue(answers.isEmpty, "something was asked between the two looks")
        // It is looked at afresh, and answered only if it still holds a moment later.
        XCTAssertEqual(waiting.count, 1)
        secondLook()
        XCTAssertEqual(answers, [held.addingTimeInterval(5.1)])
    }

    func testWaitingForSomethingElseIsNotAnAnswerAndNotAPrompt() {
        says("waiting", "input needed", at: 1)
        says("busy", at: 2)
        secondLook()
        XCTAssertTrue(answers.isEmpty, "never seen asking for permission")
        asking(at: 3)
        says("waiting", "dialog open", at: 4)
        secondLook()
        XCTAssertTrue(answers.isEmpty, "still waiting, for whatever")
    }

    func testAStatusThisWasNotWrittenForIsNotAnAnswer() {
        asking(at: 0.003)
        says("paused", at: 4)
        secondLook()
        XCTAssertTrue(answers.isEmpty)
        XCTAssertTrue(waiting.isEmpty)
    }

    func testARecordThatCannotBeReadChangesNothing() {
        asking(at: 0.003)
        record = nil
        watch.look()
        secondLook()
        XCTAssertTrue(answers.isEmpty)
        // Unreadable at the second look: not answered then, and looked at again when it can be.
        says("busy", at: 6)
        record = nil
        secondLook()
        XCTAssertTrue(answers.isEmpty)
        says("busy", at: 6)
        secondLook()
        XCTAssertEqual(answers.count, 1)
    }

    func testAnotherSessionsRecordChangesNothing() {
        asking(at: 0.003)
        says("busy", at: 5, of: "99999999-2222-4333-8444-555555555555")
        secondLook()
        XCTAssertTrue(answers.isEmpty)
        says("waiting", ClaudeSessionRecord.permissionPrompt, at: 0.003, of: "99999999-2222-4333-8444-555555555555")
        XCTAssertTrue(answers.isEmpty)
    }

    func testAStatusNoNewerThanTheAskingIsNotItsAnswer() {
        asking(at: 2)
        says("busy", at: 1)
        secondLook()
        XCTAssertTrue(answers.isEmpty, "a status set before the prompt opened cannot be its going")
    }

    func testAWatchThatWasStoppedSaysNothing() {
        asking(at: 0.003)
        says("busy", at: 5)
        watch.stop()
        secondLook()
        XCTAssertTrue(answers.isEmpty)
        says("idle", at: 9)
        XCTAssertTrue(waiting.isEmpty)
    }
}

/// The watching of the real files, in a folder of the test's own.
final class SessionRecordsWatchTests: XCTestCase {
    let session = "11111111-2222-4333-8444-555555555555"
    var folder: URL!
    var alive: Set<Int32> = [41234]

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wm-records-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func records() -> ClaudeSessionRecords {
        let alive = alive
        return ClaudeSessionRecords(folder: folder, isRunning: { alive.contains($0) })
    }

    /// Writes a record over the one that is there, as Claude Code does: the same file, in place.
    func put(_ status: String, _ waitingFor: String? = nil, at moment: Date, pid: Int32 = 41234, named name: String? = nil, session id: String? = nil) throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: SessionRecordTests.fixture("session-record")) as? [String: Any])
        object["pid"] = pid
        object["sessionId"] = id ?? session
        object["status"] = status
        object["waitingFor"] = waitingFor
        object["statusUpdatedAt"] = (moment.timeIntervalSince1970 * 1000).rounded()
        let file = folder.appendingPathComponent(name ?? "\(pid).json")
        let data = try JSONSerialization.data(withJSONObject: object)
        if FileManager.default.fileExists(atPath: file.path) {
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
            try handle.close()
        } else {
            try data.write(to: file)
        }
    }

    func testTheSessionsRecordIsFoundByItsId() throws {
        let now = Date()
        try put("busy", at: now)
        try put("idle", at: now, pid: 41235, session: "99999999-2222-4333-8444-555555555555")
        try Data("not a record".utf8).write(to: folder.appendingPathComponent("notes.json"))
        alive = [41234, 41235]
        XCTAssertEqual(records().file(for: session)?.lastPathComponent, "41234.json")
        XCTAssertNil(records().file(for: "00000000-2222-4333-8444-555555555555"))
    }

    func testARecordThatCouldBeAnotherIsNotFollowed() throws {
        let now = Date()
        try put("busy", at: now)
        // Left behind by a process that has gone.
        alive = []
        XCTAssertNil(records().file(for: session))
        // Not named for the process it speaks of.
        alive = [41234]
        try FileManager.default.moveItem(at: folder.appendingPathComponent("41234.json"), to: folder.appendingPathComponent("copy.json"))
        XCTAssertNil(records().file(for: session))
        // Two running processes that both say they are the session.
        try put("busy", at: now)
        try put("busy", at: now, pid: 41236)
        alive = [41234, 41236]
        XCTAssertNil(records().file(for: session))
    }

    func testAnAnswerAtThePromptIsSeenInTheFileAtOnce() throws {
        let held = Date()
        try put("busy", at: held.addingTimeInterval(-5))
        let answered = expectation(description: "answered")
        let said = CaptureBox()
        let stop = records().watch(sessionID: session, heldAt: held) { moment in
            said.add("\(moment.timeIntervalSince1970)", [:], Data())
            answered.fulfill()
        }
        defer { stop() }
        Thread.sleep(forTimeInterval: 0.1)
        try put("waiting", ClaudeSessionRecord.permissionPrompt, at: held.addingTimeInterval(0.003))
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(said.items.isEmpty, "nothing while the prompt is open")
        let went = Date()
        try put("busy", at: went)
        wait(for: [answered], timeout: 3)
        XCTAssertLessThan(Date().timeIntervalSince(went), 1, "within a moment of the file changing")
        XCTAssertEqual(Double(said.items[0].0) ?? 0, (went.timeIntervalSince1970 * 1000).rounded() / 1000, accuracy: 0.002, "timed to what the record says")
    }

    func testNothingIsSaidOfASessionWithNoRecordOrOnceTheWatchIsStopped() throws {
        let held = Date()
        let said = CaptureBox()
        // No record at all: nothing to follow.
        let unfollowed = records()
        let none = unfollowed.watch(sessionID: session, heldAt: held) { _ in said.add("none", [:], Data()) }
        // Asking this waits for the look for its record to have been made, and to have found
        // none, before one is written: otherwise the two race on a slow machine.
        _ = unfollowed.cost
        try put("waiting", ClaudeSessionRecord.permissionPrompt, at: held.addingTimeInterval(0.003))
        // Followed, then stopped before the prompt is answered.
        let stop = records().watch(sessionID: session, heldAt: held) { _ in said.add("stopped", [:], Data()) }
        Thread.sleep(forTimeInterval: 0.1)
        stop()
        try put("busy", at: Date())
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(said.items.isEmpty)
        none()
    }

    func testConcurrentStopsAreIndependentForTwoWatchesOfTheSameRecord() throws {
        let held = Date()
        try put("waiting", ClaudeSessionRecord.permissionPrompt, at: held)
        let reader = records()
        let said = CaptureBox()
        let first = reader.watch(sessionID: session, heldAt: held) { _ in said.add("first", [:], Data()) }
        let answered = expectation(description: "second watch")
        let second = reader.watch(sessionID: session, heldAt: held) { _ in
            said.add("second", [:], Data())
            answered.fulfill()
        }
        defer { second() }
        DispatchQueue.concurrentPerform(iterations: 16) { _ in first() }
        _ = reader.cost // wait for registration and all cancellations
        try put("busy", at: held.addingTimeInterval(2))
        wait(for: [answered], timeout: 3)
        XCTAssertEqual(said.items.map(\.0), ["second"])
    }
}

/// What the bus does with word that a prompt was answered in the session itself, and above all
/// when it does nothing. The watching is the test's own: it keeps what the bus asked to have
/// watched and says "answered" when the test chooses.
extension ContractTests {
    final class Watches: @unchecked Sendable {
        struct Watch {
            let session: String
            let heldAt: Date
            let answered: (Date) -> Void
        }

        private let lock = NSLock()
        private var begun: [Watch] = []
        private var ended = 0
        var all: [Watch] { lock.lock(); defer { lock.unlock() }; return begun }
        var stopped: Int { lock.lock(); defer { lock.unlock() }; return ended }

        func begin(_ session: String, _ heldAt: Date, _ answered: @escaping (Date) -> Void) -> () -> Void {
            lock.lock()
            begun.append(Watch(session: session, heldAt: heldAt, answered: answered))
            lock.unlock()
            return { self.lock.lock(); self.ended += 1; self.lock.unlock() }
        }
    }

    func startWatchedBus(hold: TimeInterval = 5) throws -> Watches {
        let watches = Watches()
        try startBus {
            $0.mainHoldSeconds = hold
            $0.watchPrompt = { watches.begin($0, $1, $2) }
        }
        return watches
    }

    /// Waits for the pending list to be this long, and fails if it does not get there.
    func pendingSettles(at count: Int, _ message: String) async throws {
        for _ in 0..<100 {
            if try await pendingActions().count == count { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail(message)
    }

    func testAnAnswerAtThePromptClearsTheCardAtOnceAndIsTimedToTheAnswer() async throws {
        let watches = try startWatchedBus()
        let start = clock.now
        async let held = send("POST", "/hooks/claude/permission", bash)
        let id = try await waitForPending()[0]["id"] as! String
        XCTAssertEqual(watches.all.map(\.session), ["s1"])
        XCTAssertEqual(watches.all[0].heldAt, start)

        // Answered at the keyboard after three seconds; the command it allowed is still running.
        clock.advance(3.5)
        watches.all[0].answered(start.addingTimeInterval(3))
        let reply = try await held
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.data.count, 0, "let go with no decision: Claude Code already has its answer")
        let left = try await pendingActions()
        XCTAssertTrue(left.isEmpty)
        let found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertEqual(watches.stopped, 1, "the watching ends with the request")
        let late = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(late.status, 409)
        XCTAssertEqual(late.json["outcome"] as? String, "answered_elsewhere")
        let day = try await tallyDay()
        XCTAssertEqual((day["outcomes"] as? [String: Int])?["answered_elsewhere"], 1)
        XCTAssertEqual((day["elsewhere"] as? [String: Any])?["total_seconds"] as? Double, 3, "the answer's own time, not when it was learned")

        // Its tool finishing later finds nothing left to clear, and counts nothing twice.
        clock.advance(40)
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!, "duration_ms": 40_000])
        let after = try await tallyDay()
        XCTAssertEqual((after["elsewhere"] as? [String: Any])?["count"] as? Int, 1)
    }

    func testAnAnswerSaidToBeBeforeTheAskingOrAfterNowIsKeptBetweenTheTwo() async throws {
        let watches = try startWatchedBus()
        let start = clock.now
        async let first = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        clock.advance(4)
        watches.all[0].answered(start.addingTimeInterval(-60))
        _ = try await first
        var elsewhere = try await tallyDay()["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, 0)

        async let second = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        clock.advance(4)
        watches.all[1].answered(clock.now.addingTimeInterval(600))
        _ = try await second
        elsewhere = try await tallyDay()["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, 4)
    }

    func testWithTwoRequestsOfASessionWaitingNeitherIsClearedByTheRecord() async throws {
        let watches = try startWatchedBus(hold: 0.8)
        let other = bash.merging(["tool_input": ["command": "git push"]]) { $1 }
        async let first = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        async let second = send("POST", "/hooks/claude/permission", other)
        _ = try await waitForPending(count: 2)
        XCTAssertEqual(watches.all.count, 2)

        // The record has one status for the session: it cannot say which prompt was answered.
        watches.all[0].answered(clock.now)
        watches.all[1].answered(clock.now)
        try await Task.sleep(nanoseconds: 150_000_000)
        let waiting = try await pendingActions()
        XCTAssertEqual(waiting.count, 2, "both still on the panel, both still to be tapped")
        let found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")
        for (action, behavior) in zip(waiting, ["allow", "deny"]) { _ = try await send("POST", "/api/actions/\(action["id"] as! String)", ["behavior": behavior]) }
        let replies = try await [first, second]
        XCTAssertEqual(replies.filter { $0.data.count > 0 }.count, 2, "each got the answer tapped for it")
    }

    func testTheSameThingAskedTwiceAtOnceIsNotClearedByTheRecord() async throws {
        let watches = try startWatchedBus(hold: 0.8)
        async let first = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        async let second = send("POST", "/hooks/claude/permission", bash)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(watches.all.count, 1, "one question, one watch")
        watches.all[0].answered(clock.now)
        try await Task.sleep(nanoseconds: 150_000_000)
        let waiting = try await pendingActions()
        XCTAssertEqual(waiting.count, 1, "one of the two may still be on the screen")
        for action in waiting { _ = try await send("POST", "/api/actions/\(action["id"] as! String)", ["behavior": "allow"]) }
        _ = try await [first, second]
    }

    func testOnlyAClaudeCodeSessionsOwnRequestIsWatched() async throws {
        let watches = try startWatchedBus(hold: 0.3)
        // A helper's request is held before its prompt is shown at all.
        var helper = bash
        helper["agent_id"] = "agent-7"
        _ = try await send("POST", "/hooks/claude/permission", helper)
        // Codex asks only once its hook has ended, so nothing is answered there meanwhile.
        _ = try await send("POST", "/hooks/codex/permission", ["session_id": "cx7", "hook_event_name": "PermissionRequest", "tool_name": "shell", "tool_input": ["command": ["npm", "test"]]])
        // Another agent's request, and a question, have no such record.
        _ = try await send("POST", "/hooks/agent/aider/permission", ["session_id": "a1", "tool": "shell", "summary": "npm test", "hold_seconds": 0.3])
        _ = try await send("POST", "/hooks/agent/aider/ask", ["session_id": "a1", "question": "Which?", "choices": ["One", "Two"], "hold_seconds": 0.3])
        XCTAssertTrue(watches.all.isEmpty)
    }

    func testAHelpersRequestBesideItDoesNotKeepTheSessionsOwnFromClearing() async throws {
        let watches = try startWatchedBus(hold: 5)
        let helper = bash.merging(["agent_id": "agent-7", "tool_input": ["command": "npm test"]]) { $1 }
        async let theirs = send("POST", "/hooks/claude/permission", helper)
        _ = try await waitForPending()
        async let own = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending(count: 2)
        XCTAssertEqual(watches.all.count, 1)
        watches.all[0].answered(clock.now)
        let reply = try await own
        XCTAssertEqual(reply.data.count, 0)
        let waiting = try await pendingActions()
        XCTAssertEqual(waiting.count, 1, "the helper's is left exactly as it was")
        XCTAssertEqual((waiting.first?["detail"] as? String)?.contains("npm test"), true)
        let found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission", "something is still asked")
        _ = try await theirs
    }

    func testWordThatComesAfterTheRequestWasSettledClearsNothingElse() async throws {
        let watches = try startWatchedBus()
        async let first = send("POST", "/hooks/claude/permission", bash)
        let id = try await waitForPending()[0]["id"] as! String
        _ = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        _ = try await first
        XCTAssertEqual(watches.stopped, 1, "a tap ends the watching")

        // The session asks for something else. Late word about the first must not touch it.
        let other = bash.merging(["tool_input": ["command": "git push"]]) { $1 }
        async let second = send("POST", "/hooks/claude/permission", other)
        let next = try await waitForPending()
        watches.all[0].answered(clock.now)
        try await Task.sleep(nanoseconds: 150_000_000)
        let waiting = try await pendingActions()
        XCTAssertEqual(waiting.map { $0["id"] as? String }, [next[0]["id"] as? String])
        _ = try await send("POST", "/api/actions/\(next[0]["id"] as! String)", ["behavior": "deny"])
        let reply = try await second
        XCTAssertGreaterThan(reply.data.count, 0)
        let day = try await tallyDay()
        XCTAssertEqual((day["outcomes"] as? [String: Int])?["answered_elsewhere"], 0)
    }

    func testARequestWhoseHoldRanOutIsStillClearedWhenItsPromptIsAnswered() async throws {
        let watches = try startWatchedBus(hold: 0.2)
        let reply = try await send("POST", "/hooks/claude/permission", bash)
        XCTAssertEqual(reply.data.count, 0)
        var found = try await session("s1")
        XCTAssertEqual(found?["state"] as? String, "waiting_permission", "the terminal is still asking")
        XCTAssertEqual(watches.stopped, 0, "and is still watched")
        watches.all[0].answered(clock.now)
        for _ in 0..<50 {
            found = try await session("s1")
            if found?["state"] as? String == "running" { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(found?["state"] as? String, "running")
        XCTAssertEqual(watches.stopped, 1)
        let day = try await tallyDay()
        XCTAssertEqual((day["outcomes"] as? [String: Int])?["lapsed"], 1)
        XCTAssertEqual((day["outcomes"] as? [String: Int])?["answered_elsewhere"], 0, "counted once, as it ended on the panel")
    }

    func testTheWatchingEndsHoweverTheRequestEnds() async throws {
        let watches = try startWatchedBus()
        // Its tool finished.
        async let first = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!])
        _ = try await first
        XCTAssertEqual(watches.stopped, 1)
        // The session ended.
        async let second = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        _ = try await send("POST", "/hooks/claude/session-end", ["session_id": "s1", "reason": "other"])
        _ = try await second
        XCTAssertEqual(watches.stopped, 2)
        // Claude Code hung up, as it does when the prompt is refused at the keyboard.
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-held-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: bash).write(to: body)
        defer { try? FileManager.default.removeItem(at: body) }
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        client.arguments = ["-s", "-o", "/dev/null", "--max-time", "0.2", "-H", "Content-Type: application/json", "--data-binary", "@\(body.path)", "http://127.0.0.1:\(port)/hooks/claude/permission"]
        try client.run()
        _ = try await waitForPending()
        client.waitUntilExit()
        try await pendingSettles(at: 0, "the dropped request never cleared")
        XCTAssertEqual(watches.stopped, 3)
        // The bus stopping.
        async let last = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        bus.stop()
        _ = try? await last
        XCTAssertEqual(watches.stopped, 4)
        try startBus()
    }
}
