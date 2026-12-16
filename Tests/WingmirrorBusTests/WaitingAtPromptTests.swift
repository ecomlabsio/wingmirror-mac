import XCTest
@testable import WingmirrorBus

/// A turn of the session's own ending says nothing of a helper that is still asking.
extension ContractTests {
    func helperAsk(_ helper: String = "helper-1", session: String = "s1") -> [String: Any] {
        bash.merging(["session_id": session, "agent_id": helper]) { _, new in new }
    }

    func testAMainStopLeavesAHelpersHeldRequestOnTheCard() async throws {
        try startBus { $0.subagentHoldSeconds = 20 }
        async let held = send("POST", "/hooks/claude/permission", helperAsk())
        let id = try await waitForPending()[0]["id"] as! String

        // The session's own turn ends while its helper, working in the background, still asks.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let left = try await pendingActions()
        XCTAssertEqual(left.map { $0["id"] as? String }, [id], "the helper's request is still to be answered")
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission")
        XCTAssertEqual((card?["pending_action"] as? [String: Any])?["id"] as? String, id, "and its card still has it")

        // And it is still answered from the panel.
        let tap = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(tap.status, 200)
        let reply = try await held
        XCTAssertEqual(((reply.json["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any])?["behavior"] as? String, "allow")
        let after = try await session("s1")
        XCTAssertEqual(after?["state"] as? String, "running")
    }

    /// What a turn ending did clear, it still clears: the session's own requests, held or not,
    /// and a helper's that can no longer be answered here.
    func testAMainStopStillClearsTheSessionsOwnRequestsAndAHelpersLapsedOne() async throws {
        try startBus { $0.mainHoldSeconds = 20; $0.subagentHoldSeconds = 0.2 }
        async let lapsed = send("POST", "/hooks/claude/permission", helperAsk())
        _ = try await waitForPending()
        let gone = try await lapsed
        XCTAssertEqual(gone.data.count, 0, "the helper's hold ran out")
        async let own = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()

        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let reply = try await own
        XCTAssertEqual(reply.data.count, 0)
        let left = try await pendingActions()
        XCTAssertTrue(left.isEmpty)
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "idle", "nothing of the helper's lapsed request is left to keep it waiting")
    }

    /// A new prompt, as before, clears only what is no longer held.
    func testAPromptStillLeavesEveryHeldRequest() async throws {
        try startBus { $0.subagentHoldSeconds = 20 }
        async let held = send("POST", "/hooks/claude/permission", helperAsk())
        let id = try await waitForPending()[0]["id"] as! String
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        let left = try await pendingActions()
        XCTAssertEqual(left.count, 1)
        _ = try await send("POST", "/api/actions/\(id)", ["behavior": "deny"])
        _ = try await held
    }
}

/// What the bus makes of word from Claude Code's own record of a session: a session with a
/// permission prompt open needs the owner at its own prompt, whatever the panel holds, from
/// when the record says so until it says otherwise. The following is the test's own: it keeps
/// what the bus asked to have followed and says what the test chooses.
extension ContractTests {
    final class Following: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [Set<String>] = []
        private var again: [String] = []
        private var tell: ((String, PromptWord) -> Void)?
        var sets: [Set<String>] { lock.lock(); defer { lock.unlock() }; return asked }
        var looked: [String] { lock.lock(); defer { lock.unlock() }; return again }

        func follow(_ sessions: Set<String>, _ tell: @escaping (String, PromptWord) -> Void) {
            lock.lock()
            asked.append(sessions)
            self.tell = tell
            lock.unlock()
        }

        func look(_ session: String) { lock.lock(); again.append(session); lock.unlock() }

        func say(_ session: String, _ word: PromptWord) {
            lock.lock()
            let tell = tell
            lock.unlock()
            tell?(session, word)
        }
    }

    /// A bus whose records are the test's. The moment after an answer in which the record's
    /// earlier word is set aside is long unless the test shortens it, so nothing depends on it.
    func startFollowedBus(_ adjust: (inout BusConfig) -> Void = { _ in }) throws -> Following {
        let following = Following()
        try startBus {
            $0.mainHoldSeconds = 20
            $0.subagentHoldSeconds = 20
            $0.promptSettleSeconds = 600
            $0.followPrompts = { following.follow($0, $1) }
            $0.lookAtPrompt = { following.look($0) }
            adjust(&$0)
        }
        return following
    }

    func stateOf(_ id: String = "s1") async throws -> String? { try await session(id)?["state"] as? String }

    /// Sends a permission request that the test can hang up on, as Claude Code hangs up on a
    /// held request: cancelling what is returned closes the connection with no answer read.
    func hangUpAfterAsking(_ body: [String: Any]) throws -> URLSessionDataTask {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hooks/claude/permission")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let task = URLSession(configuration: .ephemeral).dataTask(with: request)
        task.resume()
        return task
    }

    /// Waits, for as long as a slow machine may need, for something to become so.
    func eventually(_ message: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () async throws -> Bool) async throws {
        for _ in 0..<1000 {
            if try await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail(message, file: file, line: line)
    }

    func needingYou() async throws -> Int {
        ((try await state()["sessions"] as? [[String: Any]]) ?? []).filter { ["waiting_permission", "needs_input"].contains($0["state"] as? String ?? "") }.count
    }

    // MARK: which sessions are followed

    func testOnlyClaudeCodeSessionsAreFollowedAndNoneWhenThereAreNone() async throws {
        let following = try startFollowedBus()
        XCTAssertTrue(following.sets.isEmpty, "nothing is asked for while there is no session")
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        XCTAssertEqual(following.sets, [["s1"]])
        _ = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "running"])
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        XCTAssertEqual(following.sets, [["s1"]], "asked once, and not for another agent's sessions")
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s2"))
        XCTAssertEqual(following.sets.last, ["s1", "s2"])
        _ = try await send("POST", "/hooks/claude/session-end", ["session_id": "s1", "reason": "other"])
        XCTAssertEqual(following.sets.last, ["s2"], "a session that has said it ended is let go")
        _ = try await send("POST", "/hooks/claude/session-end", ["session_id": "s2", "reason": "other"])
        XCTAssertEqual(following.sets.last, [], "and with none left nothing is followed at all")
    }

    // MARK: a waiting session always says so

    func testASessionWhoseRecordSaysAPromptIsOpenNeedsTheOwnerUntilItSaysOtherwise() async throws {
        let following = try startFollowedBus()
        // First heard of through its status line, while already sitting at a prompt.
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        let before = try await stateOf()
        XCTAssertEqual(before, "idle")
        following.say("s1", .asking(clock.now.addingTimeInterval(-1200)))
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission")
        XCTAssertTrue(card?["pending_action"] is NSNull, "nothing to tap: the card says to answer in the terminal")
        let count = try await needingYou()
        XCTAssertEqual(count, 1)
        let pending = try await pendingActions()
        XCTAssertTrue(pending.isEmpty, "and no request is made up for it")

        // Nothing its hooks say moves it while the record says a prompt is open.
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Read", "tool_input": ["file_path": "/a"]])
        _ = try await send("POST", "/hooks/claude/batch-done", ["session_id": "s1", "hook_event_name": "PostToolBatch"])
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "notification_type": "idle_prompt"])
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let still = try await stateOf()
        XCTAssertEqual(still, "waiting_permission")

