// hid-probe: Phase 0 probe for the Xeneon Edge's two USB HID devices.
//
//   hid-probe info                 access state, interfaces, digitiser feature reports 0x0A and 0x21
//   hid-probe listen <seconds> [seize]   log raw input reports from all three touch interfaces plus pointer position;
//                                  with `seize`, open the mouse interface exclusively
//   hid-probe setmode <mode> [id]  write feature 0x21: Device Mode (0 mouse, 2 multi-touch) and Device Identifier
//   hid-probe corsair version      screen firmware string        (command 0x09)
//   hid-probe corsair params       brightness, backlight, contrast, r, g, b   (command 0x0E)
//   hid-probe corsair angle        screen angle                  (command 0x11)
//   hid-probe corsair brightness <0-100>   set HID brightness    (command 0x0F 02 02 v)
//   hid-probe corsair backlight <0-100>    set backlight, same control as VCP 0x10   (command 0x0F 02 00 v)
//
// Build: swiftc -O tools/hid-probe.swift -o /tmp/hid-probe

import Foundation
import IOKit
import IOKit.hid
import CoreGraphics

let touchVID = 0x27c0, touchPID = 0x0859
let corsairVID = 0x1b1c, corsairPID = 0x1d0d

setvbuf(stdout, nil, _IOLBF, 0)

func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined(separator: " ") }
func hex(_ p: UnsafePointer<UInt8>, _ n: Int) -> String { hex(Array(UnsafeBufferPointer(start: p, count: n))) }
func ret(_ r: IOReturn) -> String { String(format: "0x%08x", UInt32(bitPattern: r)) }

let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

func findDevices(vid: Int, pid: Int) -> [IOHIDDevice] {
    let match: [String: Any] = [kIOHIDVendorIDKey: vid, kIOHIDProductIDKey: pid]
    IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
    guard let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
    return set.sorted { prop($0, kIOHIDPrimaryUsagePageKey) < prop($1, kIOHIDPrimaryUsagePageKey) }
}

func prop(_ d: IOHIDDevice, _ key: String) -> Int {
    (IOHIDDeviceGetProperty(d, key as CFString) as? Int) ?? -1
}

func label(_ d: IOHIDDevice) -> String {
    switch (prop(d, kIOHIDPrimaryUsagePageKey), prop(d, kIOHIDPrimaryUsageKey)) {
    case (0x0D, 0x04): return "digitiser"
    case (0x01, 0x02): return "mouse"
    case (0xFF0A, _): return "vendor"
    case (0xFF1B, _): return "corsair"
    case let (p, u): return String(format: "%04x/%02x", p, u)
    }
}

func accessState() -> String {
    switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
    case kIOHIDAccessTypeGranted: return "granted"
    case kIOHIDAccessTypeDenied: return "denied"
    default: return "unknown (not yet asked)"
    }
}

func open(_ d: IOHIDDevice) -> Bool {
    let r = IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeNone))
    if r != kIOReturnSuccess {
        print("open \(label(d)) failed: \(ret(r))  (Input Monitoring: \(accessState()))")
        return false
    }
    return true
}

// `size` is the report length including the ID byte. The controller answers an
// over-long request with stale bytes, so ask for exactly what the descriptor declares.
func getFeature(_ d: IOHIDDevice, _ id: Int, size: Int) -> [UInt8]? {
    var buf = [UInt8](repeating: 0, count: size)
    var len = CFIndex(buf.count)
    let r = IOHIDDeviceGetReport(d, kIOHIDReportTypeFeature, CFIndex(id), &buf, &len)
    if r != kIOReturnSuccess { print(String(format: "get feature 0x%02x failed: ", id) + ret(r)); return nil }
    return Array(buf.prefix(len))
}

// MARK: info

func info() {
    print("Input Monitoring access: \(accessState())")
    for (name, vid, pid) in [("touch", touchVID, touchPID), ("corsair", corsairVID, corsairPID)] {
        let devs = findDevices(vid: vid, pid: pid)
        print(String(format: "%@ %04x:%04x  interfaces found: %d", name, vid, pid, devs.count))
        for d in devs {
            print(String(format: "  %@  usage %04x/%02x  in %d  out %d  feature %d", label(d),
                         prop(d, kIOHIDPrimaryUsagePageKey), prop(d, kIOHIDPrimaryUsageKey),
                         prop(d, kIOHIDMaxInputReportSizeKey), prop(d, kIOHIDMaxOutputReportSizeKey),
                         prop(d, kIOHIDMaxFeatureReportSizeKey)))
        }
    }
    guard let dig = findDevices(vid: touchVID, pid: touchPID).first(where: { label($0) == "digitiser" }) else {
        print("digitiser interface not found"); return
    }
    guard open(dig) else { return }
    if let f = getFeature(dig, 0x0A, size: 2) { print("feature 0x0A (contact count maximum): \(hex(f))") }
    if let f = getFeature(dig, 0x21, size: 3) { print("feature 0x21 (device mode, device identifier): \(hex(f))") }
    IOHIDDeviceClose(dig, 0)
}

