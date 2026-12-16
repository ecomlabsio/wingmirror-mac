import AppKit
import SwiftUI
import XCTest
import WingmirrorBus
@testable import Wingmirror

final class SetupStatusTests: XCTestCase {
    func testInstallationAndAConfirmedEventAreSeparate() {
        let when = Date()
        let before = SetupAgentRow.status(installed: false, lastEvent: when, instructions: SetupAgentRow.codexChanges)
        XCTAssertEqual(before.step, .toDo)
        XCTAssertTrue(before.text.contains("~/.codex/hooks.json"))
        XCTAssertTrue(before.text.contains("~/.codex/config.toml"))
        let waiting = SetupAgentRow.status(installed: true, lastEvent: nil, instructions: "", waiting: SetupAgentRow.codexTrust)
        XCTAssertEqual(waiting.step, .note)
        XCTAssertTrue(waiting.text.contains("first event"))
        XCTAssertTrue(waiting.text.contains("/hooks"))
        let confirmed = SetupAgentRow.status(installed: true, lastEvent: when, instructions: "", detail: "Own policy.")
        XCTAssertEqual(confirmed.step, .done)
        XCTAssertTrue(confirmed.text.contains(when.formatted(date: .abbreviated, time: .shortened)))
        XCTAssertTrue(confirmed.text.contains("Own policy."))
    }

    func testOnlyTheActualAdapterCountsAsItsFirstEvent() async throws {
        var config = BusConfig()
        config.port = 0
        config.agentsInstalled = { ["codex": true] }
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }
        guard port != 7317 else { return XCTFail("test bus should use a spare port") }
        func latest() async -> [String: Date] {
            await withCheckedContinuation { reply in bus.latestAgentEvents { reply.resume(returning: $0) } }
        }
        func send(_ route: String) async throws {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hooks/\(route)")!)
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["session_id": UUID().uuidString])
            let (_, response) = try await OwnRequests.session.data(for: request)
            XCTAssertTrue((200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0))
        }
        try await send("agent/codex")
        let before = await latest()
        XCTAssertNil(before["codex"])
        XCTAssertNotNil(before["other"])
        let now = Date()
        try await send("codex/session-start")
        let after = await latest()
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(after["codex"]), now)
    }
}

final class PanelRowTests: XCTestCase {
    func testWithTheEdgeItSaysWhetherItsControlsAnswerAndWhereToArrangeIt() {
        let answering = PanelRow.detail(edge: "2560 × 720", displayAnswering: true)
        XCTAssertTrue(answering.hasPrefix("Xeneon Edge found (2560 × 720), and its brightness and blanking are answering."))
        XCTAssertTrue(answering.hasSuffix("tap Edit at the end of its bar."))

        let silent = PanelRow.detail(edge: "2560 × 720", displayAnswering: false)
        XCTAssertTrue(silent.contains("brightness and blanking are not answering"))
        XCTAssertTrue(silent.contains("the panel works without them"))
    }

    func testBeforeTheBusHasBeenAskedNothingIsSaidOfTheControls() {
        let unknown = PanelRow.detail(edge: "2560 × 720", displayAnswering: nil)
        XCTAssertFalse(unknown.contains("brightness"))
        XCTAssertTrue(unknown.hasPrefix("Xeneon Edge found (2560 × 720). The panel is on it now."))
        XCTAssertTrue(unknown.contains("Edit"))
    }

    func testInAWindowThereAreNoControlsToSpeakOf() {
        for answering in [true, false, nil] as [Bool?] {
            let text = PanelRow.detail(edge: nil, displayAnswering: answering)
            XCTAssertTrue(text.hasPrefix("No Xeneon Edge is plugged in"))
            // Nothing is said of whether they answer: only that they are the Edge's.
            XCTAssertFalse(text.contains("answering"))
            XCTAssertTrue(text.contains("Touch, brightness, blanking and sleep need a Xeneon Edge."))
            XCTAssertTrue(text.contains("worked with the mouse"))
            XCTAssertTrue(text.contains("Panel ▸ Panel On in the menu puts it full screen on any display"))
            XCTAssertTrue(text.hasSuffix("click Edit at the end of its bar."))
        }
    }

    func testOnAnotherDisplayItSaysWhichAndWhatNeedsTheEdge() {
        let text = PanelRow.detail(edge: nil, displayAnswering: nil, place: .display("Studio Display (main display)"))
        XCTAssertTrue(text.hasPrefix("The panel is full screen on Studio Display (main display), worked with the mouse."))
        XCTAssertTrue(text.contains(PanelRow.needsEdge))
        XCTAssertFalse(text.contains("answering"))
        XCTAssertFalse(text.contains("connected too"))
        XCTAssertTrue(text.hasSuffix("click Edit at the end of its bar."))
        // With an Edge attached as well it says how to put the panel on it.
        let both = PanelRow.detail(edge: "2560 × 720", displayAnswering: true, place: .display("BenQ PD2705UA"))
        XCTAssertTrue(both.contains("A Xeneon Edge is connected too: Automatic under Panel ▸ Panel On in the menu puts the panel on it."))
        XCTAssertFalse(both.contains("Xeneon Edge found"))
    }

