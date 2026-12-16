import CoreGraphics
import Foundation

/// One report from the Edge's touch controller in its absolute-mouse mode (report 0x07):
/// `07, buttons, X low, X high, Y low, Y high, wheel`. One contact; the button is down while touching.
public struct TouchSample: Equatable, Sendable {
    public var pressed: Bool
    /// 0 at the left edge to 1 at the right.
    public var x: Double
    /// 0 at the top edge to 1 at the bottom.
    public var y: Double

    /// The controller reports each axis against its own range, and the two ranges differ.
    public static let maxX = 16383.0
    public static let maxY = 9599.0

    public init(pressed: Bool, x: Double, y: Double) {
        self.pressed = pressed
        self.x = x
        self.y = y
    }

    /// Nil for anything that is not a complete report 0x07.
    public init?(report: [UInt8]) {
        guard report.count >= 6, report[0] == 0x07 else { return nil }
        pressed = report[1] & 0x01 != 0
        x = min(1, Double(Int(report[2]) | Int(report[3]) << 8) / TouchSample.maxX)
        y = min(1, Double(Int(report[4]) | Int(report[5]) << 8) / TouchSample.maxY)
    }
}

public enum TouchEvent: Equatable, Sendable {
    case down(CGPoint)
    case move(CGPoint)
    case up(CGPoint)
    /// The touch ended without the finger lifting. Never a tap.
    case cancel
}

/// Turns the controller's stream of reports (one every 8 ms while touching) into down, move and
/// up, in the coordinates of the view the panel is drawn in.
public struct TouchTracker {
    /// The size of the panel's view, in points.
    public var size: CGSize
    /// The view's vertical axis runs upward (AppKit) when true.
    public var flipped: Bool
    /// A new touch this soon after the last one ended is contact bounce, not a tap.
    public var bounce: TimeInterval = 0.04
    /// Movement smaller than this many points is not reported.
    public var slop: CGFloat = 1

    private var touching = false
    private var ignoring = false
    private var last = CGPoint.zero
    private var lastUp: TimeInterval = -.infinity

    /// A contact is being kept from the panel because it began too soon after the last one ended.
    /// For the diagnostics, which say so; nothing else reads it.
    public var suppressing: Bool { ignoring }

    public init(size: CGSize, flipped: Bool = true) {
        self.size = size
        self.flipped = flipped
    }

    public func point(_ sample: TouchSample) -> CGPoint {
        CGPoint(x: (sample.x * size.width).rounded(), y: ((flipped ? 1 - sample.y : sample.y) * size.height).rounded())
    }

    /// Feed one sample with the time it arrived; get back what, if anything, happened.
    public mutating func feed(_ sample: TouchSample, at time: TimeInterval) -> TouchEvent? {
        let location = point(sample)
        if sample.pressed {
            if ignoring { return nil }
            if !touching {
                if time - lastUp < bounce {
                    ignoring = true
                    return nil
                }
                touching = true
                last = location
                return .down(location)
            }
            if abs(location.x - last.x) >= slop || abs(location.y - last.y) >= slop {
                last = location
                return .move(location)
            }
            return nil
        }
        if ignoring {
            ignoring = false
            return nil
        }
        guard touching else { return nil }
        touching = false
        lastUp = time
        // The finger's last position while down, not wherever the release report says.
        return .up(last)
    }

    /// The device went away mid-touch: end the touch, but not as a lift. A finger resting on a
    /// button when the controller is lost has not pressed it.
    public mutating func cancel() -> TouchEvent? {
        ignoring = false
        guard touching else { return nil }
        touching = false
        return .cancel
    }
}