        // Answered with yes at the keyboard: at work again.
        following.say("s1", .settled(busy: true, at: clock.now))
        let after = try await stateOf()
        XCTAssertEqual(after, "running")
        // The next one refused: at rest.
        following.say("s1", .asking(clock.now))
        following.say("s1", .settled(busy: false, at: clock.now))
        let rested = try await stateOf()
        XCTAssertEqual(rested, "idle")
    }

    func testAHoldThatRanOutLeavesTheCardSayingItWaitsAtItsOwnPrompt() async throws {
        let following = try startFollowedBus { $0.mainHoldSeconds = 0.3 }
        async let held = send("POST", "/hooks/claude/permission", bash)
        _ = try await waitForPending()
        following.say("s1", .asking(clock.now))
        let reply = try await held
        XCTAssertEqual(reply.data.count, 0, "the hold ran out with no decision")
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission")
        XCTAssertTrue(card?["pending_action"] is NSNull)
        XCTAssertEqual(following.looked, ["s1"], "the record is read afresh when the hold runs out")

        // An hour on, with the session's hooks saying this and that, it still says so.
        clock.advance(3600)
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        _ = try await send("POST", "/hooks/claude/notification", ["session_id": "s1", "notification_type": "idle_prompt"])
        let later = try await stateOf()
        XCTAssertEqual(later, "waiting_permission")

        // Answered at the keyboard.
        following.say("s1", .settled(busy: true, at: clock.now))
        let after = try await stateOf()
        XCTAssertEqual(after, "running")
    }

    func testAHelpersPromptAfterItsHoldSaysItWaitsAndClearsWhenAnswered() async throws {
        let following = try startFollowedBus { $0.subagentHoldSeconds = 0.3 }
        let reply = try await send("POST", "/hooks/claude/permission", helperAsk())
        XCTAssertEqual(reply.data.count, 0)
        // Only now does its prompt come up in the terminal, and the record says so.
        following.say("s1", .asking(clock.now))
        // The session's own turn ends beside it.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission", "a helper is waiting at the terminal")
        XCTAssertTrue(card?["pending_action"] is NSNull)

        following.say("s1", .settled(busy: true, at: clock.now))
        let after = try await stateOf()
        XCTAssertEqual(after, "running")
        // Nothing of the lapsed request is left to keep the session waiting later.
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let rested = try await stateOf()
        XCTAssertEqual(rested, "idle")
    }

    func testAPromptThatNeverReachedThePanelAsARequestStillShows() async throws {
        let following = try startFollowedBus()
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        _ = try await send("POST", "/hooks/claude/tool-start", ["session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "make"]])
        following.say("s1", .asking(clock.now))
        let asking = try await stateOf()
        XCTAssertEqual(asking, "waiting_permission")
        following.say("s1", .settled(busy: true, at: clock.now))
        let after = try await stateOf()
        XCTAssertEqual(after, "running")
    }

    // MARK: a held request is never hidden, and an answered one never comes back

    func testAHeldRequestKeepsItsApproveWhateverTheRecordSays() async throws {
        let following = try startFollowedBus()
        async let held = send("POST", "/hooks/claude/permission", bash)
        let id = try await waitForPending()[0]["id"] as! String
        let opened = clock.now
        following.say("s1", .asking(opened))
        let card = try await session("s1")
        XCTAssertEqual((card?["pending_action"] as? [String: Any])?["id"] as? String, id)

        // Tapped: at work at once, though the record has not yet had time to say the prompt went.
        clock.advance(4)
        let tap = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(tap.status, 200)
        _ = try await held
        let after = try await stateOf()
        XCTAssertEqual(after, "running", "the prompt the record spoke of is the one just answered")
        // The same word again changes nothing.
        following.say("s1", .asking(opened))
        let same = try await stateOf()
        XCTAssertEqual(same, "running")
        following.say("s1", .settled(busy: true, at: clock.now))
        let settled = try await stateOf()
        XCTAssertEqual(settled, "running")

        // A prompt that opens after the answer is another prompt, and counts at once.
        clock.advance(2)
        following.say("s1", .asking(clock.now))
        let next = try await stateOf()
        XCTAssertEqual(next, "waiting_permission")
    }

    func testAHelpersRequestStillHeldIsNotClearedByThePromptGoing() async throws {
        let following = try startFollowedBus()
        async let held = send("POST", "/hooks/claude/permission", helperAsk())
        let id = try await waitForPending()[0]["id"] as! String
        // A prompt of the session's own opens and is answered at the keyboard meanwhile.
        following.say("s1", .asking(clock.now))
        following.say("s1", .settled(busy: true, at: clock.now))
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission")
        XCTAssertEqual((card?["pending_action"] as? [String: Any])?["id"] as? String, id, "the helper's request is still to be answered here")
        _ = try await send("POST", "/api/actions/\(id)", ["behavior": "deny"])
        _ = try await held
    }

    func testAHelpersRequestTappedWhileItsPromptIsOnTheScreenDoesNotLeaveTheCardSayingTerminal() async throws {
        // A helper working in the foreground: its prompt is in the terminal while its request is held.
        let following = try startFollowedBus()
        async let held = send("POST", "/hooks/claude/permission", helperAsk())
        let id = try await waitForPending()[0]["id"] as! String
        following.say("s1", .asking(clock.now))
        clock.advance(5)
        let tap = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(tap.status, 200)
        _ = try await held
        let after = try await stateOf()
        XCTAssertEqual(after, "running", "the prompt the record spoke of was this request's, and it has just been answered")
        following.say("s1", .settled(busy: true, at: clock.now))
        let settled = try await stateOf()
        XCTAssertEqual(settled, "running")
    }

    func testAHangUpAtClaudeCodesOwnTimeoutIsTheHoldRunningOutAndNotAnAnswer() async throws {
        // A session started before the connection was updated gives up after its ten minutes,
        // by hanging up, with its prompt still open. No record is followed here at all.
        try startBus { $0.mainHoldSeconds = 590; $0.claudeHoldSeconds = 43_190 }
        let asker = try hangUpAfterAsking(bash)
        let id = try await waitForPending()[0]["id"] as! String
        clock.advance(600.1)
        asker.cancel()
        try await pendingSettles(at: 0, "the dropped request stayed tappable")
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission", "the terminal is still asking")
        XCTAssertTrue(card?["pending_action"] is NSNull)
        let late = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
        XCTAssertEqual(late.json["outcome"] as? String, "expired")
        let day = try await tallyDay()
        XCTAssertEqual((day["outcomes"] as? [String: Int])?["lapsed"], 1, "counted as a hold that ran out")
        XCTAssertEqual((day["outcomes"] as? [String: Int])?["answered_elsewhere"], 0)
        // And it is cleared the ways a request that ran out always was.
        _ = try await send("POST", "/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Bash", "tool_input": bash["tool_input"]!])
        let after = try await stateOf()
        XCTAssertEqual(after, "running")
    }

    func testARequestThatEndedBecauseClaudeCodeGaveUpAtSomeOtherTimeStillShowsAsWaiting() async throws {
        // A hang-up is what Claude Code does when the prompt is refused at the keyboard, and
        // also when it gives up on the hook at a timeout of the owner's own choosing.
        let following = try startFollowedBus { $0.promptSettleSeconds = 0.3 }
        let asker = try hangUpAfterAsking(bash)
        _ = try await waitForPending()
        let opened = clock.now
        following.say("s1", .asking(opened))
        clock.advance(75)
        asker.cancel()
        try await pendingSettles(at: 0, "the dropped request never cleared")
        // The record is read again a moment later, and it still says the prompt is open.
        try await eventually("the record was not read again after the request was dropped") { following.looked.contains("s1") }
        following.say("s1", .asking(opened))
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission", "it is still asking, in the terminal")
        XCTAssertTrue(card?["pending_action"] is NSNull)
    }

    // MARK: never "needs you" for a session that is not waiting

    func testARecordThatCanNoLongerBeBelievedWithdrawsTheWaiting() async throws {
        let following = try startFollowedBus()
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        following.say("s1", .asking(clock.now))
        let asking = try await stateOf()
        XCTAssertEqual(asking, "waiting_permission")
        // Its process went, or the file now speaks of something else.
        following.say("s1", .unknown)
        let after = try await stateOf()
        XCTAssertEqual(after, "idle")
        let count = try await needingYou()
        XCTAssertEqual(count, 0)
        // And, silent from then on, it goes as any silent session does.
        clock.advance(601)
        let gone = try await session("s1")
        XCTAssertNil(gone)
    }

    func testWordOfAnotherAgentsSessionOrOneNotOnThePanelChangesNothing() async throws {
        let following = try startFollowedBus()
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        _ = try await send("POST", "/hooks/agent/grok", ["session_id": "g1", "state": "running"])
        following.say("g1", .asking(clock.now))
        following.say("nobody", .asking(clock.now))
        let other = try await stateOf("agent/grok/g1")
        XCTAssertEqual(other, "running")
        let known = (try await state()["sessions"] as? [[String: Any]])?.compactMap { $0["id"] as? String }.sorted()
        XCTAssertEqual(known, ["agent/grok/g1", "s1"], "no card is made from a record alone")
        let count = try await needingYou()
        XCTAssertEqual(count, 0)
    }

    func testThePromptGoingNeverMakesAWaitingOfItsOwn() async throws {
        let following = try startFollowedBus()
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        following.say("s1", .settled(busy: true, at: clock.now))
        following.say("s1", .unknown)
        let state = try await stateOf()
        XCTAssertEqual(state, "idle", "at rest, as its status line left it")
    }

    func testASessionThatSaidItEndedIsNotBroughtBackByItsRecord() async throws {
        let following = try startFollowedBus()
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "UserPromptSubmit"])
        _ = try await send("POST", "/hooks/claude/session-end", ["session_id": "s1", "hook_event_name": "SessionEnd", "reason": "prompt_input_exit"])
        // Word that was already on its way when the session ended.
        following.say("s1", .asking(clock.now))
        let count = try await needingYou()
        XCTAssertEqual(count, 0)
        clock.advance(21)
        let gone = try await session("s1")
        XCTAssertNil(gone)
    }

    func testASessionHeardAgainAfterSayingItEndedIsNotLeftWaitingOnAnOldWord() async throws {
        let following = try startFollowedBus()
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        following.say("s1", .asking(clock.now))
        let asking = try await stateOf()
        XCTAssertEqual(asking, "waiting_permission")

        // It says it has ended, and is let go of: nothing more will be told of it.
        _ = try await send("POST", "/hooks/claude/session-end", ["session_id": "s1", "hook_event_name": "SessionEnd", "reason": "other"])
        XCTAssertEqual(following.sets.last, [])
        following.say("s1", .asking(clock.now))

        // Heard again within the few seconds an end is given: it had not ended after all. What
        // its record said before is not held against it; it is followed afresh.
        clock.advance(5)
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        XCTAssertEqual(following.sets.last, ["s1"])
        let back = try await stateOf()
        XCTAssertEqual(back, "idle")
        let count = try await needingYou()
        XCTAssertEqual(count, 0)
        // And says so again only if the record does.
        following.say("s1", .asking(clock.now))
        let again = try await stateOf()
        XCTAssertEqual(again, "waiting_permission")
    }

    // MARK: how long the connection lets a request be held, as it changes

    func testUpdatingTheConnectionLengthensTheHoldWithoutARestart() async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let installed = TestClock()
        installed.set(Date(timeIntervalSince1970: 600))
        try startBus {
            $0.mainHoldSeconds = 590
            $0.claudeHoldSeconds = 43_190
            $0.installedCheckSeconds = 0.05
            $0.claudeHookTimeout = { installed.now.timeIntervalSince1970 }
        }
        func held() async throws -> TimeInterval {
            let asked = clock.now
            async let reply = send("POST", "/hooks/claude/permission", bash)
            let entry = try await waitForPending()[0]
            _ = try await send("POST", "/api/actions/\(entry["id"] as! String)", ["behavior": "deny"])
            _ = try await reply
            return try XCTUnwrap((entry["expires_at"] as? String).flatMap { formatter.date(from: $0) }).timeIntervalSince(asked)
        }
        let before = try await held()
        XCTAssertEqual(before, 590, accuracy: 0.01, "the connection as an earlier version left it")
        // The owner chooses Update in the menu while the app runs.
        installed.set(Date(timeIntervalSince1970: 43_200))
        try await eventually("the longer timeout was never noticed") { try await held() > 600 }
        let after = try await held()
        XCTAssertEqual(after, 43_190, accuracy: 0.01)
    }

    func testWithoutTheRecordALapsedRequestIsShownAsItAlwaysWas() async throws {
        // No record to follow (a configuration folder elsewhere, the desktop app): as before.
        try startBus { $0.mainHoldSeconds = 0.3 }
        let reply = try await send("POST", "/hooks/claude/permission", bash)
        XCTAssertEqual(reply.data.count, 0)
        let waiting = try await stateOf()
        XCTAssertEqual(waiting, "waiting_permission")
        _ = try await send("POST", "/hooks/claude/turn", ["session_id": "s1", "hook_event_name": "Stop"])
        let after = try await stateOf()
        XCTAssertEqual(after, "idle")
    }

    func testAWaitingSessionIsKeptHoweverQuietWhileItsRecordSaysItAsks() async throws {
        let following = try startFollowedBus()
        _ = try await send("POST", "/hooks/claude/statusline", statusLine("s1"))
        following.say("s1", .asking(clock.now))
        clock.advance(7 * 3600)
        let kept = try await stateOf()
        XCTAssertEqual(kept, "waiting_permission", "its process is there and its record says it is asking")
        following.say("s1", .unknown)
        let gone = try await session("s1")
        XCTAssertNil(gone, "and without that word, seven silent hours are the end of it")
    }

    // MARK: how long a request is held

    func testAClaudeCodeRequestIsHeldForWhatTheConnectionAllowsAndNoLonger() async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func held(_ path: String, _ body: [String: Any]) async throws -> TimeInterval {
            let asked = clock.now
            async let reply = send("POST", path, body)
            let entry = try await waitForPending()[0]
            let answer: [String: Any] = (entry["choices"] as? [String])?.isEmpty == false ? ["choice": 0] : ["behavior": "deny"]
            _ = try await send("POST", "/api/actions/\(entry["id"] as! String)", answer)
            _ = try await reply
            return try XCTUnwrap((entry["expires_at"] as? String).flatMap { formatter.date(from: $0) }).timeIntervalSince(asked)
        }
        let twelveHours = BusConfig.hold(underHookTimeout: 43_200)
        XCTAssertEqual(twelveHours, 43_190)

        // A connection as this version writes it.
        try startBus { $0.mainHoldSeconds = 590; $0.subagentHoldSeconds = 30; $0.claudeHoldSeconds = twelveHours; $0.claudeHookTimeout = { 43_200 } }
        var seconds = try await held("/hooks/claude/permission", bash)
        XCTAssertEqual(seconds, 43_190, accuracy: 0.01)
        // The long hold is Claude Code's alone: a helper's, Codex's and a question keep theirs.
        seconds = try await held("/hooks/claude/permission", helperAsk())
        XCTAssertEqual(seconds, 30, accuracy: 0.01)
        seconds = try await held("/hooks/codex/permission", bash.merging(["session_id": "cx1"]) { _, new in new })
        XCTAssertEqual(seconds, 590, accuracy: 0.01)
        seconds = try await held("/hooks/agent/planner/ask", ["session_id": "p1", "question": "Which first?", "choices": ["Staging", "Production"], "hold_seconds": 5000])
        XCTAssertEqual(seconds, 590, accuracy: 0.01)

        // A connection made by an earlier version: ten minutes, until it is updated.
        try startBus { $0.mainHoldSeconds = 590; $0.claudeHoldSeconds = twelveHours; $0.claudeHookTimeout = { 600 } }
        seconds = try await held("/hooks/claude/permission", bash)
        XCTAssertEqual(seconds, 590, accuracy: 0.01)

        // Settings that cannot be read are taken to give Claude Code's own default.
        try startBus { $0.mainHoldSeconds = 590; $0.claudeHoldSeconds = twelveHours; $0.claudeHookTimeout = { nil } }
        seconds = try await held("/hooks/claude/permission", bash)
        XCTAssertEqual(seconds, 590, accuracy: 0.01)

        // A shorter timeout the owner wrote themselves is kept under too.
        try startBus { $0.mainHoldSeconds = 590; $0.claudeHoldSeconds = twelveHours; $0.claudeHookTimeout = { 120 } }
        seconds = try await held("/hooks/claude/permission", bash)
        XCTAssertEqual(seconds, 110, accuracy: 0.01)
    }

    func testAHelpersHoldIsTheOwnersChoiceAskedEachTimeAndNeverPastTheSessionsOwn() async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let chosen = TestClock()
        chosen.set(Date(timeIntervalSince1970: 120))
        try startBus { $0.mainHoldSeconds = 590; $0.subagentHoldSeconds = 30; $0.subagentHold = { chosen.now.timeIntervalSince1970 } }
        func held() async throws -> TimeInterval {
            let asked = clock.now
            async let reply = send("POST", "/hooks/claude/permission", helperAsk())
            let entry = try await waitForPending()[0]
            _ = try await send("POST", "/api/actions/\(entry["id"] as! String)", ["behavior": "deny"])
            _ = try await reply
            return try XCTUnwrap((entry["expires_at"] as? String).flatMap { formatter.date(from: $0) }).timeIntervalSince(asked)
        }
        var seconds = try await held()
        XCTAssertEqual(seconds, 120, accuracy: 0.01)
        chosen.set(Date(timeIntervalSince1970: 300))
        seconds = try await held()
        XCTAssertEqual(seconds, 300, accuracy: 0.01, "a change counts from the next request")
        chosen.set(Date(timeIntervalSince1970: 86_400))
        seconds = try await held()
        XCTAssertEqual(seconds, 590, accuracy: 0.01, "never longer than the session's own request is held")
    }

    func testTheHoldIsWorkedOutFromTheTimeout() {
        XCTAssertEqual(BusConfig.hold(underHookTimeout: 600), 590)
        XCTAssertEqual(BusConfig.hold(underHookTimeout: 5), 1, "never nothing")
        XCTAssertEqual(BusConfig.claudeHold(most: 43_190, asked: true, installedTimeout: 43_200), 43_190)
        XCTAssertEqual(BusConfig.claudeHold(most: 43_190, asked: true, installedTimeout: 600), 590)
        XCTAssertEqual(BusConfig.claudeHold(most: 43_190, asked: true, installedTimeout: nil), 590)
        XCTAssertEqual(BusConfig.claudeHold(most: 43_190, asked: true, installedTimeout: 86_400), 43_190, "never longer than this version means to")
        XCTAssertEqual(BusConfig.claudeHold(most: 0.6, asked: false, installedTimeout: nil), 0.6, "with nobody to ask, as configured")
    }
}

