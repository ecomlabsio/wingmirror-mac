import Foundation

/// The DDC/CI link as the driver uses it: one code read or written at a time.
protocol DDCLink {
    /// Current and maximum value of one code, or nil if the panel did not give a valid answer.
    func get(_ code: DDC.Code) -> (current: Int, maximum: Int)?
    func set(_ code: DDC.Code, _ value: Int) -> Bool
}

extension DDC: DDCLink {}

/// Everything `EdgeDisplay` reaches outside itself: the two routes to the panel, and time. The
/// driver is handed one of these when it is made, so the tests can give it a panel that exists
/// only in memory and a clock that does not make them wait.
struct EdgeHardware: Sendable {
    /// The Edge's DDC link, or nil when it is not on DisplayPort.
    var connect: @Sendable () -> DDCLink?
    /// Backlight and contrast over the USB channel, or nil if it did not answer.
    var usbRead: @Sendable () -> (backlight: Int, contrast: Int)?
    var usbSetBacklight: @Sendable (Int) -> Bool
    /// Holds the panel's queue for a number of seconds: the gap the panel needs between writes.
    var pause: @Sendable (TimeInterval) -> Void
    /// Runs a block on a queue after a number of seconds: the next look for a panel that is away.
    var after: @Sendable (DispatchQueue, TimeInterval, @escaping @Sendable () -> Void) -> Void

    /// The panel on the desk.
    static let real = EdgeHardware(
        connect: { DDC.connect() },
        usbRead: { CorsairChannel.read() },
        usbSetBacklight: { CorsairChannel.setBacklight($0) },
        pause: { Thread.sleep(forTimeInterval: $0) },
        after: { queue, delay, work in queue.asyncAfter(deadline: .now() + delay, execute: work) }
    )
}
