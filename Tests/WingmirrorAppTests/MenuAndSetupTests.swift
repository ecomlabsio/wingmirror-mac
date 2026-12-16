import AppKit
import XCTest
@testable import Wingmirror

/// Where pictures for checking by eye are written, when a run asks for them with
/// WINGMIRROR_TEST_PICTURES=<folder>. Without it nothing is drawn to disk.
let pictureFolder = ProcessInfo.processInfo.environment["WINGMIRROR_TEST_PICTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) }

@MainActor final class MenuBarIconTests: XCTestCase {
    private func session(_ state: String, agent: String = "claude") -> [String: Any] { ["id": UUID().uuidString, "agent": agent, "state": state] }

    func testCountsSessionsWaitingForADecisionOrAnAnswer() {
        let state: [String: Any] = ["sessions": [session("running"), session("waiting_permission"), session("needs_input"), session("idle"), session("completed")]]
        XCTAssertEqual(Waiting.count(in: state), 2)
    }

    func testNothingWaitsWhenThereIsNoStateOrNoSessions() {
        XCTAssertEqual(Waiting.count(in: nil), 0)
        XCTAssertEqual(Waiting.count(in: [:]), 0)
        XCTAssertEqual(Waiting.count(in: ["sessions": [session("running")]]), 0)
        XCTAssertEqual(Waiting.count(in: ["sessions": "not a list"]), 0)
    }

    func testTheLineSaysHowMany() {
        XCTAssertEqual(Waiting.line(1), "1 session is waiting for you on the panel")
        XCTAssertEqual(Waiting.line(3), "3 sessions are waiting for you on the panel")
    }

    /// The image's coverage, 0 to 255, at a point given in points from its top left corner.
    private func coverage(_ image: NSImage) -> (Double, Double) -> Int {
        let scale = 4.0
        let wide = Int(image.size.width * scale), high = Int(image.size.height * scale)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: wide, height: high))
        NSGraphicsContext.restoreGraphicsState()
        return { x, y in
            let column = Int(x * scale), row = Int(y * scale)
            guard column >= 0, column < wide, row >= 0, row < high else { return 0 }
            return Int((bitmap.colorAt(x: column, y: row)?.alphaComponent ?? 0) * 255)
        }
    }

    func testBothMarksAreTemplatesOfOneHeight() {
        XCTAssertTrue(AppDelegate.menuBarMark.isTemplate)
        XCTAssertTrue(AppDelegate.menuBarMarkWaiting.isTemplate)
        XCTAssertEqual(AppDelegate.menuBarMark.size.height, AppDelegate.menuBarMarkWaiting.size.height)
        XCTAssertGreaterThan(AppDelegate.menuBarMarkWaiting.size.width, AppDelegate.menuBarMark.size.width)
    }

    func testTheMarkIsTheLetterInDotsAndTheBlockAfterIt() {
        let plain = coverage(AppDelegate.menuBarMark)
        let mark = AppDelegate.MenuBarMark.self
        // Every dot of the letter is there, and nowhere else in its five by five is anything.
        for row in 0..<5 {
            for column in 0..<5 {
                let x = Double(CGFloat(column) * mark.pitch + mark.dot / 2), y = Double(mark.top + CGFloat(row) * mark.pitch + mark.dot / 2)
                if mark.letter[row].contains(column) {
                    XCTAssertGreaterThan(plain(x, y), 200, "the dot in row \(row), column \(column)")
                } else {
                    XCTAssertEqual(plain(x, y), 0, "row \(row), column \(column)")
                }
            }
        }
        // The block is solid, and stands clear of the letter.
        XCTAssertGreaterThan(plain(Double(mark.block.midX), Double(mark.block.midY)), 200)
        XCTAssertEqual(plain(Double(mark.block.minX) - 1, Double(mark.block.midY)), 0)
    }

    func testTheWaitingMarkIsTheMarkWithADotStandingClearBesideIt() {
        let plain = coverage(AppDelegate.menuBarMark), dotted = coverage(AppDelegate.menuBarMarkWaiting)
        let mark = AppDelegate.MenuBarMark.self
        let centre = (x: Double(mark.waitingCentre.x), y: Double(mark.waitingCentre.y))
        // The dot is solid, level with the middle of the mark, and there is nothing there without it.
        XCTAssertGreaterThan(dotted(centre.x, centre.y), 200)
        XCTAssertEqual(plain(centre.x, centre.y), 0)
        // Between the block and the dot there is a gap.
        XCTAssertGreaterThan(dotted(Double(mark.block.maxX) - 0.5, centre.y), 200)
        XCTAssertEqual(dotted(Double(mark.block.maxX) + 1.5, centre.y), 0)
        // The mark itself is the same with the dot as without.
        for y in stride(from: 0.125, to: Double(mark.side), by: 0.25) {
            for x in stride(from: 0.125, to: Double(mark.width), by: 0.25) { XCTAssertEqual(plain(x, y), dotted(x, y), "at \(x),\(y)") }
        }
    }

    /// The two marks as macOS tints them, on a light menu bar and on a dark one, eight times size.
    func testDrawsTheMarksForLookingAt() throws {
        guard let folder = pictureFolder else { throw XCTSkip("set WINGMIRROR_TEST_PICTURES to a folder to have the pictures drawn") }
        let scale: CGFloat = 8, cell = NSSize(width: 34 * scale, height: 24 * scale)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width) * 2, pixelsHigh: Int(cell.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        for (row, dark) in [false, true].enumerated() {
            for (column, image) in [AppDelegate.menuBarMark, AppDelegate.menuBarMarkWaiting].enumerated() {
                let frame = NSRect(x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height, width: cell.width, height: cell.height)
                (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
                frame.fill()
                let tinted = NSImage(size: image.size, flipped: false) { rect in
                    image.draw(in: rect)
                    (dark ? NSColor.white : NSColor.black).set()
                    rect.fill(using: .sourceIn)
                    return true
                }
                tinted.draw(in: NSRect(x: frame.midX - 14 * scale, y: frame.midY - image.size.height / 2 * scale, width: image.size.width * scale, height: image.size.height * scale))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("menu-bar-marks.png"))
    }
}
