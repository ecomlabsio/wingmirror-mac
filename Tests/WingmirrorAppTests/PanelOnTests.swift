import AppKit
import XCTest
import WingmirrorPanel
@testable import Wingmirror

/// What the menu says about where the panel is, and about what only the Edge can do.
final class PanelWordsTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 2560, height: 720)

    func testTheFirstLineSaysWhereThePanelIs() {
        XCTAssertEqual(PanelWords.place(.edge(screen: 0, frame: frame), edge: "2560 × 720", display: nil, choice: .automatic), "Xeneon Edge: connected (2560 × 720)")
        XCTAssertEqual(PanelWords.place(.window(screen: 0, frame: frame), edge: nil, display: nil, choice: .automatic), "Xeneon Edge: not connected, showing in a window")
        XCTAssertEqual(PanelWords.place(.display(screen: 1, frame: frame), edge: nil, display: "Studio Display (main display)", choice: .display(id: "main", name: "Studio Display")),
                       "Panel: full screen on Studio Display (main display)")
        XCTAssertEqual(PanelWords.place(nil, edge: nil, display: nil, choice: .automatic), "Panel: no display to show it on")
    }

    func testAChosenWindowIsNotPutDownToAMissingEdge() {
        XCTAssertEqual(PanelWords.place(.window(screen: 0, frame: frame), edge: nil, display: nil, choice: .window), "Panel: in a window")
        XCTAssertEqual(PanelWords.place(.window(screen: 0, frame: frame), edge: "2560 × 720", display: nil, choice: .window), "Panel: in a window (the Xeneon Edge is connected)")
    }

    func testOnAnotherDisplayTheLineDoesNotMentionTheEdge() {
        let line = PanelWords.place(.display(screen: 0, frame: frame), edge: "2560 × 720", display: "BenQ PD2705UA", choice: .display(id: "tall", name: "BenQ PD2705UA"))
        XCTAssertEqual(line, "Panel: full screen on BenQ PD2705UA")
    }

    func testWhatNeedsTheEdgeSaysSoAndIsNotCalledAFault() {
        XCTAssertEqual(PanelWords.touchOff(edgeAttached: false), "Touch: needs a Xeneon Edge")
        XCTAssertEqual(PanelWords.controlsUnavailable(edgeAttached: false), "Brightness, blanking and sleep need a Xeneon Edge")
        for line in [PanelWords.touchOff(edgeAttached: false), PanelWords.controlsUnavailable(edgeAttached: false)] {
            XCTAssertFalse(line.contains("not answering"))
            XCTAssertFalse(line.contains("Not available"))
        }
        // With an Edge attached the lines are the ones there were.
        XCTAssertEqual(PanelWords.touchOff(edgeAttached: true), "Touch: off (the panel is not on the Edge)")
        XCTAssertEqual(PanelWords.controlsUnavailable(edgeAttached: true), "Not available: the Edge is not answering")
    }

    func testTheChoicesAndTheLineForADisplayThatIsAway() {
        XCTAssertEqual(PanelWords.automatic, "Automatic (the Edge when attached, otherwise a window)")
        XCTAssertEqual(PanelWords.fullScreen(on: "Studio Display (main display)"), "Full Screen on Studio Display (main display)")
        XCTAssertEqual(PanelWords.window, "In a Window")
        XCTAssertEqual(PanelWords.missing("LG UltraFine"), "“LG UltraFine” is not attached, so the panel is placed as Automatic")
    }

    func testCoveringTheMainDisplayIsAskedAboutAndSaysHowToGetBack() {
        let question = Confirmation.coverMainDisplay(name: "Studio Display")
        XCTAssertEqual(question.title, "Put the panel over the whole of Studio Display?")
        XCTAssertEqual(question.proceed, "Use This Display")
        XCTAssertTrue(question.detail.contains("Studio Display is your main display."))
        XCTAssertTrue(question.detail.contains("click Wingmirror's icon in the menu bar"))
        XCTAssertTrue(question.detail.contains("Panel ▸ Panel On ▸ Automatic or In a Window, or Hide Panel"))
        XCTAssertTrue(question.detail.contains("need a Xeneon Edge"))
        // Nothing moves on a no.
        var moved = false
        XCTAssertFalse(question.run(ask: { _ in false }) { moved = true })
        XCTAssertFalse(moved)
        XCTAssertTrue(question.run(ask: { $0 == question }) { moved = true })
        XCTAssertTrue(moved)
    }
}