    func testInAChosenWindowItDoesNotSayAnEdgeIsMissing() {
        for edge in ["2560 × 720", nil] as [String?] {
            let text = PanelRow.detail(edge: edge, displayAnswering: nil, place: .window(chosen: true))
            XCTAssertTrue(text.hasPrefix("The panel is in a window, as chosen under Panel ▸ Panel On in the menu."))
            XCTAssertFalse(text.contains("No Xeneon Edge"))
            XCTAssertTrue(text.contains("dragged to any display and resized"))
        }
    }

    func testAWindowBesideAnAttachedEdgeDoesNotClaimThePanelIsOnIt() {
        let text = PanelRow.detail(edge: "2560 × 720", displayAnswering: true, place: .window(chosen: false))
        XCTAssertFalse(text.contains("The panel is on it now"))
        XCTAssertTrue(text.hasPrefix("A Xeneon Edge is connected, but this copy of Wingmirror was started to keep the panel in a window"))
    }

    func testOnTheEdgeTheRowIsAsItWas() {
        XCTAssertEqual(PanelRow.detail(edge: "2560 × 720", displayAnswering: true, place: .edge), PanelRow.detail(edge: "2560 × 720", displayAnswering: true))
    }
}

final class TouchRowTests: XCTestCase {
    func testTouchNeedsTheVisibleEdgeBeforeAskingForPermission() {
        let cases: [(PanelRow.Place, Bool, Bool, Bool, TouchRow.Pause, String)] = [
            (.window(chosen: true), false, true, true, .otherDisplay, "Automatic"),
            (.display("Studio Display"), false, true, true, .otherDisplay, "Automatic"),
            (.window(chosen: false), true, true, true, .windowOnly, "normally"),
            (.edge, false, false, true, .hidden, "Show Panel"),
            (.edge, false, true, false, .disabled, "Turn Touch On")
        ]
        for (place, windowOnly, visible, enabled, expected, remedy) in cases {
            let pause = TouchRow.pause(place: place, windowOnly: windowOnly, visible: visible, enabled: enabled, waiting: false)
            XCTAssertEqual(pause, expected)
            for allowed in [false, true] {
                let row = TouchRow.row(working: false, allowed: allowed, edgeAttached: true, pause: pause)
                XCTAssertNil(row.button)
                XCTAssertEqual(row.step, .note)
                XCTAssertTrue(row.detail.contains(remedy))
            }
        }
    }

    func testWaitingForTheControllerWithPermissionDoesNotSuggestRestarting() {
        let waiting = TouchRow.pause(place: .edge, windowOnly: false, visible: true, enabled: true, waiting: true)
        XCTAssertEqual(waiting, .waiting)
        let row = TouchRow.row(working: false, allowed: true, edgeAttached: true, pause: waiting)
        XCTAssertNil(row.button)
        XCTAssertTrue(row.detail.contains("USB"))
        XCTAssertEqual(TouchRow.row(working: false, allowed: false, edgeAttached: true, pause: waiting).button, .allow)
        XCTAssertNil(TouchRow.pause(place: .edge, windowOnly: false, visible: true, enabled: true, waiting: false))
    }

    func testWithoutAnEdgeThereIsNothingToAllowAndNothingToDo() {
        let row = TouchRow.row(working: false, allowed: false, edgeAttached: false)
        XCTAssertEqual(row.step, .note)
        XCTAssertNil(row.button)
        XCTAssertEqual(row.detail, "Touch needs a Xeneon Edge. Without one the panel is worked with the mouse, and there is nothing to allow.")
        let allowed = TouchRow.row(working: false, allowed: true, edgeAttached: false)
        XCTAssertEqual(allowed.step, .note)
        XCTAssertNil(allowed.button)
        XCTAssertTrue(allowed.detail.hasSuffix("Input Monitoring is already allowed, for when one is connected."))
    }

    func testWithAnEdgeItIsAsItWas() {
        XCTAssertEqual(TouchRow.row(working: true, allowed: true, edgeAttached: true).step, .done)
        XCTAssertEqual(TouchRow.row(working: false, allowed: true, edgeAttached: true).button, .reopen)
        let ask = TouchRow.row(working: false, allowed: false, edgeAttached: true)
        XCTAssertEqual(ask.step, .toDo)
        XCTAssertEqual(ask.button, .allow)
        XCTAssertTrue(ask.detail.hasPrefix("macOS asks for Input Monitoring"))
    }
}

