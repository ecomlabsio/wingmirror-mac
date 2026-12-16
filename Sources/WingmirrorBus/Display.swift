import Foundation

public enum DisplayError: Error {
    /// The panel cannot be reached: unplugged, or on a link that carries neither DDC nor its USB channel.
    case unavailable(String)
    /// The previous brightness could not be saved. The panel is still in its previous state.
    case recoveryUnavailable
}

/// What the bus needs from the panel.
///
/// The bus calls these from a queue of its own, never from the one that answers requests, so an
/// implementation may take its time. It should still answer `read()` from memory where it can.
public protocol DisplayControlling: AnyObject {
    /// Current values plus the limits the panel reported.
    func read() throws -> DisplayState
    /// Applies already validated and clamped changes and returns the state they lead to.
    func apply(_ changes: DisplayChanges) throws -> DisplayState
    /// Puts the picture settings back to their defaults.
    func reset() throws -> DisplayState
    /// Called, on any thread, when the state changed without the bus asking: a write landed, the
    /// panel was plugged in or pulled out.
    var onChange: (() -> Void)? { get set }
}

public struct DisplayState: Equatable, Sendable {
    /// The backlight, 0 to `maxBrightness`. While the panel is blanked this is what it will come back to.
    public var brightness: Int
    public var contrast: Int
    /// "on"; "blank" (backlight off behind a black page, wakes on a touch); or "standby" (fully
    /// dark, but the panel's touch controller is off too, so only the app can wake it).
    public var power: String
    public var preset: Int
    public var sharpness: Int
    public var maxBrightness: Int
    public var maxContrast: Int
    public var maxSharpness: Int
    public var presets: [Int]

    public init(brightness: Int, contrast: Int, power: String, preset: Int, sharpness: Int,
                maxBrightness: Int, maxContrast: Int, maxSharpness: Int, presets: [Int]) {
        self.brightness = brightness
        self.contrast = contrast
        self.power = power
        self.preset = preset
        self.sharpness = sharpness
        self.maxBrightness = maxBrightness
        self.maxContrast = maxContrast
        self.maxSharpness = maxSharpness
        self.presets = presets
    }

    var json: [String: Any] {
        [
            "brightness": brightness,
            "contrast": contrast,
            "power": power,
            "preset": preset,
            "sharpness": sharpness,
            "max": ["brightness": maxBrightness, "contrast": maxContrast, "sharpness": maxSharpness],
            "presets": presets,
        ]
    }
}

public struct DisplayChanges: Equatable, Sendable {
    public var brightness: Int?
    public var contrast: Int?
    public var power: String?
    public var preset: Int?
    public var sharpness: Int?

    public init(brightness: Int? = nil, contrast: Int? = nil, power: String? = nil, preset: Int? = nil, sharpness: Int? = nil) {
        self.brightness = brightness
        self.contrast = contrast
        self.power = power
        self.preset = preset
        self.sharpness = sharpness
    }

    public var isEmpty: Bool { self == DisplayChanges() }
}

/// In-memory panel, for tests and for any run that must not touch the real one. Limits and the
/// preset list match the capabilities captured in Tests/fixtures/ddc-capabilities.txt.
public final class StubDisplay: DisplayControlling {
    public static let defaults = DisplayState(brightness: 95, contrast: 50, power: "on", preset: 11, sharpness: 4,
                                              maxBrightness: 100, maxContrast: 100, maxSharpness: 4, presets: [1, 2, 4, 5, 6, 8, 11])
    private let lock = NSLock()
    private var state = StubDisplay.defaults
    private var reason: String?
    /// Every change applied, in order. Lets tests see exactly what was written.
    public private(set) var applied: [DisplayChanges] = []
    public var onChange: (() -> Void)?

    /// Set to a reason to make every call fail the way an unreachable panel would.
    public var unavailableReason: String? {
        get { lock.lock(); defer { lock.unlock() }; return reason }
        set { lock.lock(); reason = newValue; lock.unlock() }
    }

    public init() {}

    private func check() throws {
        if let reason { throw DisplayError.unavailable(reason) }
    }

    public func read() throws -> DisplayState {
        lock.lock(); defer { lock.unlock() }
        try check()
        return state
    }

    public func apply(_ changes: DisplayChanges) throws -> DisplayState {
        lock.lock(); defer { lock.unlock() }
        try check()
        applied.append(changes)
        if let value = changes.brightness { state.brightness = value }
        if let value = changes.contrast { state.contrast = value }
        if let value = changes.power { state.power = value }
        if let value = changes.preset { state.preset = value }
        if let value = changes.sharpness { state.sharpness = value }
        return state
    }

    public func reset() throws -> DisplayState {
        lock.lock(); defer { lock.unlock() }
        try check()
        state = StubDisplay.defaults
        return state
    }

    public var history: [DisplayChanges] {
        lock.lock(); defer { lock.unlock() }
        return applied
    }
}
