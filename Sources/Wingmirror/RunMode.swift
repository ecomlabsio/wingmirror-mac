import Foundation

/// Decide what this process may use before constructing the bus, providers or display.
/// A test with a missing or mistyped port must never fall back to the owner's panel.
struct RunMode {
    static let livePort: UInt16 = 7317
    static let testPort: UInt16 = 7399
    struct Invalid: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    let port: UInt16
    let isLive: Bool
    let isSnapshot: Bool
    let ownsPanel: Bool
    let isAutomated: Bool

    static func configuredPort(_ value: String?) throws -> UInt16? {
        guard let value else { return nil }
        guard let port = UInt16(value), port > 0 else { throw Invalid("WINGMIRROR_PORT must be between 1 and 65535") }
        return port
    }

    init(options: AppOptions, headless: Bool, configuredPort: UInt16?, realDisplay: Bool) throws {
        let photos = [options.snapshot, options.setupSnapshot, options.shopifySnapshot].compactMap { $0 }.count
        isSnapshot = photos == 1
        isAutomated = headless || isSnapshot
        guard photos <= 1, !(headless && isSnapshot), !(options.preferWindow && isAutomated) else {
            throw Invalid("Choose one window, headless or snapshot mode per run")
        }
        if options.startAmbient && isAutomated {
            throw Invalid("--ambient requires an interactive panel")
        }
        if options.snapshot == nil, options.demo || options.evaluate != nil || options.tapApprove || options.gateCheck ||
            !options.injectTaps.isEmpty || !options.injectDrags.isEmpty || options.injectLost ||
            options.viewSize != nil || options.settle != nil || options.page != 0 {
            throw Invalid("Panel checks and injected touches require --snapshot")
        }
        port = configuredPort ?? (isAutomated ? Self.testPort : Self.livePort)
        isLive = port == Self.livePort
        guard !isAutomated || (!isLive && !realDisplay) else {
            throw Invalid("Headless and snapshot runs need a spare port and a simulated display. Use WINGMIRROR_PORT=7399 and unset WINGMIRROR_REAL_DISPLAY.")
        }
        ownsPanel = isLive || realDisplay
    }
}