// MARK: setmode

// A GET of feature 0x21 on this controller does not return the report (it echoes
// the control request), so the current mode and identifier cannot be read back.
// The write is therefore built from scratch: [0x21, mode, identifier].
func setMode(_ mode: UInt8, identifier: UInt8) {
    guard let dig = findDevices(vid: touchVID, pid: touchPID).first(where: { label($0) == "digitiser" }), open(dig) else { return }
    if let before = getFeature(dig, 0x21, size: 3) { print("before: \(hex(before))") }
    let f: [UInt8] = [0x21, mode, identifier]
    let r = IOHIDDeviceSetReport(dig, kIOHIDReportTypeFeature, 0x21, f, f.count)
    print("set feature 0x21 <- \(hex(f)): \(ret(r))")
    usleep(100_000)
    if let after = getFeature(dig, 0x21, size: 3) { print("after:  \(hex(after))") }
    IOHIDDeviceClose(dig, 0)
}

// MARK: listen

struct Stats {
    var count = 0
    var maxContacts = 0
    var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
}
var stats: [String: Stats] = [:]
var labels: [String] = []
var buffers: [UnsafeMutablePointer<UInt8>] = []
var ptrMin = CGPoint(x: CGFloat.infinity, y: CGFloat.infinity), ptrMax = CGPoint(x: -CGFloat.infinity, y: -CGFloat.infinity)
var lastPtr = CGPoint(x: -1, y: -1)
var ptrMoves = 0
let t0 = Date()

func le16(_ p: UnsafePointer<UInt8>, _ o: Int) -> Int { Int(p[o]) | (Int(p[o + 1]) << 8) }

let onReport: IOHIDReportCallback = { ctx, _, _, _, reportID, report, length in
    let name = labels[Int(bitPattern: ctx)]
    var s = stats[name] ?? Stats()
    s.count += 1
    let t = String(format: "%7.3f", Date().timeIntervalSince(t0))
    let ptr = CGEvent(source: nil)?.location ?? .zero
    if ptr != lastPtr {
        ptrMoves += 1; lastPtr = ptr
        ptrMin.x = min(ptrMin.x, ptr.x); ptrMin.y = min(ptrMin.y, ptr.y)
        ptrMax.x = max(ptrMax.x, ptr.x); ptrMax.y = max(ptrMax.y, ptr.y)
    }
    var line = "\(t) \(name) [\(hex(report, length))]"
    if name == "digitiser", reportID == 0x0D, length >= 54 {
        var parts: [String] = []
        for slot in 0..<10 {
            let o = 1 + slot * 5
            let tip = report[o] & 1, cid = report[o] >> 4
            let x = le16(report, o + 1), y = le16(report, o + 3)
            if tip == 1 {
                parts.append("c\(cid)@\(x),\(y)")
                s.minX = min(s.minX, x); s.maxX = max(s.maxX, x); s.minY = min(s.minY, y); s.maxY = max(s.maxY, y)
            }
        }
        let scan = le16(report, 51), count = Int(report[53])
        s.maxContacts = max(s.maxContacts, count)
        line += " count=\(count) scan=\(scan) [\(parts.joined(separator: " "))]"
    } else if name == "mouse", reportID == 0x07, length >= 7 {
        let x = le16(report, 2), y = le16(report, 4)
        s.minX = min(s.minX, x); s.maxX = max(s.maxX, x); s.minY = min(s.minY, y); s.maxY = max(s.maxY, y)
        line += " buttons=\(report[1] & 7) x=\(x) y=\(y)"
    }
    line += String(format: "  pointer=(%.0f,%.0f)", ptr.x, ptr.y)
    print(line)
    stats[name] = s
}

