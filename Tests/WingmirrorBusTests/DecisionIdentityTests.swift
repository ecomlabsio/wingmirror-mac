import XCTest
@testable import WingmirrorBus

extension ContractTests {
    func testOnlyCompleteRequestsCanBeApproved() async throws {
        try startBus { $0.mainHoldSeconds = 5 }
        for extra in [0, 1] {
            let count = Bus.detailLimit - "note.txt\n".count + extra
            let body: [String: Any] = ["session_id": "write", "tool_name": "Write",
                                      "tool_input": ["file_path": "note.txt", "content": String(repeating: "x", count: count)]]
            async let held = send("POST", "/hooks/claude/permission", body)
            let actions = try await waitForPending()
            let id = try XCTUnwrap(actions.first?["id"] as? String)
            let waiting = try await session("write")?["pending_action"] as? [String: Any]
            for action in [actions.first, waiting] {
                XCTAssertEqual(action?["can_approve"] as? Bool, extra == 0)
                XCTAssertEqual(action?["truncated"] as? Bool, extra == 1)
            }
            let reply = try await send("POST", "/api/actions/\(id)", ["behavior": "allow"])
            if extra == 0 {
                XCTAssertEqual(reply.status, 200)
            } else {
                XCTAssertEqual(reply.status, 409)
                XCTAssertEqual(reply.json["error"] as? String, "request_too_long_to_approve")
                let still = try await pendingActions()
                XCTAssertEqual(still.first?["id"] as? String, id)
                let refused = try await send("POST", "/api/actions/\(id)", ["behavior": "deny"])
                XCTAssertEqual(refused.status, 200)
            }
            let output = (try await held).json["hookSpecificOutput"] as? [String: Any]
            XCTAssertEqual((output?["decision"] as? [String: Any])?["behavior"] as? String, extra == 0 ? "allow" : "deny")
        }
    }

    /// Send the later call's completion first. Only the first call should still be pending.
    private func checkPair(_ first: [String: Any], _ second: [String: Any], ambiguous: [String: Any]? = nil) async throws {
        try startBus { $0.mainHoldSeconds = 5; $0.subagentHoldSeconds = 5 }
        async let a = send("POST", "/hooks/claude/permission", first)
        let firstPending = try await waitForPending()
        let firstID = try XCTUnwrap(firstPending.first?["id"] as? String)
        async let b = send("POST", "/hooks/claude/permission", second)
        _ = try await waitForPending(count: 2)
        if let ambiguous {
            _ = try await send("POST", "/hooks/claude/tool-done", ambiguous)
            let waiting = try await pendingActions()
            XCTAssertEqual(waiting.count, 2)
        }
        _ = try await send("POST", "/hooks/claude/tool-done", second)
        let left = try await pendingActions()
        XCTAssertEqual(left.compactMap { $0["id"] as? String }, [firstID])
        _ = try await send("POST", "/api/actions/\(firstID)", ["behavior": "deny"])
        let replies = try await [a, b]
        XCTAssertFalse(replies[0].data.isEmpty)
        XCTAssertTrue(replies[1].data.isEmpty)
    }

    func testOverlappingFileChangesNeedTheCompleteInput() async throws {
        func write(_ text: String?) -> [String: Any] {
            var input = ["file_path": "note.txt"]
            input["content"] = text
            return ["session_id": "s", "tool_name": "Write", "tool_input": input]
        }
        try await checkPair(write("a"), write("b"), ambiguous: write(nil))
        let prefix = String(repeating: "x", count: Bus.detailLimit)
        try await checkPair(write(prefix + "a"), write(prefix + "b"))
        func edit(_ text: String) -> [String: Any] {
            ["session_id": "s", "tool_name": "Edit", "tool_input": ["file_path": "note.txt", "old_string": "x", "new_string": text]]
        }
        try await checkPair(edit("a"), edit("b"))
    }

    func testDifferentCallersPromptsAndToolIDsStaySeparate() async throws {
        for key in ["tool_use_id", "prompt_id", "agent_id"] {
            let a = bash.merging([key: "a"]) { $1 }
            let b = bash.merging([key: "b"]) { $1 }
            try await checkPair(a, b, ambiguous: bash)
        }
    }

