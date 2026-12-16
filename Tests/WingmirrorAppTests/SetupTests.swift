import AppKit
import SwiftUI
import XCTest
@testable import Wingmirror
import WingmirrorBus

final class SetupTrialTests: XCTestCase {
    func testWhatTheBusAnswersIsReadAsAnsweredLapsedOrNotSent() {
        XCTAssertEqual(SetupTrial.outcome(status: 200, reply: ["choice": "Yes", "index": 0]), .answered("Yes"))
        XCTAssertEqual(SetupTrial.outcome(status: 200, reply: ["choice": "No", "index": 1]), .answered("No"))
        // An empty answer is nobody deciding, which is not an answer of either kind.
        XCTAssertEqual(SetupTrial.outcome(status: 200, reply: nil), .lapsed)
        XCTAssertEqual(SetupTrial.outcome(status: 200, reply: [:]), .lapsed)
        guard case .failed(let busy) = SetupTrial.outcome(status: 409, reply: ["error": "already_asking"]) else { return XCTFail("a second question is refused") }
        XCTAssertTrue(busy.contains("already on the panel"))
        guard case .failed(let silent) = SetupTrial.outcome(status: nil, reply: nil) else { return XCTFail("no answer at all is a failure") }
        XCTAssertTrue(silent.contains("did not answer"))
        guard case .failed(let refused) = SetupTrial.outcome(status: 400, reply: ["error": "ask_needs_a_question"]) else { return XCTFail("a refusal is a failure") }
        XCTAssertTrue(refused.contains("400") && refused.contains("ask_needs_a_question"))
    }

    func testTheRowTicksOnlyWhenAnswered() {
        XCTAssertEqual(SetupTrial.row(.notTried).step, .toDo)
        XCTAssertEqual(SetupTrial.row(.notTried).button, "Send Test")
        XCTAssertEqual(SetupTrial.row(.answered("Yes")).step, .done)
        XCTAssertTrue(SetupTrial.row(.answered("Yes")).detail.contains("“Yes”"))
        XCTAssertNotEqual(SetupTrial.row(.lapsed).step, .done)
        XCTAssertTrue(SetupTrial.row(.lapsed).detail.hasPrefix("Nobody tapped within a minute"))
        XCTAssertTrue(SetupTrial.row(.notTried).detail.contains("marked as a test"))
        XCTAssertNotEqual(SetupTrial.row(.failed("why")).step, .done)
        XCTAssertEqual(SetupTrial.row(.failed("why")).detail, "why")
    }

    func testWhileWaitingItSaysSoAndCannotBeSentTwice() {
        let waiting = SetupTrial.row(.waiting)
        XCTAssertTrue(waiting.detail.hasPrefix("Waiting for a tap on the panel…"))
        XCTAssertNil(waiting.button)
        XCTAssertNotEqual(waiting.step, .done)
    }

    func testTheQuestionSaysItIsATestAndOffersNothingToApprove() {
        XCTAssertTrue(SetupTrial.question.contains("test"))
        XCTAssertEqual(SetupTrial.choices, ["Yes", "No"])
        XCTAssertEqual(SetupTrial.ask["session_id"] as? String, SetupTrial.session)
        XCTAssertEqual(SetupTrial.end["ended"] as? Bool, true)
        XCTAssertEqual(SetupTrial.end["session_id"] as? String, SetupTrial.session)
    }

    func testTheTestIsNotCountedAsSomebodyWaiting() {
        let state: [String: Any] = ["sessions": [
            ["id": SetupTrial.session, "agent": SetupTrial.agent, "state": "waiting_permission"],
            ["id": "abc", "agent": "claude", "state": "waiting_permission"],
        ]]
        XCTAssertEqual(Waiting.count(in: state), 1)
    }

    // MARK: against a real bus, on a port of its own

