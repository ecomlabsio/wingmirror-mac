import XCTest
@testable import Wingmirror

/// Setup and the menu have to say the same thing about where Copilot's and Cursor's requests
/// are answered, and that depends on one switch in the menu.
final class RiskyAskingTests: XCTestCase {
    func testAsConnectedRequestsAreAnsweredInTheAgentAndTheSwitchIsNamed() {
        let copilot = RiskyAsking.copilot(asks: false)
        XCTAssertEqual(copilot, "What they ask for is answered in Copilot, unless you tick Ask on the Panel Before Risky Commands under GitHub Copilot in the menu.")
        let cursor = RiskyAsking.cursor(asks: false)
        XCTAssertEqual(cursor, "What they ask for is answered in Cursor, unless you tick Ask on the Panel Before Risky Commands under Cursor in the menu.")
    }

    func testWithTheSwitchOnRiskyCommandsComeToThePanelAndTheRestDoNot() {
        let copilot = RiskyAsking.copilot(asks: true)
        XCTAssertTrue(copilot.contains("waits for Approve or Deny on the panel"))
        XCTAssertTrue(copilot.contains("everything else is answered in Copilot."))
        XCTAssertFalse(copilot.hasPrefix("What they ask for is answered in Copilot"))
        let cursor = RiskyAsking.cursor(asks: true)
        XCTAssertTrue(cursor.contains("comes to the panel first"))
        XCTAssertTrue(cursor.contains("everything else is answered in Cursor."))
    }

    /// Cursor takes an approval as no answer, so the panel's Approve must not be promised to run anything.
    func testCursorsApproveIsNotPromisedToRunTheCommand() {
        XCTAssertTrue(RiskyAsking.cursor(asks: true).contains("Deny refuses it and Approve leaves it to Cursor's own settings"))
    }

    func testTheSwitchIsCalledWhatTheMenuCallsIt() {
        XCTAssertEqual(RiskyAsking.menuLine, "Ask on the Panel Before Risky Commands")
        for text in [RiskyAsking.copilot(asks: true), RiskyAsking.copilot(asks: false), RiskyAsking.cursor(asks: true), RiskyAsking.cursor(asks: false)] {
            XCTAssertTrue(text.contains(RiskyAsking.menuLine))
        }
    }
}

/// How long a helper's request is held is one of the choices offered, and five minutes otherwise.
final class HelperHoldTests: XCTestCase {
    func testOnlyTheChoicesOfferedAreEverUsed() {
        XCTAssertEqual(HelperHold.seconds(0), 300, "nothing chosen yet")
        XCTAssertEqual(HelperHold.seconds(30), 30)
        XCTAssertEqual(HelperHold.seconds(120), 120)
        XCTAssertEqual(HelperHold.seconds(300), 300)
        XCTAssertEqual(HelperHold.seconds(900), 900)
        XCTAssertEqual(HelperHold.seconds(3600), 3600)
        XCTAssertEqual(HelperHold.seconds(86_400), 300, "a figure nobody offered")
        XCTAssertEqual(HelperHold.seconds(-5), 300)
        XCTAssertTrue(HelperHold.choices.contains { $0.seconds == HelperHold.usual }, "what it does out of the box is one of the choices")
    }
}
