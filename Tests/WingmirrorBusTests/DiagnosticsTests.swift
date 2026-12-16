import XCTest
@testable import WingmirrorBus

final class LineBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func add(_ line: String) { lock.lock(); stored.append(line); lock.unlock() }
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return stored }
    var diagnostics: [String] { lines.filter { $0.hasPrefix("diag ") } }
}

final class DiagnosticsTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    var clock: TestClock!
    var log: LineBox!

    override func setUp() {
        clock = TestClock()
        log = LineBox()
    }

    override func tearDown() {
        bus?.stop()
        bus = nil
    }

    func start(on: Bool, token: String? = nil) throws {
        var config = BusConfig()
        config.port = 0
        config.now = { [clock] in clock!.now }
        config.log = { [log] in log!.add($0) }
        config.diagnostics = on
        config.panelToken = token
        bus = Bus(config: config)
        port = try bus.start()
    }

    func send(_ method: String, _ path: String, _ body: Any? = nil, headers: [String: String] = [:]) async throws -> Reply {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return Reply(status: (response as! HTTPURLResponse).statusCode, data: data)
    }

    func lines(_ texts: String..., kind: String = "tap") -> [String: Any] {
        ["lines": texts.map { ["kind": kind, "text": $0] }]
    }

    /// Something asked of the bus after the lines, so that they have been written by the time it answers.
    func settled() async throws { _ = try await send("GET", "/api/health") }

    func testOffByDefaultAndNothingIsWritten() async throws {
        try start(on: false)
        let got1 = try await send("GET", "/api/state").json["diagnostics"] as? Bool
        XCTAssertEqual(got1, false)
        let reply = try await send("POST", "/api/diagnostics", lines("07f agents: Approve, 80 ms; asked: allow"))
        XCTAssertEqual(reply.status, 409)
        XCTAssertEqual(reply.json["error"] as? String, "diagnostics_off")
        bus.note("touch", "07f at 1,1 to 1,1")
        try await settled()
        XCTAssertEqual(log.lines, [], "off, not one line is written that was not written before")
    }

    func testTheSwitchShowsInTheStateAndCanBeTurnedWhileRunning() async throws {
        try start(on: false)
        bus.setDiagnostics(true)
        let got2 = try await send("GET", "/api/state").json["diagnostics"] as? Bool
        XCTAssertEqual(got2, true)
        let got3 = try await send("POST", "/api/diagnostics", lines("07f agents: card, 80 ms; click")).status
        XCTAssertEqual(got3, 200)
        bus.note("touch", "07f at 1,1 to 1,1")
        bus.setDiagnostics(false)
        let got4 = try await send("GET", "/api/state").json["diagnostics"] as? Bool
        XCTAssertEqual(got4, false)
        let got5 = try await send("POST", "/api/diagnostics", lines("080 agents: card, 80 ms; click")).status
        XCTAssertEqual(got5, 409)
        XCTAssertEqual(log.diagnostics, ["diag tap 07f agents: card, 80 ms; click", "diag touch 07f at 1,1 to 1,1"])
    }

    func testOnlyThePanelMayWrite() async throws {
        try start(on: true, token: "panel-secret")
        let got6 = try await send("POST", "/api/diagnostics", lines("x")).status
        XCTAssertEqual(got6, 403)
        let got7 = try await send("POST", "/api/diagnostics", lines("x"), headers: ["Origin": "http://evil.example"]).status
        XCTAssertEqual(got7, 403)
        let got8 = try await send("GET", "/api/diagnostics", headers: ["X-Wingmirror-Panel": "panel-secret"]).status
        XCTAssertEqual(got8, 405)
        XCTAssertEqual(log.diagnostics, [])
        let reply = try await send("POST", "/api/diagnostics", lines("07f agents: Deny, 70 ms; asked: deny"), headers: ["X-Wingmirror-Panel": "panel-secret"])
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.json["written"] as? Int, 1)
        XCTAssertEqual(log.diagnostics, ["diag tap 07f agents: Deny, 70 ms; asked: deny"])
    }

    func testLinesAreKeptToOneLineCutAndOfAKnownKind() async throws {
        try start(on: true)
        let long = String(repeating: "a", count: 500)
        let reply = try await send("POST", "/api/diagnostics", ["lines": [
            ["kind": "tap", "text": "one\ntwo\r\u{1B}[31mthree\u{2028}four"],
            ["kind": "widget", "text": long],
            ["kind": "touch", "text": "a page cannot write the app's own lines"],
            ["kind": "health", "text": "nor these"],
            ["kind": "tap", "text": "   "],
            ["kind": "tap"],
            "not an object",
        ]])
        XCTAssertEqual(reply.json["written"] as? Int, 2)
        XCTAssertEqual(log.diagnostics, ["diag tap one two  [31mthree four", "diag widget " + String(repeating: "a", count: 200)])
        let got9 = try await send("POST", "/api/diagnostics", ["lines": "no"]).status
        XCTAssertEqual(got9, 400)
        let got10 = try await send("POST", "/api/diagnostics", lines(String(repeating: "b", count: 5000))).status
        XCTAssertEqual(got10, 413)
    }

    func testLinesThatComeTooFastAreDroppedAndCounted() async throws {
        try start(on: true)
        // Thirty at once are taken; the rest of a flood is not.
        for batch in 0..<4 {
            let reply = try await send("POST", "/api/diagnostics", ["lines": (0..<10).map { ["kind": "tap", "text": "line \(batch * 10 + $0)"] }])
            XCTAssertEqual(reply.json["written"] as? Int, batch < 3 ? 10 : 0)
        }
        XCTAssertEqual(log.diagnostics.count, 30)
        // Two more a second from then on, and the first line through says what was lost.
        clock.advance(1)
        let got11 = try await send("POST", "/api/diagnostics", lines("a", "b", "c")).json["written"] as? Int
        XCTAssertEqual(got11, 2)
        XCTAssertEqual(Array(log.diagnostics.suffix(3)), ["diag dropped 10 lines from the panel: they came too fast", "diag tap a", "diag tap b"])
        // After a quiet minute the whole allowance is back, and no more than that.
        clock.advance(60)
        let reply = try await send("POST", "/api/diagnostics", ["lines": (0..<25).map { ["kind": "tap", "text": "later \($0)"] }])
        XCTAssertEqual(reply.json["written"] as? Int, 25)
    }

    func testTheAppsOwnLinesAreLimitedToo() async throws {
        try start(on: true)
        for index in 0..<70 { bus.note("touch", "\(index)") }
        try await settled()
        XCTAssertEqual(log.diagnostics.count, 60)
        clock.advance(1)
        bus.note("touch", "later")
        try await settled()
        XCTAssertEqual(Array(log.diagnostics.suffix(2)), ["diag dropped 10 lines from the app: they came too fast", "diag touch later"])
    }

    func testTheHealthLineCountsHooksAndRefusalsSinceItWasLastAsked() async throws {
        try start(on: true, token: "panel-secret")
        _ = try await send("POST", "/hooks/agent/codex", ["session_id": "s1", "state": "running"])
        _ = try await send("POST", "/hooks/agent/codex", ["session_id": "s2", "state": "idle"])
        _ = try await send("GET", "/api/state")
        func health() async -> String { await withCheckedContinuation { done in bus.diagnosticsHealth { done.resume(returning: $0) } } }
        let first = await health()
        XCTAssertEqual(first, "0 streams, 2 hook requests, 1 refused, 2 sessions, 0 waiting")
        let second = await health()
        XCTAssertEqual(second, "0 streams, 0 hook requests, 0 refused, 2 sessions, 0 waiting")
    }
}
