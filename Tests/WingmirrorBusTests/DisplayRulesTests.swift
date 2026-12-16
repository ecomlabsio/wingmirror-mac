import XCTest
@testable import WingmirrorBus

/// A panel that takes its time, as a real one can.
final class SlowDisplay: DisplayControlling {
    var onChange: (() -> Void)?
    let delay: TimeInterval
    init(delay: TimeInterval) { self.delay = delay }
    func read() throws -> DisplayState { Thread.sleep(forTimeInterval: delay); return StubDisplay.defaults }
    func apply(_ changes: DisplayChanges) throws -> DisplayState { Thread.sleep(forTimeInterval: delay); return StubDisplay.defaults }
    func reset() throws -> DisplayState { Thread.sleep(forTimeInterval: delay); return StubDisplay.defaults }
}

final class DisplayRulesTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    var clock: TestClock!
    var display: StubDisplay!

    override func tearDown() {
        bus?.stop()
    }

    func start(at hour: Int = 12, minute: Int = 0, _ adjust: (inout BusConfig) -> Void = { _ in }) throws {
        clock = TestClock()
        clock.set(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: hour, minute: minute))!)
        display = StubDisplay()
        var config = BusConfig()
        config.port = 0
        config.tickSeconds = 0.05
        config.now = { [clock] in clock!.now }
        adjust(&config)
        bus = Bus(config: config, display: display)
        port = try bus.start()
    }

    @discardableResult
    func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> (status: Int, json: [String: Any]) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:])
    }

    func panel() async throws -> [String: Any] {
        try await send("GET", "/api/display").json
    }

    /// Polls until the panel shows what is expected, or fails with what it showed instead.
    func expect(_ key: String, _ value: AnyHashable, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) async throws {
        var last: AnyHashable?
        for _ in 0..<60 {
            last = try await panel()[key] as? AnyHashable
            if last == value { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("\(key) is \(String(describing: last)), expected \(value). \(message)", file: file, line: line)
    }

    /// Lets several ticks pass, for checking that something did not happen.
    func settle() async throws { try await Task.sleep(nanoseconds: 300_000_000) }

    func ask(_ id: String = "s1") async throws { try await send("POST", "/hooks/claude/notification", ["session_id": id, "notification_type": "agent_needs_input"]) }
    func work(_ id: String = "s1") async throws { try await send("POST", "/hooks/claude/turn", ["session_id": id, "hook_event_name": "UserPromptSubmit"]) }
    func rest(_ id: String = "s1") async throws { try await send("POST", "/hooks/claude/turn", ["session_id": id, "hook_event_name": "Stop"]) }

    // MARK: the bus stays quick

    func testASlowPanelDoesNotSlowTheBus() async throws {
        clock = TestClock()
        var config = BusConfig()
        config.port = 0
        bus = Bus(config: config, display: SlowDisplay(delay: 0.6))
        port = try bus.start()

        async let slow = send("GET", "/api/display")
        try await Task.sleep(nanoseconds: 50_000_000)
        let started = Date()
        let health = try await send("GET", "/api/health")
        let hook = try await send("POST", "/hooks/claude/statusline", ["session_id": "s1"])
        let state = try await send("GET", "/api/state")
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.2, "health, a hook and the snapshot must not wait for the panel")
        XCTAssertEqual(health.status, 200)
        XCTAssertEqual(hook.status, 204)
        XCTAssertEqual((state.json["sessions"] as? [Any])?.count, 1)
        let reply = try await slow
        XCTAssertEqual(reply.status, 200)
    }

    // MARK: brightness follows the agents

    func testCalmAndAttentionBrightness() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["calm_brightness": 30, "attention_brightness": 90])
        try await expect("brightness", 30, "nothing needs you, so the panel dims")
        try await ask()
        try await expect("brightness", 90, "an agent needs you, so it brightens")
        try await rest()
        try await expect("brightness", 30)
    }

    func testNothingIsWrittenWhenNothingChanges() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["calm_brightness": 30])
        try await expect("brightness", 30)
        try await settle()
        try await work()
        try await rest()
        try await settle()
        XCTAssertEqual(display.history, [DisplayChanges(brightness: 30)], "one write, not one per tick or per event")
    }

    func testRulesAreOffUntilSet() async throws {
        try start(at: 2)
        try await ask()
        try await settle()
        XCTAssertTrue(display.history.isEmpty)
        let state = try await panel()
        XCTAssertEqual(state["brightness"] as? Int, 95)
        XCTAssertEqual(state["power"] as? String, "on")
    }

    // MARK: a manual change holds the rules off

    func testManualChangeSuspendsTheRulesForTenMinutes() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["calm_brightness": 30])
        try await expect("brightness", 30)

        let manual = try await send("PUT", "/api/display", ["brightness": 70])
        XCTAssertEqual(manual.json["brightness"] as? Int, 70)
        clock.advance(9 * 60)
        try await settle()
        let held = try await panel()
        XCTAssertEqual(held["brightness"] as? Int, 70, "nine minutes on, the slider's value still stands")

        clock.advance(2 * 60)
        try await expect("brightness", 30, "after ten minutes the rules take over again")
    }

    // MARK: blanking

    func testARecoverySaveFailureLeavesTheDisplayVisibleAndTheRulesCanRetry() async throws {
        final class Blocked: DisplayControlling {
            var onChange: (() -> Void)?
            let stub = StubDisplay()
            let lock = NSLock()
            var attempts = 0
            func read() throws -> DisplayState { try stub.read() }
            func reset() throws -> DisplayState { try stub.reset() }
            func apply(_ changes: DisplayChanges) throws -> DisplayState {
                if changes.power == "standby" {
                    let count = lock.withLock { attempts += 1; return attempts }
                    if count <= 2 { throw DisplayError.recoveryUnavailable }
                }
                return try stub.apply(changes)
            }
        }
        clock = TestClock()
        let blocked = Blocked()
        var config = BusConfig()
        config.port = 0
        config.tickSeconds = 0.05
        config.now = { [clock] in clock!.now }
        bus = Bus(config: config, display: blocked)
        port = try bus.start()
        try await expect("power", "on")
        let manual = try await send("PUT", "/api/display", ["power": "standby"])
        XCTAssertEqual(manual.status, 500)
        XCTAssertEqual(manual.json["error"] as? String, "display_recovery_not_saved")
        try await send("PUT", "/api/display/rules", ["blank_after_idle_minutes": 1])
        clock.advance(61)
        try await settle()
        let state = try await send("GET", "/api/state")
        XCTAssertEqual((state.json["display"] as? [String: Any])?["power"] as? String, "on")
        XCTAssertEqual(blocked.lock.withLock { blocked.attempts }, 2, "hold off after the automatic save failed")
        clock.advance(61)
        try await settle()
        XCTAssertEqual(try blocked.read().power, "standby")
    }

    func testScheduleAcrossMidnightAndWakeOnAttention() async throws {
        try start(at: 22, minute: 30)
        try await send("PUT", "/api/display/rules", ["schedule": ["from": "23:00", "to": "07:00"], "wake_on_attention": true])
        try await settle()
        let before = try await panel()
        XCTAssertEqual(before["power"] as? String, "on", "22:30 is before the window")

        clock.advance(45 * 60)   // 23:15
        try await expect("power", "standby", "the rules use the fully dark standby unless told otherwise")
        clock.advance(4 * 3600)  // 03:15, past midnight, still inside
        try await settle()
        let night = try await panel()
        XCTAssertEqual(night["power"] as? String, "standby")

        // An agent needs you: that beats the schedule.
        try await ask()
        try await expect("power", "on")
        // Once it is dealt with, the schedule blanks the panel again.
        try await rest()
        try await expect("power", "standby")

        clock.advance(4 * 3600)  // 07:15
        try await expect("power", "on", "the window is over")
    }

    func testWithoutWakeOnAttentionTheScheduleHolds() async throws {
        try start(at: 23, minute: 30)
        try await send("PUT", "/api/display/rules", ["schedule": ["from": "23:00", "to": "07:00"], "blank_mode": "blank"])
        try await expect("power", "blank", "blank_mode chooses the kind that a touch can wake")
        try await ask()
        try await settle()
        let state = try await panel()
        XCTAssertEqual(state["power"] as? String, "blank")
    }

    func testWakeOnAttentionWakesAPanelBlankedByHand() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["wake_on_attention": true])
        let blanked = try await send("PUT", "/api/display", ["power": "blank"])
        XCTAssertEqual(blanked.json["power"] as? String, "blank")
        try await settle()
        let still = try await panel()
        XCTAssertEqual(still["power"] as? String, "blank", "nothing wakes it while nothing needs you")
        try await ask()
        try await expect("power", "on", "even inside the manual hold, needing you wakes the panel")
    }

    /// The setup window's own test question, held for a second as the app would ask it.
    func askTheSetupTest() async throws {
        let reply = try await send("POST", "/hooks/agent/\(Bus.setupAgent)/ask", ["session_id": "wingmirror-setup-test", "question": "Can you see it on the panel?", "choices": ["Yes", "No"], "hold_seconds": 1])
        XCTAssertEqual(reply.status, 200)
    }

    func testTheSetupWindowsTestQuestionDoesNotBrightenThePanel() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["calm_brightness": 30, "attention_brightness": 90])
        try await expect("brightness", 30)
        async let asked: Void = askTheSetupTest()
        try await settle()
        let during = try await panel()
        XCTAssertEqual(during["brightness"] as? Int, 30, "the test is not an agent needing you")
        let waiting = try await send("GET", "/api/state").json["sessions"] as? [[String: Any]]
        XCTAssertEqual(waiting?.first?["state"] as? String, "waiting_permission", "it is still on the panel to be answered")
        try await asked
        // An agent that needs you still brightens it.
        try await ask()
        try await expect("brightness", 90)
    }

    func testTheSetupWindowsTestQuestionDoesNotWakeThePanel() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["blank_after_idle_minutes": 20, "wake_on_attention": true])
        try await work()
        try await rest()
        clock.advance(21 * 60)
        try await expect("power", "standby", "nothing has worked for twenty minutes")
        // It neither wakes the panel as a request would nor counts as work that would end the idle time.
        async let asked: Void = askTheSetupTest()
        try await settle()
        let during = try await panel()
        XCTAssertEqual(during["power"] as? String, "standby")
        try await asked
        try await settle()
        let after = try await panel()
        XCTAssertEqual(after["power"] as? String, "standby")
        // An agent that needs you still wakes it.
        try await ask()
        try await expect("power", "on")
    }

    func testAPanelBlankedByHandStaysBlankWhenTheRulesWouldNotHaveBlankedIt() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["calm_brightness": 30])
        try await send("PUT", "/api/display", ["power": "blank"])
        clock.advance(11 * 60)
        try await settle()
        let state = try await panel()
        XCTAssertEqual(state["power"] as? String, "blank", "only a person, or an agent needing them, undoes a manual blank")
    }

    func testBlankAfterIdle() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["blank_after_idle_minutes": 20])
        try await work()
        // A session at work keeps reporting in, and is not idle however long it runs.
        for _ in 0..<4 {
            clock.advance(8 * 60)
            try await send("POST", "/hooks/claude/statusline", ["session_id": "s1"])
        }
        try await settle()
        let busy = try await panel()
        XCTAssertEqual(busy["power"] as? String, "on", "a session at work is not idle, however long it runs")

        try await rest()
        clock.advance(19 * 60)
        try await settle()
        let waiting = try await panel()
        XCTAssertEqual(waiting["power"] as? String, "on")
        clock.advance(2 * 60)
        try await expect("power", "standby")
        try await work()
        try await expect("power", "on", "work starting again lights the panel")
    }

    func testASessionThatWentQuietStopsCountingAsWork() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["blank_after_idle_minutes": 20])
        try await work()
        // Killed without a word: no heartbeat, no end. It is dropped after ten minutes and the
        // idle time runs from when it was last heard from.
        clock.advance(25 * 60)
        try await expect("power", "standby", "a session that is no longer there does not keep the panel lit")
    }

    // MARK: the rules themselves

    func testRulesAreValidated() async throws {
        try start()
        for bad: [String: Any] in [["calm_brightness": 130], ["calm_brightness": "low"], ["attention_brightness": true], ["wake_on_attention": "yes"],
                                   ["blank_after_idle_minutes": 0], ["schedule": ["from": "23:00"]], ["schedule": ["from": "25:00", "to": "07:00"]], ["blank_mode": "off"], ["blank_mode": NSNull()], ["input_source": 1]] {
            let reply = try await send("PUT", "/api/display/rules", bad)
            XCTAssertEqual(reply.status, 400, "\(bad)")
        }
        let cleared = try await send("PUT", "/api/display/rules", ["calm_brightness": 40, "schedule": NSNull()])
        XCTAssertEqual(cleared.status, 200)
        XCTAssertEqual(cleared.json["calm_brightness"] as? Int, 40)
        XCTAssertTrue(cleared.json["schedule"] is NSNull)
    }

    func testRulesSurviveARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-rules-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try start { $0.rulesURL = file }
        try await send("PUT", "/api/display/rules", ["wake_on_attention": true, "attention_brightness": 85])
        bus.stop()
        try start { $0.rulesURL = file }
        let rules = try await send("GET", "/api/display/rules").json
        XCTAssertEqual(rules["wake_on_attention"] as? Bool, true)
        XCTAssertEqual(rules["attention_brightness"] as? Int, 85)
        XCTAssertTrue(rules["calm_brightness"] is NSNull)
    }

    func testAPersonCanSleepThePanelAndAnAgentWakesIt() async throws {
        try start()
        try await send("PUT", "/api/display/rules", ["wake_on_attention": true])
        let asleep = try await send("PUT", "/api/display", ["power": "standby"])
        XCTAssertEqual(asleep.json["power"] as? String, "standby")
        let bad = try await send("PUT", "/api/display", ["power": "off"])
        XCTAssertEqual(bad.status, 400)
        try await ask()
        try await expect("power", "on")
    }

    func testSharpnessIsReadWrittenAndClamped() async throws {
        try start()
        let initial = try await panel()
        XCTAssertEqual(initial["sharpness"] as? Int, 4)
        XCTAssertEqual((initial["max"] as? [String: Any])?["sharpness"] as? Int, 4)
        let set = try await send("PUT", "/api/display", ["sharpness": 9])
        XCTAssertEqual(set.json["sharpness"] as? Int, 4)
        let low = try await send("PUT", "/api/display", ["sharpness": 2])
        XCTAssertEqual(low.json["sharpness"] as? Int, 2)
    }
}
