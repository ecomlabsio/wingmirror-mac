import CoreGraphics
import Foundation

/// Follows each touch from the finger going down to its coming up and says, in one line when it
/// is over, what became of it. Used only while diagnostics are being recorded; nothing here
/// changes what a touch does.
///
/// Places are in the panel's own pixels, measured from its top left.
public struct TouchDiagnostics {
    public enum Ending: String {
        /// The finger came up.
        case lifted
        /// The controller went away with the finger still down.
        case lost
        /// The app let go of the controller with the finger still down.
        case cancelled
    }

    /// One touch, from down to up.
    public struct Summary: Equatable {
        public var id: String
        public var down: CGPoint
        public var up: CGPoint
        public var milliseconds: Int
        /// The furthest the finger got from where it went down, in pixels.
        public var travel: Int
        public var moves: Int
        public var ending: Ending
        /// Why the panel never heard of it, or nil when it was handed on.
        public var dropped: String?
        /// Milliseconds since the touch before it ended, or nil for the first.
        public var gap: Int?
        /// What about it looks like trouble.
        public var flags: [String]

        /// The line for the log, without its `diag touch` prefix.
        public var text: String {
            var parts = ["\(id) at \(Int(down.x)),\(Int(down.y)) to \(Int(up.x)),\(Int(up.y))", "\(milliseconds) ms",
                         "\(travel) px in \(moves) move\(moves == 1 ? "" : "s")", ending.rawValue,
                         dropped.map { "dropped (\($0))" } ?? "delivered",
                         gap.map { "\($0) ms after the last" } ?? "first"]
            if !flags.isEmpty { parts.append("flagged: " + flags.joined(separator: ", ")) }
            return parts.joined(separator: ", ")
        }
    }

    /// Shorter than this is hardly a touch at all.
    public static let short: TimeInterval = 0.030
    /// Longer than this is a hold, not a tap.
    public static let long: TimeInterval = 0.800
    /// A finger that got further than this from where it went down has dragged.
    public static let far: CGFloat = 12
    /// A touch this soon after the last is more likely the same finger than a second tap.
    public static let bounce: TimeInterval = 0.120
    /// A touch this soon after one that came to nothing, and this near it, is taken for a second try.
    public static let again: TimeInterval = 3
    public static let near: CGFloat = 60

    private struct Open {
        var id: String
        var down: CGPoint
        var last: CGPoint
        var began: TimeInterval
        var travel: CGFloat = 0
        var moves = 0
        var dropped: String?
        var gap: TimeInterval?
        var retryOf: String?
    }

    private var counter: Int
    private var open: Open?
    /// A contact the tracker is keeping to itself, taken for bounce.
    private var unheard: Open?
    private var lastEnded: TimeInterval?
    /// The last touch that came to nothing: which, where and when it ended.
    private var failed: (id: String, at: CGPoint, ended: TimeInterval)?

    public init(seed: Int = Int.random(in: 0..<4096)) {
        counter = seed
    }

    /// Whether a touch is being followed.
    public var touching: Bool { open != nil }

    private mutating func nextID() -> String {
        counter = (counter + 1) % 4096
        return String(format: "%03x", counter)
    }

    private func start(at point: CGPoint, time: TimeInterval, dropped: String?, id: String) -> Open {
        var touch = Open(id: id, down: point, last: point, began: time, dropped: dropped)
        touch.gap = lastEnded.map { time - $0 }
        if let failed, time - failed.ended < TouchDiagnostics.again, hypot(point.x - failed.at.x, point.y - failed.at.y) <= TouchDiagnostics.near {
            touch.retryOf = failed.id
        }
        return touch
    }

    /// A finger went down. Gives back the short name the touch is known by from here on.
    /// `dropped` says why the panel will not hear of it, when it will not.
    public mutating func began(at point: CGPoint, time: TimeInterval, dropped: String? = nil) -> String {
        let touch = start(at: point, time: time, dropped: dropped, id: nextID())
        open = touch
        return touch.id
    }

    public mutating func moved(to point: CGPoint) {
        guard var touch = open else { return }
        touch.moves += 1
        touch.last = point
        touch.travel = max(touch.travel, hypot(point.x - touch.down.x, point.y - touch.down.y))
        open = touch
    }

    /// The touch is over. `point` is where the finger came up, when it did.
    public mutating func ended(_ ending: Ending, at point: CGPoint? = nil, time: TimeInterval, dropped: String? = nil) -> Summary? {
        guard var touch = open else { return nil }
        open = nil
        if let point {
            touch.last = point
            touch.travel = max(touch.travel, hypot(point.x - touch.down.x, point.y - touch.down.y))
        }
        if touch.dropped == nil { touch.dropped = dropped }
        return close(touch, ending, time: time)
    }

    /// A report the tracker made nothing of. While no touch is being followed, a pressed one is
    /// a contact the tracker has taken for bounce and is keeping from the panel; it is followed
    /// here so that it is not lost without a word. Gives back its line when the finger lifts.
    public mutating func unreported(pressed: Bool, at point: CGPoint, time: TimeInterval) -> Summary? {
        guard open == nil else { return nil }
        if pressed {
            if var touch = unheard {
                touch.last = point
                touch.travel = max(touch.travel, hypot(point.x - touch.down.x, point.y - touch.down.y))
                unheard = touch
            } else {
                unheard = start(at: point, time: time, dropped: "taken for contact bounce", id: nextID())
            }
            return nil
        }
        guard let touch = unheard else { return nil }
        unheard = nil
        return close(touch, .lifted, time: time)
    }

    private mutating func close(_ touch: Open, _ ending: Ending, time: TimeInterval) -> Summary {
        let lasted = time - touch.began
        var flags: [String] = []
        if lasted < TouchDiagnostics.short { flags.append("short") }
        if lasted > TouchDiagnostics.long { flags.append("long") }
        if touch.travel > TouchDiagnostics.far { flags.append("travelled") }
        if ending == .lost { flags.append("lost") }
        if ending == .cancelled { flags.append("cancelled") }
        if let gap = touch.gap, gap < TouchDiagnostics.bounce { flags.append("bounce") }
        if touch.dropped != nil { flags.append("dropped") }
        if let earlier = touch.retryOf { flags.append("second try after \(earlier)") }
        lastEnded = time
        // What a second touch in the same place would be a second try at.
        failed = touch.dropped != nil || ending != .lifted ? (touch.id, touch.down, time) : nil
        return Summary(id: touch.id, down: touch.down, up: touch.last, milliseconds: Int((lasted * 1000).rounded()), travel: Int(touch.travel.rounded()),
                       moves: touch.moves, ending: ending, dropped: touch.dropped, gap: touch.gap.map { Int(($0 * 1000).rounded()) }, flags: flags)
    }
}
