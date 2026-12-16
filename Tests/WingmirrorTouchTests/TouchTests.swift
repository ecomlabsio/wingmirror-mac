import XCTest
@testable import WingmirrorTouch

final class TouchDeviceTests: XCTestCase {
    /// Feed the same synchronous entry as the HID callback without opening a real controller.
    func testReportsAreReadOnTheMainActorAndNeverPastTheRegisteredBuffer() async {
        await MainActor.run {
            let touch = TouchDevice()
            var samples: [TouchSample] = []
            touch.onSample = { sample, _ in
                XCTAssertTrue(Thread.isMainThread)
                samples.append(sample)
            }
            var bytes = [UInt8](repeating: 0, count: 64)
            bytes[0] = 7
            bytes[1] = 1
            bytes.withUnsafeBufferPointer { report in
                for length in [7, -1, 65, 3] { touch.receive(report.baseAddress!, length: length) }
            }
            XCTAssertEqual(touch.reports, 4)
            XCTAssertEqual(touch.unread, 3)
            XCTAssertEqual(samples, [TouchSample(pressed: true, x: 0, y: 0)])
            touch.stop()
            touch.stop()
            XCTAssertEqual(touch.status, .off)
        }
    }
}

final class TouchSampleTests: XCTestCase {
    func testParsesAReport() throws {
        // From the capture: 07 01 ec 00 dc 03 00 is a touch at x 236, y 988.
        let sample = try XCTUnwrap(TouchSample(report: [0x07, 0x01, 0xEC, 0x00, 0xDC, 0x03, 0x00]))
        XCTAssertTrue(sample.pressed)
        XCTAssertEqual(sample.x, 236.0 / 16383.0, accuracy: 1e-9)
        XCTAssertEqual(sample.y, 988.0 / 9599.0, accuracy: 1e-9)
        let lifted = try XCTUnwrap(TouchSample(report: [0x07, 0x00, 0xEC, 0x00, 0xDC, 0x03, 0x00]))
        XCTAssertFalse(lifted.pressed)
    }

    func testEachAxisUsesItsOwnRange() throws {
        let corner = try XCTUnwrap(TouchSample(report: [0x07, 0x01, 0xFF, 0x3F, 0x7F, 0x25, 0x00]))
        XCTAssertEqual(corner.x, 1)
        XCTAssertEqual(corner.y, 1)
        let over = try XCTUnwrap(TouchSample(report: [0x07, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]))
        XCTAssertEqual(over.x, 1, "values past the range are held at the edge")
        XCTAssertEqual(over.y, 1)
    }

    func testRejectsOtherReports() {
        XCTAssertNil(TouchSample(report: [0x0D, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00]))
        XCTAssertNil(TouchSample(report: [0x07, 0x01, 0x00]))
        XCTAssertNil(TouchSample(report: []))
    }
}

final class TouchTrackerTests: XCTestCase {
    let size = CGSize(width: 2560, height: 720)

    func sample(_ pressed: Bool, _ x: Int, _ y: Int) -> TouchSample {
        TouchSample(report: [0x07, pressed ? 1 : 0, UInt8(x & 0xFF), UInt8(x >> 8), UInt8(y & 0xFF), UInt8(y >> 8), 0])!
    }

    func testMapsOntoTheViewWithTheVerticalAxisUpward() {
        let tracker = TouchTracker(size: size)
        XCTAssertEqual(tracker.point(sample(true, 0, 0)), CGPoint(x: 0, y: 720), "top left of the glass is the top of the view")
        XCTAssertEqual(tracker.point(sample(true, 16383, 9599)), CGPoint(x: 2560, y: 0))
        XCTAssertEqual(tracker.point(sample(true, 8192, 4800)), CGPoint(x: 1280, y: 360))
        let downward = TouchTracker(size: size, flipped: false)
        XCTAssertEqual(downward.point(sample(true, 0, 0)), CGPoint(x: 0, y: 0))
    }

    func testATapIsDownThenUpAtTheSamePlace() {
        var tracker = TouchTracker(size: size)
        let place = tracker.point(sample(true, 236, 988))
        XCTAssertEqual(tracker.feed(sample(true, 236, 988), at: 1.000), .down(place))
        // The controller repeats the same report every 8 ms while the finger rests.
        for step in 1...10 { XCTAssertNil(tracker.feed(sample(true, 236, 988), at: 1.0 + Double(step) * 0.008)) }
        XCTAssertEqual(tracker.feed(sample(false, 236, 988), at: 1.090), .up(place))
        XCTAssertNil(tracker.feed(sample(false, 236, 988), at: 1.098), "further released reports say nothing")
    }

