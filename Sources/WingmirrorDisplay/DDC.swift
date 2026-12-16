import Foundation
import IOKit

/// DDC/CI to the Xeneon Edge over IOAVService.
///
/// IOAVService is a private macOS interface (the one m1ddc and similar tools use on Apple
/// Silicon), so a macOS update can break this file. Its symbols are looked up at run time; if
/// one is missing, or the Edge is not on a DisplayPort link, `connect()` returns nil and callers
/// report the display as unavailable.
///
/// Only ever talks to the service whose EDID product name is XENEON EDGE, and never writes VCP
/// 0x60 (input source). Not thread-safe: use from one queue.
final class DDC {
    enum Code: UInt8, CaseIterable {
        case backlight = 0x10
        case contrast = 0x12
        case preset = 0x14
        case sharpness = 0x87
        /// 1 is on; 4 is standby, which is the only state in which the panel is truly dark.
        case power = 0xD6
    }

    private typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias ReadFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias WriteFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeRawPointer, UInt32) -> IOReturn
    private typealias EDIDFn = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn

    private struct Symbols {
        let create: CreateFn
        let read: ReadFn
        let write: WriteFn
        let edid: EDIDFn
    }

    private static let symbols: Symbols? = {
        func find<T>(_ name: String, as: T.Type) -> T? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let create = find("IOAVServiceCreateWithService", as: CreateFn.self), let read = find("IOAVServiceReadI2C", as: ReadFn.self),
              let write = find("IOAVServiceWriteI2C", as: WriteFn.self), let edid = find("IOAVServiceCopyEDID", as: EDIDFn.self) else { return nil }
        return Symbols(create: create, read: read, write: write, edid: edid)
    }()

    private let service: CFTypeRef
    private let api: Symbols

    private init(service: CFTypeRef, api: Symbols) {
        self.service = service
        self.api = api
    }

    private static func productName(_ edid: [UInt8]) -> String? {
        guard edid.count >= 128 else { return nil }
        for offset in stride(from: 54, to: 126, by: 18) where edid[offset] == 0 && edid[offset + 1] == 0 && edid[offset + 3] == 0xFC {
            let raw = edid[(offset + 5)..<(offset + 18)].prefix { $0 != 0x0A }
            return String(bytes: raw, encoding: .ascii)?.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// The Edge's DDC channel, or nil if it is not attached over DisplayPort (or the interface is gone).
    static func connect() -> DDC? {
        guard let api = symbols else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var found: [CFTypeRef] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            guard location == "External", let candidate = api.create(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            var data: Unmanaged<CFData>?
            guard api.edid(candidate, &data) == kIOReturnSuccess, let edid = data?.takeRetainedValue() as Data?,
                  productName([UInt8](edid))?.uppercased() == "XENEON EDGE" else { continue }
            found.append(candidate)
        }
        // Two Edges would need telling apart; until then, refuse rather than guess.
        return found.count == 1 ? DDC(service: found[0], api: api) : nil
    }

    // Host address 0x51, display 0x37 (0x6E on the wire). The checksum is the XOR of 0x6E, 0x51 and the payload.
    private func send(_ payload: [UInt8]) -> Bool {
        var bytes = payload
        bytes.append(bytes.reduce(UInt8(0x6E ^ 0x51)) { $0 ^ $1 })
        return api.write(service, 0x37, 0x51, bytes, UInt32(bytes.count)) == kIOReturnSuccess
    }

    /// Current and maximum value of one code, or nil if the panel did not give a valid answer.
    func get(_ code: Code) -> (current: Int, maximum: Int)? {
        for _ in 0..<3 {
            guard send([0x82, 0x01, code.rawValue]) else { usleep(80_000); continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 12)
            guard api.read(service, 0x37, 0x51, &reply, 12) == kIOReturnSuccess else { usleep(80_000); continue }
            // 6e 88 02 <result> <code> <type> <max hi> <max lo> <current hi> <current lo> <checksum>
            let checksum = reply[0..<10].reduce(UInt8(0x50)) { $0 ^ $1 }
            if reply[1] == 0x88, reply[2] == 0x02, reply[3] == 0, reply[4] == code.rawValue, checksum == reply[10] {
                return (Int(reply[8]) << 8 | Int(reply[9]), Int(reply[6]) << 8 | Int(reply[7]))
            }
            usleep(80_000)
        }
        return nil
    }

    func set(_ code: Code, _ value: Int) -> Bool {
        let clamped = UInt16(max(0, min(Int(UInt16.max), value)))
        return send([0x84, 0x03, code.rawValue, UInt8(clamped >> 8), UInt8(clamped & 0xFF)])
    }
}