/// A request is gone once the app has been restarted, but the prompt behind it is still on
/// the session's screen: the card must say so.
extension SavedSessionsTests {
    func testASessionPutBackWhileItSitsAtAPromptSaysItWaitsThere() async throws {
        let ask: [String: Any] = ["session_id": "s1", "cwd": "/Users/example/code/wm-demo", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "rm -rf build/"]]
        async let held = send("POST", "/hooks/claude/permission", ask)
        try await waitForFile("the session asking") { ((($0["sessions"] as? [[String: Any]])?.first)?["state"] as? String) == "waiting_permission" }
        let opened = clock.now

        let following = ContractTests.Following()
        try restart(after: 900) {
            $0.followPrompts = { following.follow($0, $1) }
            $0.lookAtPrompt = { following.look($0) }
        }
        _ = try await held
        XCTAssertEqual(following.sets, [["s1"]], "its record is followed from the moment the app is open again")
        let back = try await session("s1")
        XCTAssertEqual(back?["state"] as? String, "idle", "until the record has said anything, as before")

        following.say("s1", .asking(opened))
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission")
        XCTAssertTrue(card?["pending_action"] is NSNull, "the request is not put back: it is answered in the terminal")
        let pending = (try await state()["pending"] as? [[String: Any]]) ?? []
        XCTAssertTrue(pending.isEmpty)