    private func post(_ port: UInt16, _ path: String, _ body: [String: Any], timeout: TimeInterval = 10, then: @escaping @Sendable (Int?, [String: Any]?) -> Void) -> URLSessionDataTask {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            then((response as? HTTPURLResponse)?.statusCode, data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])
        }
        task.resume()
        return task
    }

    private func state(_ port: UInt16) -> [String: Any] { busState(port) }

    private func pending(_ port: UInt16) -> [[String: Any]] { (state(port)["pending"] as? [[String: Any]]) ?? [] }
    private func sessions(_ port: UInt16) -> [[String: Any]] { (state(port)["sessions"] as? [[String: Any]]) ?? [] }

    /// Waits until the bus has the question, or has let go of it.
    private func waitForPending(_ port: UInt16, count: Int) {
        for _ in 0..<100 where pending(port).count != count { usleep(20_000) }
        XCTAssertEqual(pending(port).count, count)
    }

    private func startBus() throws -> (Bus, UInt16) {
        var config = BusConfig()
        // Any free port, and never the live one.
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        XCTAssertNotEqual(port, 7317)
        return (bus, port)
    }

    func testTheQuestionIsAskedAsATestAnsweredAndLeavesNothingBehind() throws {
        let (bus, port) = try startBus()
        defer { bus.stop() }
        let answered = expectation(description: "answered")
        _ = post(port, "hooks/agent/\(SetupTrial.agent)/ask", SetupTrial.ask) { status, reply in
            XCTAssertEqual(SetupTrial.outcome(status: status, reply: reply), .answered("Yes"))
            answered.fulfill()
        }
        waitForPending(port, count: 1)
        let asked = try XCTUnwrap(pending(port).first)
        XCTAssertEqual(asked["session_id"] as? String, "agent/\(SetupTrial.agent)/\(SetupTrial.session)")
        XCTAssertEqual(asked["tool"] as? String, "Question")
        XCTAssertEqual(asked["choices"] as? [String], ["Yes", "No"])
        XCTAssertEqual(asked["summary"] as? String, SetupTrial.question)
        XCTAssertEqual(sessions(port).first?["agent"] as? String, SetupTrial.agent)
        // The card is headed with a name a person can read, not the session's id.
        XCTAssertEqual(sessions(port).first?["project"] as? String, "Setup test")
        // It does not light the menu bar icon.
        XCTAssertEqual(Waiting.count(in: state(port)), 0)

        let tapped = expectation(description: "tapped")
        _ = post(port, "api/actions/\(asked["id"] as? String ?? "")", ["choice": 0]) { _, _ in tapped.fulfill() }
        wait(for: [tapped, answered], timeout: 5)

        let ended = expectation(description: "ended")
        _ = post(port, "hooks/agent/\(SetupTrial.agent)", SetupTrial.end) { status, _ in
            XCTAssertEqual(status, 204)
            ended.fulfill()
        }
        wait(for: [ended], timeout: 5)
        XCTAssertTrue(pending(port).isEmpty)
        XCTAssertTrue(sessions(port).isEmpty)
    }

    func testClosingSetupTakesTheQuestionOffThePanel() throws {
        let (bus, port) = try startBus()
        defer { bus.stop() }
        // What the app does when the window closes: it hangs up, and ends the test's session.
        let asking = post(port, "hooks/agent/\(SetupTrial.agent)/ask", SetupTrial.ask, timeout: 30) { _, _ in }
        waitForPending(port, count: 1)
        asking.cancel()
        waitForPending(port, count: 0)
        let ended = expectation(description: "ended")
        _ = post(port, "hooks/agent/\(SetupTrial.agent)", SetupTrial.end) { _, _ in ended.fulfill() }
        wait(for: [ended], timeout: 5)
        XCTAssertTrue(sessions(port).isEmpty)
    }

    func testEndingTheSessionAloneAlsoTakesTheQuestionAway() throws {
        let (bus, port) = try startBus()
        defer { bus.stop() }
        let released = expectation(description: "released")
        _ = post(port, "hooks/agent/\(SetupTrial.agent)/ask", SetupTrial.ask, timeout: 30) { status, reply in
            XCTAssertEqual(SetupTrial.outcome(status: status, reply: reply), .lapsed)
            released.fulfill()
        }
        waitForPending(port, count: 1)
        _ = post(port, "hooks/agent/\(SetupTrial.agent)", SetupTrial.end) { _, _ in }
        wait(for: [released], timeout: 5)
        XCTAssertTrue(pending(port).isEmpty)
        XCTAssertTrue(sessions(port).isEmpty)
    }

    func testAQuestionNobodyAnswersLapses() throws {
        let (bus, port) = try startBus()
        defer { bus.stop() }
        var short = SetupTrial.ask
        short["hold_seconds"] = 1
        let over = expectation(description: "over")
        _ = post(port, "hooks/agent/\(SetupTrial.agent)/ask", short) { status, reply in
            XCTAssertEqual(SetupTrial.outcome(status: status, reply: reply), .lapsed)
            over.fulfill()
        }
        wait(for: [over], timeout: 5)
    }
}
