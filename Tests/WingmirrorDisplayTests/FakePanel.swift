import Foundation
@testable import WingmirrorDisplay

/// The files captured from the real panel (Tests/fixtures).
enum Fixtures {
    static func text(_ name: String) throws -> String {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures")
        return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    /// ddc-vcp-values.txt: each code with the current and maximum value the panel gave for it.
    static func values() throws -> [UInt8: (current: Int, maximum: Int)] {
        var values: [UInt8: (current: Int, maximum: Int)] = [:]
        for line in try text("ddc-vcp-values.txt").split(separator: "\n") where line.hasPrefix("0x") {
            // 0x10: 95 / 100
            let parts = line.split(whereSeparator: { ":/ ".contains($0) })
            guard parts.count >= 3, let code = UInt8(parts[0].dropFirst(2), radix: 16), let current = Int(parts[1]), let maximum = Int(parts[2]) else { continue }
            values[code] = (current, maximum)
        }
        return values
    }

    /// ddc-capabilities.txt: the codes in the panel's `vcp(...)` list, each with the values it
    /// lists for that code, if any. A code and a value can be the same two digits (0x60 lists 10
    /// and 12), so the nesting is followed rather than every number taken as a code.
    static func capabilities() throws -> [UInt8: [Int]] {
        let text = try text("ddc-capabilities.txt")
        guard let start = text.range(of: "vcp(") else { return [:] }
        var codes: [UInt8: [Int]] = [:]
        var depth = 1
        var last: UInt8?
        var token = ""
        func take() {
            defer { token = "" }
            guard let number = UInt8(token, radix: 16) else { return }
            if depth == 1 {
                last = number
                codes[number] = []
            } else if let last {
                codes[last, default: []].append(Int(number))
            }
        }
        for character in text[start.upperBound...] {
            switch character {
            case "(": take(); depth += 1
            case ")": take(); depth -= 1
            case " ": take()
            default: token.append(character)
            }
            if depth == 0 { break }
        }
        return codes
    }

    /// corsair-hid-exchanges.txt: the reply to one command, as bytes.
    static func usbReply(to exchange: String) throws -> [UInt8] {
        let lines = try text("corsair-hid-exchanges.txt").components(separatedBy: "\n")
        guard let heading = lines.firstIndex(of: "## corsair \(exchange)"),
              let reply = lines[heading...].dropFirst().prefix(while: { !$0.hasPrefix("##") }).first(where: { $0.hasPrefix("RX ") }) else { return [] }
        return reply.dropFirst(3).split(separator: " ").compactMap { UInt8($0, radix: 16) }
    }
}

/// An Edge that exists only in memory. It answers DDC reads from a table of codes, takes writes
/// into the same table, has the USB channel beside it, and keeps one list of everything that was
/// asked of it, in order. Time does not pass: pauses are noted, and a look scheduled for later
/// waits until a test runs it.
final class FakePanel: @unchecked Sendable {
    enum Event: Equatable, CustomStringConvertible {
        /// A DDC write that was attempted, whether or not the panel took it.
        case write(code: UInt8, value: Int, taken: Bool)
        case usbBacklight(Int, taken: Bool)
        case pause(TimeInterval)

        var description: String {
            switch self {
            case .write(let code, let value, let taken): return String(format: "%02X=%d", code, value) + (taken ? "" : " refused")
            case .usbBacklight(let value, let taken): return "usb=\(value)" + (taken ? "" : " refused")
            case .pause(let seconds): return "pause \(seconds)"
            }
        }
    }

    private struct Link: DDCLink {
        let panel: FakePanel
        let plug: Int

        func get(_ code: DDC.Code) -> (current: Int, maximum: Int)? { panel.get(code.rawValue, plug: plug) }
        func set(_ code: DDC.Code, _ value: Int) -> Bool { panel.set(code.rawValue, value, plug: plug) }
    }

    private let lock = NSLock()
    private var values: [UInt8: (current: Int, maximum: Int)]
    private var usb: (backlight: Int, contrast: Int)?
    private var onDisplayPort = true
    private var onUSB = true
    private var refused: Set<UInt8> = []
    private var usbRefuses = false
    private var missedReads = 0
    private var plug = 0
    private var events: [Event] = []
    private var connects = 0
    private var later: [(queue: DispatchQueue, delay: TimeInterval, work: @Sendable () -> Void)] = []
    private var watcher: ((UInt8, Int) -> Void)?