        following.say("s1", .settled(busy: true, at: clock.now))
        let after = try await session("s1")
        XCTAssertEqual(after?["state"] as? String, "running")
    }

    /// The same, when the app was away for longer than a quiet session is kept: a session at a
    /// prompt sends no status line, so its silence says nothing. Its record never speaking does.
    func testWithNoRecordToFollowASessionThatWasAskingIsNotPutBackAfterALongAbsence() async throws {
        let ask: [String: Any] = ["session_id": "s1", "cwd": "/Users/example/code/wm-demo", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "rm -rf build/"]]
        async let held = send("POST", "/hooks/claude/permission", ask)
        try await waitForFile("the session asking") { ((($0["sessions"] as? [[String: Any]])?.first)?["state"] as? String) == "waiting_permission" }

        // Without a record to follow it is not put back after so long, as before.
        try restart(after: 3 * 3600)
        _ = try await held
        let without = try await session("s1")
        XCTAssertNil(without)
    }

    func testASessionPutBackAfterALongAbsenceSaysItWaitsIfItsRecordDoes() async throws {
        let ask: [String: Any] = ["session_id": "s1", "cwd": "/Users/example/code/wm-demo", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "rm -rf build/"]]
        async let held = send("POST", "/hooks/claude/permission", ask)
        try await waitForFile("the session asking") { ((($0["sessions"] as? [[String: Any]])?.first)?["state"] as? String) == "waiting_permission" }
        let opened = clock.now

        let following = ContractTests.Following()
        try restart(after: 3 * 3600) {
            $0.followPrompts = { following.follow($0, $1) }
            $0.lookAtPrompt = { following.look($0) }
        }
        _ = try await held
        let back = try await session("s1")
        XCTAssertEqual(back?["state"] as? String, "idle", "put back at rest, for its record to speak")
        following.say("s1", .asking(opened))
        let card = try await session("s1")
        XCTAssertEqual(card?["state"] as? String, "waiting_permission")

        // And one whose record does not say so goes half a minute after the app opened.
        following.say("s1", .unknown)
        clock.advance(29)
        let kept = try await session("s1")
        XCTAssertNotNil(kept)
        clock.advance(2)
        let gone = try await session("s1")
        XCTAssertNil(gone)
    }
}