/// The window the panel is in when it covers no display. Made, measured and never shown.
@MainActor final class PanelWindowTests: XCTestCase {
    /// Intercept the ordering calls. No window should actually appear during this test.
    private final class TestWindow: NSWindow {
        var minimised = false
        var onScreen = false
        var steps: [String] = []
        override var isMiniaturized: Bool { minimised }
        override var isVisible: Bool { onScreen }
        override func deminiaturize(_ sender: Any?) {
            steps.append("restore")
            minimised = false
        }
        override func orderFrontRegardless() {
            steps.append("front")
            onScreen = true
        }
    }

    func testShowRestoresAMinimisedWindowBeforeBringingItForward() {
        let window = TestWindow(contentRect: .zero, styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
        XCTAssertFalse(PanelWindow.isShown(nil))
        XCTAssertFalse(PanelWindow.isShown(window))
        PanelWindow.bringForward(window)
        XCTAssertTrue(PanelWindow.isShown(window))
        XCTAssertEqual(window.steps, ["front"])
        window.minimised = true
        XCTAssertFalse(PanelWindow.isShown(window))
        PanelWindow.bringForward(window)
        XCTAssertEqual(window.steps, ["front", "restore", "front"])
        XCTAssertTrue(PanelWindow.isShown(window))
    }

    func testItCanBeResizedKeepsItsShapeAndHasALeastSize() {
        let window = AppDelegate.ordinaryWindow(frame: NSRect(x: 0, y: 0, width: 2560, height: 720), autosave: nil)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertTrue(window.styleMask.contains(.titled))
        XCTAssertEqual(window.contentAspectRatio, NSSize(width: 2560, height: 720))
        XCTAssertEqual(window.contentMinSize, NSSize(width: 1280, height: 360))
        XCTAssertEqual(window.level, .normal)
        XCTAssertTrue(window.isMovable)
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(window.frameAutosaveName.isEmpty)
    }

    func testWhereItWasLeftIsKeptAndPutBackInTheNextWindow() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first, "no display to place a window on")
        let name = "WingmirrorTests-\(UUID().uuidString)"
        addTeardownBlock { NSWindow.removeFrame(usingName: name) }
        let area = screen.visibleFrame
        let first = AppDelegate.ordinaryWindow(frame: NSRect(x: area.minX, y: area.minY, width: 1280, height: 360), autosave: name)
        XCTAssertEqual(first.frameAutosaveName, name)
        // Moved and made larger, as its owner would with the mouse, though it is never shown.
        let left = NSRect(x: area.minX + 40, y: area.minY + 30, width: 1400, height: first.frame.height - 360 + 1400 * 720 / 2560)
        first.setFrame(left, display: false)
        first.saveFrame(usingName: name)
        // The window is replaced, as it is when the panel is moved or the displays change.
        first.setFrameAutosaveName("")
        let second = AppDelegate.ordinaryWindow(frame: NSRect(x: area.minX, y: area.minY, width: 1280, height: 360), autosave: name)
        XCTAssertEqual(second.frameAutosaveName, name, "the next window could not take the name")
        // The size is put back as it was. Where it was is macOS's to put back, and for a window
        // that was never on a display it need not be the same display, so only that it is on one.
        XCTAssertEqual(second.frame.size, first.frame.size)
        XCTAssertTrue(NSScreen.screens.contains { $0.frame.intersects(second.frame) })
        XCTAssertFalse(second.isVisible)
        second.setFrameAutosaveName("")
    }

    func testOnADisplayTooSmallForTheLeastSizeItStillFits() {
        let window = AppDelegate.ordinaryWindow(frame: NSRect(x: 0, y: 0, width: 1024, height: 288), autosave: nil)
        XCTAssertEqual(window.contentMinSize, NSSize(width: 1024, height: 288))
    }
}