func listen(_ seconds: Double, seize: Bool) {
    print("Input Monitoring access: \(accessState())")
    var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &n)
    for id in ids.prefix(Int(n)) {
        let b = CGDisplayBounds(id)
        print(String(format: "display %u  %dx%d px  bounds x=%.0f y=%.0f w=%.0f h=%.0f%@", id, CGDisplayPixelsWide(id), CGDisplayPixelsHigh(id),
                     b.origin.x, b.origin.y, b.width, b.height, CGDisplayPixelsWide(id) == 2560 && CGDisplayPixelsHigh(id) == 720 ? "   <- Edge" : ""))
    }
    let devs = findDevices(vid: touchVID, pid: touchPID)
    for d in devs {
        if seize, label(d) == "mouse" {
            // Take the interface away from the system so macOS stops posting its own pointer events.
            let r = IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
            print("seize mouse interface: \(ret(r))")
            if r != kIOReturnSuccess, !open(d) { continue }
        } else if !open(d) { continue }
        let size = max(prop(d, kIOHIDMaxInputReportSizeKey), 64)
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        buffers.append(buf)
        labels.append(label(d))
        IOHIDDeviceRegisterInputReportCallback(d, buf, size, onReport, UnsafeMutableRawPointer(bitPattern: labels.count - 1))
        IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        print("listening on \(label(d))")
    }
    lastPtr = CGEvent(source: nil)?.location ?? .zero
    print(String(format: "pointer at start: (%.0f,%.0f)", lastPtr.x, lastPtr.y))
    CFRunLoopRunInMode(.defaultMode, seconds, false)
    print("--- summary after \(Int(seconds)) s")
    for name in ["digitiser", "vendor", "mouse"] {
        let s = stats[name] ?? Stats()
        var line = "\(name): \(s.count) reports"
        if s.count > 0, s.minX != Int.max { line += "  x \(s.minX)..\(s.maxX)  y \(s.minY)..\(s.maxY)" }
        if name == "digitiser" { line += "  max simultaneous contacts \(s.maxContacts)" }
        print(line)
    }
    if ptrMoves > 0 {
        print(String(format: "pointer changed %d times while reports arrived, range x %.0f..%.0f  y %.0f..%.0f", ptrMoves, ptrMin.x, ptrMax.x, ptrMin.y, ptrMax.y))
    } else {
        print("pointer did not move while reports arrived")
    }
}

// MARK: corsair

var corsairReply: [UInt8]? = nil
let onCorsair: IOHIDReportCallback = { _, _, _, _, _, report, length in
    corsairReply = Array(UnsafeBufferPointer(start: report, count: length))
    CFRunLoopStop(CFRunLoopGetCurrent())
}

func corsairExchange(_ cmd: UInt8, _ payload: [UInt8] = []) -> [UInt8]? {
    guard let d = findDevices(vid: corsairVID, pid: corsairPID).first, open(d) else { return nil }
    defer { IOHIDDeviceClose(d, 0) }
    let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    IOHIDDeviceRegisterInputReportCallback(d, buf, 64, onCorsair, nil)
    IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    var tx = [UInt8](repeating: 0, count: 64)
    tx[0] = 0x01; tx[1] = cmd
    for (i, b) in payload.enumerated() { tx[6 + i] = b }
    print("TX \(hex(Array(tx.prefix(12)))) ...")
    let r = IOHIDDeviceSetReport(d, kIOHIDReportTypeOutput, 0x01, tx, tx.count)
    if r != kIOReturnSuccess { print("set report failed: \(ret(r))"); return nil }
    CFRunLoopRunInMode(.defaultMode, 1.0, false)
    IOHIDDeviceUnscheduleFromRunLoop(d, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    guard let rx = corsairReply else { print("no reply within 1 s"); return nil }
    print("RX \(hex(rx))")
    return rx
}

func corsair(_ args: [String]) {
    switch args.first {
    case "version":
        if let rx = corsairExchange(0x09) {
            let s = String(bytes: rx.dropFirst(6).prefix { $0 != 0 }, encoding: .ascii) ?? "?"
            print("screen version: \(s)")
        }
    case "params":
        if let rx = corsairExchange(0x0E), rx.count >= 12 {
            print("brightness \(rx[6])  backlight \(rx[7])  contrast \(rx[8])  red \(rx[9])  green \(rx[10])  blue \(rx[11])")
        }
    case "angle":
        _ = corsairExchange(0x11)
    case "brightness":
        guard args.count == 2, let v = UInt8(args[1]), v <= 100 else { print("brightness needs a value 0-100"); return }
        _ = corsairExchange(0x0F, [0x02, 0x02, v])
    case "backlight":
        guard args.count == 2, let v = UInt8(args[1]), v <= 100 else { print("backlight needs a value 0-100"); return }
        _ = corsairExchange(0x0F, [0x02, 0x00, v])
    default:
        print("corsair: version | params | angle | brightness <0-100> | backlight <0-100>")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "info": info()
case "listen": listen(Double(args.dropFirst().first ?? "30") ?? 30, seize: args.contains("seize"))
case "setmode":
    guard let m = args.dropFirst().first.flatMap({ UInt8($0) }), m <= 10 else { print("setmode needs a mode 0-10"); exit(2) }
    setMode(m, identifier: args.dropFirst(2).first.flatMap({ UInt8($0) }) ?? 0)
case "corsair": corsair(Array(args.dropFirst()))
default: print("usage: hid-probe info | listen <seconds> [seize] | setmode <mode> | corsair <version|params|angle|brightness v|backlight v>"); exit(2)
}
