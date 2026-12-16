import XCTest
@testable import WingmirrorBus

extension DisplayRulesTests {
    func testABlockedSaveLeavesThePreviousLayoutAndRulesAndCanBeRetried() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let layout = folder.appendingPathComponent("layout.json")
        let rules = folder.appendingPathComponent("rules.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder) // A file where a directory is needed.
        try start { $0.layoutURL = layout; $0.rulesURL = rules }
        let proposal = ["pages": [["name": "Desk", "widgets": [Any]()]]]
        let failed = try await send("PUT", "/api/layout", proposal)
        XCTAssertEqual(failed.status, 500)
        XCTAssertEqual(failed.json["error"] as? String, "layout_not_saved")
        let old = try await send("GET", "/api/layout")
        XCTAssertEqual((old.json["pages"] as? [Any])?.count, 0)
        let rejected = try await send("PUT", "/api/display/rules", ["wake_on_attention": true])
        XCTAssertEqual(rejected.status, 500)
        let before = try await send("GET", "/api/display/rules")
        XCTAssertEqual(before.json["wake_on_attention"] as? Bool, false)

        try FileManager.default.removeItem(at: folder)
        let accepted = try await send("PUT", "/api/layout", proposal)
        XCTAssertEqual(accepted.status, 200)
        let changed = try await send("PUT", "/api/display/rules", ["wake_on_attention": true])
        XCTAssertEqual(changed.status, 200)
        bus.stop()
        try start { $0.layoutURL = layout; $0.rulesURL = rules }
        let restored = try await send("GET", "/api/layout")
        XCTAssertEqual((restored.json["pages"] as? [[String: Any]])?.first?["name"] as? String, "Desk")
        let after = try await send("GET", "/api/display/rules")
        XCTAssertEqual(after.json["wake_on_attention"] as? Bool, true)
    }

    func testTallyIsRetriedWhenTheFolderBecomesAvailable() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent("tally.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder)
        try start { $0.tallyURL = file }
        try await send("POST", "/hooks/agent/check", ["session_id": "count", "state": "idle"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.removeItem(at: folder)
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: file.path) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}

extension SavedSessionsTests {
    func testStopIsIdempotentAndFlushesBothNewCardsBeforeTheBatchTimer() async throws {
        try restart { $0.sessionsSaveSeconds = 60 }
        for id in ["first", "second"] { _ = try await send("POST", "/hooks/claude/statusline", statusLine(id)) }
        bus.stop()
        bus.stop()
        try start()
        let restored = try await sessions()
        XCTAssertEqual(Set(restored.compactMap { $0["id"] as? String }), ["first", "second"])
    }
}
