// ddc-probe: Phase 0 DDC/CI probe for the Xeneon Edge over IOAVService (Apple Silicon).
//
//   ddc-probe list               external AV services and the EDID product name behind each
//   ddc-probe caps               VCP capabilities string of the Edge
//   ddc-probe get <code>         read one VCP code (hex), prints current and maximum
//   ddc-probe set <code> <val>   write one VCP code (hex code, decimal value)
//
// Every command except `list` talks only to the service whose EDID product name is
// XENEON EDGE. `set` refuses 0x60 (input source). With DDC_DEBUG set to anything, `caps`
// also prints each reply it reads, as bytes.
//
// Build: swiftc -O tools/ddc-probe.swift -o /tmp/ddc-probe

import Foundation
import IOKit

setvbuf(stdout, nil, _IOLBF, 0)

// IOAVService is private; resolve the symbols at run time so a missing one is reported, not a link failure.
typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
typealias I2CReadFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
typealias I2CWriteFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeRawPointer, UInt32) -> IOReturn
typealias EDIDFn = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn

func sym<T>(_ name: String, as: T.Type) -> T {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { print("missing symbol \(name)"); exit(1) }
    return unsafeBitCast(p, to: T.self)
}
let avCreate = sym("IOAVServiceCreateWithService", as: CreateFn.self)
let avRead = sym("IOAVServiceReadI2C", as: I2CReadFn.self)
let avWrite = sym("IOAVServiceWriteI2C", as: I2CWriteFn.self)
let avEDID = sym("IOAVServiceCopyEDID", as: EDIDFn.self)

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined(separator: " ") }
func ret(_ r: IOReturn) -> String { String(format: "0x%08x", UInt32(bitPattern: r)) }

struct AV { let service: CFTypeRef; let location: String; let name: String }

func edidName(_ edid: [UInt8]) -> String {
    guard edid.count >= 128 else { return "(no EDID)" }
    for o in stride(from: 54, to: 126, by: 18) where edid[o] == 0 && edid[o + 1] == 0 && edid[o + 3] == 0xFC {
        let raw = edid[(o + 5)..<(o + 18)].prefix { $0 != 0x0A }
        return String(bytes: raw, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "?"
    }
    return "(no name descriptor)"
}

func services() -> [AV] {
    var out: [AV] = []
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &it) == KERN_SUCCESS else { return [] }
    while case let s = IOIteratorNext(it), s != 0 {
        defer { IOObjectRelease(s) }
        let loc = (IORegistryEntryCreateCFProperty(s, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String) ?? "?"
        guard let av = avCreate(kCFAllocatorDefault, s)?.takeRetainedValue() else { continue }
        var data: Unmanaged<CFData>?
        var name = "(EDID unavailable)"
        if avEDID(av, &data) == kIOReturnSuccess, let d = data?.takeRetainedValue() as Data? { name = edidName([UInt8](d)) }
        out.append(AV(service: av, location: loc, name: name))
    }
    IOObjectRelease(it)
    return out
}

func edge() -> CFTypeRef {
    let hits = services().filter { $0.location == "External" && $0.name == "XENEON EDGE" }
    guard hits.count == 1 else { print("expected exactly one external service named XENEON EDGE, found \(hits.count)"); exit(1) }
    return hits[0].service
}

// DDC/CI: host 0x51, display 0x37 (0x6E on the wire). Checksum is the XOR of 0x6E, 0x51 and the payload.
func send(_ av: CFTypeRef, _ payload: [UInt8]) -> IOReturn {
    var p = payload
    p.append(p.reduce(UInt8(0x6E ^ 0x51)) { $0 ^ $1 })
    return avWrite(av, 0x37, 0x51, p, UInt32(p.count))
}

func read(_ av: CFTypeRef, _ n: Int) -> [UInt8]? {
    var buf = [UInt8](repeating: 0, count: n)
    let r = avRead(av, 0x37, 0x51, &buf, UInt32(n))
    if r != kIOReturnSuccess { print("read failed: \(ret(r))"); return nil }
    return buf
}

func getVCP(_ av: CFTypeRef, _ code: UInt8, verbose: Bool = true) -> (cur: Int, max: Int)? {
    for attempt in 1...3 {
        let w = send(av, [0x82, 0x01, code])
        if w != kIOReturnSuccess { if verbose { print("write failed: \(ret(w))") }; usleep(100_000); continue }
        usleep(50_000)
        guard let b = read(av, 12) else { usleep(100_000); continue }
        // 6e 88 02 <result> <code> <type> <maxH> <maxL> <curH> <curL> <chk>
        let chk = b[0..<10].reduce(UInt8(0x50)) { $0 ^ $1 }
        if b[1] == 0x88, b[2] == 0x02, b[4] == code, chk == b[10] {
            if verbose { print("RX \(hex(b))  (attempt \(attempt))") }
            if b[3] != 0 { if verbose { print("panel reports the code as unsupported") }; return nil }
            return (Int(b[8]) << 8 | Int(b[9]), Int(b[6]) << 8 | Int(b[7]))
        }
        if verbose { print("bad reply \(hex(b))  (attempt \(attempt))") }
        usleep(100_000)
    }
    return nil
}

let debug = ProcessInfo.processInfo.environment["DDC_DEBUG"] != nil

func capabilities(_ av: CFTypeRef) -> String? {
    var text: [UInt8] = []
    var offset = 0
    for _ in 0..<64 {
        var fragment: [UInt8]? = nil
        for _ in 1...3 {
            usleep(40_000)  // the panel drops a request that follows the previous reply too closely
            guard send(av, [0x83, 0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)]) == kIOReturnSuccess else { usleep(100_000); continue }
            usleep(60_000)
            // 6e <0x80|len> e3 <offH> <offL> <data...> <chk>
            guard let b = read(av, 40) else { usleep(100_000); continue }
            if debug { print("off \(offset): \(hex(b))") }
            let len = Int(b[1] & 0x7F)
            guard b[2] == 0xE3, len >= 3, len + 2 < b.count, Int(b[3]) << 8 | Int(b[4]) == offset else { usleep(100_000); continue }
            fragment = Array(b[5..<(2 + len)])
            break
        }
        guard let f = fragment else { print("capabilities read failed at offset \(offset)"); return nil }
        if f.isEmpty { break }
        text += f; offset += f.count
    }
    return String(bytes: text.filter { $0 != 0 }, encoding: .ascii)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "list":
    for s in services() { print("\(s.location)  \(s.name)") }
case "caps":
    if let c = capabilities(edge()) { print(c) }
case "get":
    guard args.count == 2, let code = UInt8(args[1].replacingOccurrences(of: "0x", with: ""), radix: 16) else { print("get <hex code>"); exit(2) }
    if let v = getVCP(edge(), code) { print(String(format: "VCP 0x%02X current %d max %d", code, v.cur, v.max)) }
case "set":
    guard args.count == 3, let code = UInt8(args[1].replacingOccurrences(of: "0x", with: ""), radix: 16), let val = UInt16(args[2]) else { print("set <hex code> <value>"); exit(2) }
    guard code != 0x60 else { print("refusing to write VCP 0x60 (input source)"); exit(2) }
    let r = send(edge(), [0x84, 0x03, code, UInt8(val >> 8), UInt8(val & 0xFF)])
    print(String(format: "set VCP 0x%02X = %d: ", code, val) + ret(r))
default:
    print("usage: ddc-probe list | caps | get <hex code> | set <hex code> <value>"); exit(2)
}