/// A session waiting at its own prompt wakes the panel under the rule any request does.
extension DisplayRulesTests {
    func testASessionWaitingAtItsOwnPromptWakesThePanelAndTakesTheAttentionBrightness() async throws {
        let following = ContractTests.Following()
        try start {
            $0.followPrompts = { following.follow($0, $1) }
            $0.lookAtPrompt = { following.look($0) }
        }
        try await send("PUT", "/api/display/rules", ["wake_on_attention": true, "attention_brightness": 85, "calm_brightness": 30])
        try await send("POST", "/hooks/claude/statusline", ["session_id": "s1", "cwd": "/Users/example/code/wm-demo"])
        try await expect("brightness", 30)
        let blanked = try await send("PUT", "/api/display", ["power": "blank"])
        XCTAssertEqual(blanked.json["power"] as? String, "blank")
        try await settle()
        let still = try await panel()
        XCTAssertEqual(still["power"] as? String, "blank", "nothing wakes it while nothing needs you")

        // Nothing is held for it: its record alone says a prompt is open.
        following.say("s1", .asking(clock.now))
        try await expect("power", "on", "a session waiting at its own prompt wakes the panel")

        // And when the prompt has gone the panel is calm again.
        clock.advance(601)
        following.say("s1", .settled(busy: false, at: clock.now))
        try await expect("brightness", 30)
    }
}

