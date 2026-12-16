import XCTest
import os
@testable import Wingmirror
import WingmirrorBus

extension XCTestCase {
    /// Keep the received bytes under a lock and decode only on the test's thread.
    func busState(_ port: UInt16, using session: URLSession = .shared) -> [String: Any] {
        let done = expectation(description: "state")
        let bytes = OSAllocatedUnfairLock(initialState: Data())
        session.dataTask(with: URL(string: "http://127.0.0.1:\(port)/api/state")!) { data, _, _ in
            if let data { bytes.withLock { $0 = data } }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        return (try? JSONSerialization.jsonObject(with: bytes.withLock { $0 }) as? [String: Any]) ?? [:]
    }
}

/// The menu bar icon's count, taken from what a real bus sends and not from a made-up state.
final class WaitingBusTests: XCTestCase {
    private var bus: Bus!
    private var port: UInt16 = 0

    override func setUpWithError() throws {
        var config = BusConfig()
        // Any free port, and never the live one.
        config.port = 0
        bus = Bus(config: config)
        port = try bus.start()
        XCTAssertNotEqual(port, 7317)
    }

    override func tearDown() {
        bus.stop()
        bus = nil
    }

    private func post(_ path: String, _ body: [String: Any], then: @escaping @Sendable (Int?) -> Void = { _ in }) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: request) { _, response, _ in then((response as? HTTPURLResponse)?.statusCode) }.resume()
    }

    private func send(_ path: String, _ body: [String: Any]) {
        let done = expectation(description: path)
        post(path, body) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private func state() -> [String: Any] { busState(port) }

    private func waitForCount(_ wanted: Int, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<100 where Waiting.count(in: state()) != wanted { usleep(20_000) }
        XCTAssertEqual(Waiting.count(in: state()), wanted, file: file, line: line)
        let checked = expectation(description: "The menu's lightweight count agrees with the panel")
        bus.waitingCount { actual in
            XCTAssertEqual(actual, wanted, file: file, line: line)
            checked.fulfill()
        }
        wait(for: [checked], timeout: 2)
    }

    func testARequestHeldForApprovalCountsUntilItIsAnswered() throws {
        send("hooks/agent/tester", ["session_id": "one", "state": "running"])
        XCTAssertEqual(Waiting.count(in: state()), 0)

        post("hooks/agent/tester/permission", ["session_id": "one", "tool": "Bash", "summary": "ls", "hold_seconds": 20])
        waitForCount(1)
        let held = try XCTUnwrap((state()["pending"] as? [[String: Any]])?.first?["id"] as? String)
        send("api/actions/\(held)", ["behavior": "deny"])
        waitForCount(0)
    }

    func testEachWaitingSessionCountsOnceAndWorkingOrIdleOnesDoNot() {
        send("hooks/agent/tester", ["session_id": "working", "state": "running"])
        send("hooks/agent/tester", ["session_id": "resting", "state": "idle"])
        send("hooks/agent/tester", ["session_id": "asking", "state": "needs_input"])
        post("hooks/agent/tester/permission", ["session_id": "held", "tool": "Bash", "summary": "ls", "hold_seconds": 20])
        post("hooks/agent/other/ask", ["session_id": "question", "question": "Which?", "choices": ["A", "B"], "hold_seconds": 20])
        waitForCount(3)
        // A session that ends is no longer waiting.
        send("hooks/agent/tester", ["session_id": "asking", "ended": true])
        waitForCount(2)
    }

    /// Claude Code's own notice that it is waiting for the next prompt is not somebody waiting.
    func testAClaudeCodeSessionWaitingForItsNextPromptDoesNotCount() {
        send("hooks/claude/notification", ["session_id": "abc", "notification_type": "idle_prompt"])
        XCTAssertEqual((state()["sessions"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(Waiting.count(in: state()), 0)
        send("hooks/claude/notification", ["session_id": "abc", "notification_type": "permission_prompt"])
        XCTAssertEqual(Waiting.count(in: state()), 1)
    }

    /// Requests through a session with a cache used to leave answers on disk.
    func testTheAppsOwnRequestsKeepNothing() throws {
        let configuration = OwnRequests.session.configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertEqual(configuration.requestCachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertNil(configuration.httpCookieStorage)

        // And it still reaches the bus.
        send("hooks/agent/tester", ["session_id": "asking", "state": "needs_input"])
        XCTAssertEqual(Waiting.count(in: busState(port, using: OwnRequests.session)), 1)
    }

    /// What an earlier version left in the Caches folder goes when the app opens, and nothing
    /// else in that folder is touched.
    func testWhatEarlierVersionsKeptIsRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-cache-\(UUID().uuidString)", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: folder.appendingPathComponent("fsCachedData"), withIntermediateDirectories: true)
        try manager.createDirectory(at: folder.appendingPathComponent("WebKit"), withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        for name in ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData/0A1B", "WebKit/kept"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }

        OwnRequests.forgetWhatWasKept(in: folder)

        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), ["WebKit"])
        XCTAssertTrue(manager.fileExists(atPath: folder.appendingPathComponent("WebKit/kept").path))
        // A folder that is not there, and no folder at all, are no trouble.
        OwnRequests.forgetWhatWasKept(in: folder.appendingPathComponent("missing"))
        OwnRequests.forgetWhatWasKept(in: nil)
    }
}