    func testCompletionPrefersCallIDAndPreservesArgumentBoundaries() throws {
        func call(_ args: [String], id: String? = nil, description: String? = nil) -> ToolCall {
            var input: [String: Any] = ["command": args]
            input["description"] = description
            return ToolCall(agent: "codex", tool: "shell", helper: nil, input: input,
                            event: id.map { ["tool_use_id": $0] } ?? [:])
        }
        let a = call(["echo", "a b"])
        let b = call(["echo", "a", "b"])
        XCTAssertFalse(a.duplicates(b))
        let finish = call(["echo", "a", "b"], id: "b", description: "Printed")
        XCTAssertEqual(finish.completed(among: [a, b], call: { $0 }), b)
        let named = call(["echo", "a", "b"], id: "b")
        XCTAssertEqual(finish.completed(among: [named, b], call: { $0 }), named)
        XCTAssertNil(finish.completed(among: [call(["echo", "a", "b"], id: "other")], call: { $0 }))
    }

    func testGenericSessionsCannotAnswerOrEndEachOthersRequests() async throws {
        try startBus { $0.mainHoldSeconds = 5 }
        let body: [String: Any] = ["session_id": "local-1", "question": "Ready?", "choices": ["Yes", "No"]]
        async let first = send("POST", "/hooks/agent/demo-a/ask", body)
        _ = try await waitForPending()
        async let second = send("POST", "/hooks/agent/demo-b/ask", body)
        let actions = try await waitForPending(count: 2)
        XCTAssertEqual(actions.compactMap { $0["session_id"] as? String }, ["agent/demo-a/local-1", "agent/demo-b/local-1"])
        _ = try await send("POST", "/hooks/agent/demo-b/card", ["session_id": "local-1", "title": "Note"])
        let notes = try await cardsNow()
        XCTAssertEqual(notes.first?["session_id"] as? String, "agent/demo-b/local-1")
        _ = try await send("POST", "/hooks/agent/demo-a", ["session_id": "local-1", "ended": true])
        let left = try await pendingActions()
        XCTAssertEqual(left.first?["session_id"] as? String, "agent/demo-b/local-1")
        let id = try XCTUnwrap(left.first?["id"] as? String)
        _ = try await send("POST", "/api/actions/\(id)", ["choice": 0])
        let replies = try await [first, second]
        XCTAssertTrue(replies[0].data.isEmpty)
        XCTAssertEqual(replies[1].json["choice"] as? String, "Yes")
    }
}

extension SavedSessionsTests {
    func testPreviousCustomSessionIsUpdatedByItsOriginalID() async throws {
        bus.stop()
        let now = SavedSessionsTests.iso.string(from: clock.now)
        let old = ["id": "local/1", "agent": "demo", "state": "idle", "started_at": now, "last_heard": now]
        try JSONSerialization.data(withJSONObject: ["version": 1, "sessions": [old]]).write(to: file)
        try start()
        try await send("POST", "/hooks/agent/demo", ["session_id": "local/1", "state": "needs_input"])
        let updated = try await sessions()
        XCTAssertEqual(updated.count, 1)
        XCTAssertEqual(updated.first?["id"] as? String, "agent/demo/local/1")
        XCTAssertEqual(updated.first?["project"] as? String, "local/1")
        XCTAssertEqual(updated.first?["state"] as? String, "needs_input")
    }

    func testIndependentGenericIDsSurviveRestartAlongsideNativeSession() async throws {
        let projects = ["demo-a": "book", "demo-b": "game", "claude": "mcp"]
        for (agent, project) in projects {
            try await send("POST", "/hooks/agent/\(agent)", ["session_id": "local-1", "cwd": "/\(project)", "state": "idle"])
        }
        try await send("POST", "/hooks/claude/statusline", statusLine("local-1"))
        try restart()
        let snapshot = try await state()
        let activity = snapshot["activity"] as? [[String: Any]]
        XCTAssertEqual(Set(activity?.compactMap { $0["id"] as? String } ?? []), ["agent/demo-a/local-1", "agent/demo-b/local-1", "agent/claude/local-1", "local-1"])
        for (agent, project) in projects {
            let item = try await session("agent/\(agent)/local-1")
            XCTAssertEqual(item?["project"] as? String, project)
            XCTAssertEqual(item?["generic"] as? Bool, true)
        }
        try await send("POST", "/hooks/agent/demo-a", ["session_id": "local-1", "ended": true])
        let after = try await sessions()
        XCTAssertEqual(after.count, 3)
        XCTAssertFalse(after.contains { $0["agent"] as? String == "demo-a" })
        let native = try await session("local-1")
        XCTAssertEqual(native?["project"] as? String, "wm-demo")
        let refused = try await send("POST", "/hooks/claude/statusline", statusLine("agent/demo-b/local-1"))
        XCTAssertEqual(refused.status, 400)
    }
}