/// A helper's request as Claude Code 2.1.335 sent it (Tests/fixtures/claude/permission-request-helper.json,
/// with ids and folders replaced): the session's own request with `agent_id` and `agent_type` added.
extension FixtureTests {
    func testAHelpersRequestIsKnownByItsAgentIdAndHeldForTheShorterTime() async throws {
        async let held = post("/hooks/claude/permission", "permission-request-helper")
        var entry: [String: Any]?
        for _ in 0..<500 where entry == nil {
            entry = (try await state()["pending"] as? [[String: Any]])?.first
            if entry == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        let request = try XCTUnwrap(entry)
        XCTAssertEqual(request["agent_id"] as? String, "a1b2c3d4e5f600001")
        XCTAssertEqual(request["tool"] as? String, "Bash")
        XCTAssertEqual(request["summary"] as? String, "echo helper > sub1.txt")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let created = try XCTUnwrap((request["created_at"] as? String).flatMap { formatter.date(from: $0) })
        let lapses = try XCTUnwrap((request["lapses_at"] as? String).flatMap { formatter.date(from: $0) })
        XCTAssertEqual(lapses.timeIntervalSince(created), 30, accuracy: 0.01, "a helper's hold, not the session's own")

        var tap = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/actions/\(request["id"] as! String)")!)
        tap.httpMethod = "POST"
        tap.httpBody = try JSONSerialization.data(withJSONObject: ["behavior": "deny"])
        tap.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await URLSession.shared.data(for: tap)
        let reply = try await held
        let decision = ((try JSONSerialization.jsonObject(with: reply.data) as? [String: Any])?["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        XCTAssertEqual(decision?["behavior"] as? String, "deny")
    }
}