    /// Starts as the real panel was found: the values and the USB reply from the fixtures.
    init() throws {
        values = try Fixtures.values()
        usb = CorsairChannel.parameters(in: try Fixtures.usbReply(to: "params"))
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    var hardware: EdgeHardware {
        EdgeHardware(
            connect: { [unowned self] in self.connect() },
            usbRead: { [unowned self] in self.locked { self.onUSB ? self.usb : nil } },
            usbSetBacklight: { [unowned self] in self.setOverUSB($0) },
            pause: { [unowned self] seconds in self.locked { self.events.append(.pause(seconds)) } },
            after: { [unowned self] queue, delay, work in self.locked { self.later.append((queue, delay, work)) } }
        )
    }

    // MARK: what the driver reaches

    private func connect() -> DDCLink? {
        locked {
            connects += 1
            return onDisplayPort ? Link(panel: self, plug: plug) : nil
        }
    }

    private func get(_ code: UInt8, plug: Int) -> (current: Int, maximum: Int)? {
        locked {
            guard onDisplayPort, plug == self.plug else { return nil }
            if missedReads > 0 {
                missedReads -= 1
                return nil
            }
            return values[code]
        }
    }

    private func set(_ code: UInt8, _ value: Int, plug: Int) -> Bool {
        lock.lock()
        // A link from before the cable was pulled goes nowhere, so the panel never sees the write.
        guard onDisplayPort, plug == self.plug else {
            lock.unlock()
            return false
        }
        let taken = !refused.contains(code)
        events.append(.write(code: code, value: value, taken: taken))
        if taken, let known = values[code] { values[code] = (value, known.maximum) }
        let watcher = watcher
        lock.unlock()
        if taken { watcher?(code, value) }
        return taken
    }

    private func setOverUSB(_ value: Int) -> Bool {
        locked {
            guard onUSB, let now = usb else { return false }
            let taken = !usbRefuses
            events.append(.usbBacklight(value, taken: taken))
            if taken { usb = (value, now.contrast) }
            return taken
        }
    }

    // MARK: what a test arranges

    /// The link the panel is on: DisplayPort carries DDC, and the USB channel is separate.
    func attach(displayPort: Bool, usb: Bool) {
        locked {
            onDisplayPort = displayPort
            onUSB = usb
        }
    }

    /// Pulled out and put back: links made before this stop working.
    func replug() {
        locked { plug += 1 }
    }

    /// DDC writes of these codes fail until told otherwise.
    func refuse(_ codes: Set<UInt8>, usb: Bool = false) {
        locked {
            refused = codes
            usbRefuses = usb
        }
    }

    /// The next reads go unanswered, as they can while the panel is waking.
    func miss(reads: Int) {
        locked { missedReads = reads }
    }

    func report(_ code: UInt8, current: Int, maximum: Int) {
        locked { values[code] = (current, maximum) }
    }

    /// Called on the driver's queue as each DDC write lands.
    func onWrite(_ body: @escaping (UInt8, Int) -> Void) {
        locked { watcher = body }
    }

    // MARK: what a test checks

    var log: [Event] { locked { events } }

    /// Every write that was attempted, DDC and USB, in order, without the pauses.
    var writes: [String] {
        log.filter { if case .pause = $0 { return false } else { return true } }.map(\.description)
    }

    /// The raw code of every DDC write that was attempted.
    var codesWritten: [UInt8] {
        log.compactMap { if case .write(let code, _, _) = $0 { return code } else { return nil } }
    }

    var pauses: [TimeInterval] {
        log.compactMap { if case .pause(let seconds) = $0 { return seconds } else { return nil } }
    }

    func current(_ code: UInt8) -> Int? { locked { values[code]?.current } }

    var connectCount: Int { locked { connects } }

    /// The waits of every look that was put off, in the order they were asked for.
    var delays: [TimeInterval] { locked { later.map(\.delay) } }

    func forget() {
        locked { events = [] }
    }

    /// Lets a put-off look happen now, on the queue it was meant for.
    func run(_ index: Int) {
        let entry = locked { later[index] }
        entry.queue.async(execute: entry.work)
    }
}