    func testADragReportsMovesAndEndsWhereTheFingerWas() {
        var tracker = TouchTracker(size: size)
        XCTAssertEqual(tracker.feed(sample(true, 1000, 5000), at: 2.0), .down(tracker.point(sample(true, 1000, 5000))))
        XCTAssertEqual(tracker.feed(sample(true, 2000, 5000), at: 2.008), .move(tracker.point(sample(true, 2000, 5000))))
        XCTAssertNil(tracker.feed(sample(true, 2001, 5000), at: 2.016), "less than a point of movement is not a move")
        XCTAssertEqual(tracker.feed(sample(true, 9000, 5200), at: 2.024), .move(tracker.point(sample(true, 9000, 5200))))
        // The release report can carry a stale position; the touch ends where it last was.
        XCTAssertEqual(tracker.feed(sample(false, 0, 0), at: 2.032), .up(tracker.point(sample(true, 9000, 5200))))
    }

    func testContactBounceIsNotASecondTap() {
        var tracker = TouchTracker(size: size)
        _ = tracker.feed(sample(true, 500, 500), at: 3.000)
        _ = tracker.feed(sample(false, 500, 500), at: 3.050)
        XCTAssertNil(tracker.feed(sample(true, 500, 500), at: 3.060), "10 ms after lifting is bounce")
        XCTAssertNil(tracker.feed(sample(true, 500, 500), at: 3.200), "and stays ignored until the finger lifts")
        XCTAssertNil(tracker.feed(sample(false, 500, 500), at: 3.210))
        XCTAssertNotNil(tracker.feed(sample(true, 500, 500), at: 3.400), "a real second tap still works")
    }

    func testLosingTheDeviceMidTouchEndsTheTouchWithoutATap() {
        var tracker = TouchTracker(size: size)
        XCTAssertNil(tracker.cancel())
        _ = tracker.feed(sample(true, 4000, 4000), at: 4.0)
        XCTAssertEqual(tracker.cancel(), .cancel, "not an up where the finger was, which would press what is under it")
        XCTAssertNil(tracker.cancel())
        XCTAssertNil(tracker.feed(sample(false, 4000, 4000), at: 4.1), "the touch is over; a late release report says nothing")
        XCTAssertEqual(tracker.feed(sample(true, 4000, 4000), at: 4.3), .down(tracker.point(sample(true, 4000, 4000))), "and the next touch starts cleanly")
    }

    /// The reports captured from the panel: taps on the four corners and the centre, then one long drag.
    func testTheCapturedSession() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/touch-mouse-capture.txt")
        var tracker = TouchTracker(size: size)
        var downs: [CGPoint] = [], ups: [CGPoint] = [], moves = 0, reports = 0
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            guard let open = line.firstIndex(of: "["), let close = line.firstIndex(of: "]"),
                  let time = TimeInterval(line[..<open].split(separator: " ").first ?? "") else { continue }
            let bytes = line[line.index(after: open)..<close].split(separator: " ").compactMap { UInt8($0, radix: 16) }
            let sample = try XCTUnwrap(TouchSample(report: bytes), String(line))
            reports += 1
            switch tracker.feed(sample, at: time) {
            case .down(let point): downs.append(point)
            case .up(let point): ups.append(point)
            case .move: moves += 1
            case .cancel: XCTFail("nothing in the capture cancels a touch")
            case nil: break
            }
        }
        XCTAssertEqual(reports, 312)
        // Each corner and the centre were tapped several times; the shortest tap is two reports (15 ms)
        // and the closest two are 134 ms apart, so none is lost and none is taken for bounce.
        XCTAssertEqual(downs.count, 22)
        XCTAssertEqual(ups.count, 22)
        XCTAssertGreaterThan(moves, 10, "the drag produced movement")
        // Every touch landed inside the panel, and the corner taps reached all four quarters of it.
        for point in downs + ups {
            XCTAssertTrue((0...2560).contains(point.x) && (0...720).contains(point.y), "\(point)")
        }
        XCTAssertTrue(downs.contains { $0.x < 640 && $0.y > 540 }, "top left")
        XCTAssertTrue(downs.contains { $0.x > 1920 && $0.y > 540 }, "top right")
        XCTAssertTrue(downs.contains { $0.x < 640 && $0.y < 180 }, "bottom left")
        XCTAssertTrue(downs.contains { $0.x > 1920 && $0.y < 180 }, "bottom right")
    }
}
