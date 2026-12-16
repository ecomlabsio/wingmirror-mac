import XCTest
@testable import WingmirrorTouch

final class TouchDiagnosticsTests: XCTestCase {
    let size = CGSize(width: 2560, height: 720)

    func sample(_ pressed: Bool, _ x: Int, _ y: Int) -> TouchSample {
        TouchSample(report: [0x07, pressed ? 1 : 0, UInt8(x & 0xFF), UInt8(x >> 8), UInt8(y & 0xFF), UInt8(y >> 8), 0])!
    }

    func testAnOrdinaryTapIsOneLineWithNothingFlagged() throws {
        var log = TouchDiagnostics(seed: 0x07e)
        XCTAssertEqual(log.began(at: CGPoint(x: 1204, y: 388), time: 10), "07f")
        log.moved(to: CGPoint(x: 1206, y: 390))
        let touch = try XCTUnwrap(log.ended(.lifted, at: CGPoint(x: 1206, y: 390), time: 10.084))
        XCTAssertEqual(touch.flags, [])
        XCTAssertEqual(touch.text, "07f at 1204,388 to 1206,390, 84 ms, 3 px in 1 move, lifted, delivered, first")
        XCTAssertFalse(log.touching)
    }

    func testFlagsWhatLooksLikeTrouble() throws {
        var log = TouchDiagnostics(seed: 0)
        _ = log.began(at: CGPoint(x: 100, y: 100), time: 1)
        XCTAssertEqual(try XCTUnwrap(log.ended(.lifted, at: CGPoint(x: 100, y: 100), time: 1.016)).flags, ["short"])

        // 80 ms later: too soon to be a second tap.
        _ = log.began(at: CGPoint(x: 100, y: 100), time: 1.096)
        let second = try XCTUnwrap(log.ended(.lifted, at: CGPoint(x: 100, y: 100), time: 1.2))
        XCTAssertEqual(second.flags, ["bounce"])
        XCTAssertEqual(second.gap, 80)

        _ = log.began(at: CGPoint(x: 100, y: 100), time: 5)
        log.moved(to: CGPoint(x: 140, y: 100))
        log.moved(to: CGPoint(x: 104, y: 100))
        let dragged = try XCTUnwrap(log.ended(.lifted, at: CGPoint(x: 104, y: 100), time: 6))
        XCTAssertEqual(dragged.flags, ["long", "travelled"])
        XCTAssertEqual(dragged.travel, 40, "the furthest it got, not where it ended")
        XCTAssertEqual(dragged.moves, 2)
    }

    func testALostTouchAndTheTryThatFollowsIt() throws {
        var log = TouchDiagnostics(seed: 0)
        _ = log.began(at: CGPoint(x: 2225, y: 431), time: 1)
        let lost = try XCTUnwrap(log.ended(.lost, time: 1.2))
        XCTAssertEqual(lost.flags, ["lost"])
        XCTAssertEqual(lost.up, CGPoint(x: 2225, y: 431), "it ended where it was last known to be")

        _ = log.began(at: CGPoint(x: 2230, y: 428), time: 2.5)
        let again = try XCTUnwrap(log.ended(.lifted, at: CGPoint(x: 2230, y: 428), time: 2.6))
        XCTAssertEqual(again.flags, ["second try after 001"])

        // A third in the same place is a try after one that worked, which is not a second try.
        _ = log.began(at: CGPoint(x: 2230, y: 428), time: 3.5)
        XCTAssertEqual(try XCTUnwrap(log.ended(.lifted, at: CGPoint(x: 2230, y: 428), time: 3.6)).flags, [])
    }

    func testATouchThePanelNeverHeardOfSaysWhy() throws {
        var log = TouchDiagnostics(seed: 0)
        _ = log.began(at: CGPoint(x: 10, y: 10), time: 1, dropped: "Mac locked")
        let touch = try XCTUnwrap(log.ended(.lifted, at: CGPoint(x: 10, y: 10), time: 1.1, dropped: "Mac locked"))
        XCTAssertEqual(touch.dropped, "Mac locked")
        XCTAssertEqual(touch.flags, ["dropped"])
        XCTAssertTrue(touch.text.contains("dropped (Mac locked)"))

        _ = log.began(at: CGPoint(x: 10, y: 10), time: 9)
        let cut = try XCTUnwrap(log.ended(.cancelled, time: 9.2, dropped: "cut short: touch off"))
        XCTAssertEqual(cut.flags, ["cancelled", "dropped"])
    }

    func testNothingIsSaidForAnEndWithNoBeginning() {
        var log = TouchDiagnostics(seed: 0)
        XCTAssertNil(log.ended(.lifted, at: .zero, time: 1))
        XCTAssertNil(log.unreported(pressed: false, at: .zero, time: 1))
    }

    /// The tracker keeps a contact that begins within 40 ms of the last lift to itself. Fed the
    /// same reports, the diagnostics say that it happened.
    func testAContactTheTrackerTakesForBounceIsStillRecorded() throws {
        var tracker = TouchTracker(size: size, flipped: false)
        var log = TouchDiagnostics(seed: 0)
        var lines: [TouchDiagnostics.Summary] = []
        func feed(_ sample: TouchSample, _ time: TimeInterval) {
            guard let event = tracker.feed(sample, at: time) else {
                if tracker.suppressing || !sample.pressed, let line = log.unreported(pressed: sample.pressed, at: tracker.point(sample), time: time) { lines.append(line) }
                return
            }
            switch event {
            case .down(let at): _ = log.began(at: at, time: time)
            case .move(let at): log.moved(to: at)
            case .up(let at): if let line = log.ended(.lifted, at: at, time: time) { lines.append(line) }
            case .cancel: if let line = log.ended(.lost, time: time) { lines.append(line) }
            }
        }
        feed(sample(true, 8000, 4800), 1.000)
        feed(sample(true, 8000, 4800), 1.008)
        feed(sample(false, 8000, 4800), 1.016)
        // Back down 16 ms later and held for 96 ms: a real press, as far as the finger knows.
        feed(sample(true, 8000, 4800), 1.032)
        feed(sample(true, 8000, 4800), 1.064)
        feed(sample(false, 8000, 4800), 1.128)
        // A release with nothing before it says nothing.
        feed(sample(false, 8000, 4800), 1.136)

        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].flags, ["short"])
        XCTAssertEqual(lines[1].dropped, "taken for contact bounce")
        XCTAssertEqual(lines[1].milliseconds, 96)
        XCTAssertEqual(lines[1].flags, ["bounce", "dropped"])
        XCTAssertEqual(lines[1].gap, 16)
    }

    func testNamesWrapRoundAndStayThreeCharacters() {
        var log = TouchDiagnostics(seed: 4094)
        XCTAssertEqual(log.began(at: .zero, time: 1), "fff")
        _ = log.ended(.lifted, at: .zero, time: 1.1)
        XCTAssertEqual(log.began(at: .zero, time: 2), "000")
    }
}