@MainActor final class SetupWindowTests: XCTestCase {
    private func model(_ fill: (SetupModel) -> Void) -> SetupModel {
        let model = SetupModel()
        model.edge = "2560 × 720"
        model.displayAnswering = true
        model.claudeConnected = true
        model.codexPresent = true
        model.codexConnected = true
        model.copilotPresent = true
        model.copilotConnected = true
        model.cursorPresent = true
        model.cursorConnected = true
        model.touchAllowed = true
        model.touchWorking = true
        model.loginAvailable = true
        fill(model)
        return model
    }

    private func draw(_ model: SetupModel) -> NSBitmapImageRep? {
        let view = NSHostingView(rootView: SetupView(model: model))
        view.appearance = NSAppearance(named: .darkAqua)
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let holder = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        holder.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    /// Every row at once, with the longest wording each can have, still lays out at the window's width.
    func testTheWindowLaysOutWithEveryRowAtItsLongest() throws {
        let full = model {
            $0.copilotAsks = true
            $0.cursorAsks = true
            $0.trial = .lapsed
            $0.displayAnswering = false
            $0.problem = "Codex was not fully connected. The hooks were not added: the file could not be read."
        }
        let view = NSHostingView(rootView: SetupView(model: full))
        XCTAssertEqual(view.fittingSize.width, Setup.size.width)
        XCTAssertGreaterThan(view.fittingSize.height, Setup.size.height)
    }

    /// The window is at its tallest on the first run: every agent found, none connected, touch not yet allowed.
    private func firstRun(_ fill: (SetupModel) -> Void = { _ in }) -> SetupModel {
        model {
            $0.claudeConnected = false
            $0.codexConnected = false
            $0.copilotConnected = false
            $0.cursorConnected = false
            $0.touchAllowed = false
            $0.touchWorking = false
            fill($0)
        }
    }

    private func height(_ model: SetupModel) -> CGFloat { NSHostingView(rootView: SetupView(model: model)).fittingSize.height }

    /// The window cannot be resized, so on a screen too short for its steps the steps scroll
    /// and the window, with Done at its foot, stays on the screen.
    func testTheStepsScrollWhenTheScreenIsTooShortForThem() {
        let natural = height(firstRun())
        // A 13-inch laptop has about 870 points between the menu bar and the Dock.
        let screen: CGFloat = 870
        XCTAssertGreaterThan(natural, screen, "the first run no longer overflows a small screen; this test has nothing to show")
        let limited = height(firstRun { $0.stepsLimit = Setup.stepsLimit(screenHeight: screen) })
        XCTAssertLessThanOrEqual(limited, screen)
        XCTAssertGreaterThan(limited, 400)
        // A reason shown under the steps is allowed for too.
        let withReason = height(firstRun { $0.stepsLimit = Setup.stepsLimit(screenHeight: screen); $0.problem = "Claude Code was not connected, and nothing was changed: the settings file could not be read." })
        XCTAssertLessThanOrEqual(withReason, screen)
    }

    func testOnAScreenWithRoomTheWindowIsAsTallAsItsSteps() {
        let natural = height(firstRun())
        XCTAssertEqual(height(firstRun { $0.stepsLimit = Setup.stepsLimit(screenHeight: 1400) }), natural)
        // And a short window is not stretched to the limit.
        let few = model { $0.codexPresent = false; $0.copilotPresent = false; $0.cursorPresent = false }
        let fewLimited = model { $0.codexPresent = false; $0.copilotPresent = false; $0.cursorPresent = false; $0.stepsLimit = Setup.stepsLimit(screenHeight: 870) }
        XCTAssertEqual(height(few), height(fewLimited))
    }

    func testTheLimitNeverLeavesTheStepsNoRoomAtAll() {
        XCTAssertEqual(Setup.stepsLimit(screenHeight: 870), 620)
        XCTAssertEqual(Setup.stepsLimit(screenHeight: 300), 240)
    }

    /// The setup window in the states that cannot be reached without a person at the panel.
    func testDrawsTheWindowForLookingAt() throws {
        guard let folder = pictureFolder else { throw XCTSkip("set WINGMIRROR_TEST_PICTURES to a folder to have the pictures drawn") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, SetupModel)] = [
            ("setup-not-tried", model { _ in }),
            ("setup-first-run", firstRun()),
            ("setup-first-run-small-screen", firstRun { $0.stepsLimit = Setup.stepsLimit(screenHeight: 870) }),
            ("setup-waiting", model { $0.trial = .waiting; $0.copilotAsks = true; $0.cursorAsks = true }),
            ("setup-answered", model { $0.trial = .answered("Yes"); $0.displayAnswering = false; $0.latestEvents = ["codex": Date()] }),
            ("setup-lapsed", model { $0.trial = .lapsed; $0.edge = nil; $0.touchWorking = false }),
            ("setup-failed", model { $0.trial = SetupTrial.outcome(status: nil, reply: nil); $0.copilotPresent = false; $0.cursorPresent = false; $0.codexPresent = false }),
        ]
        for (name, model) in states {
            let bitmap = try XCTUnwrap(draw(model))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name).png"))
        }
    }
}
