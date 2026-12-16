import Foundation
import IOKit
import IOKit.hid

/// The Edge's own USB control channel (0x1b1c:0x1d0d), used when DDC is not available, as on an
/// HDMI link. It carries the backlight, which is the same control as VCP 0x10.
///
/// Frame: `01 <command> 00 00 00 00 <payload>`; a reply echoes the command and carries its data
/// from offset 6. Only the two commands below are ever sent. Each call opens the device, makes
/// one exchange and closes it. Uses the calling thread's run loop: call from one queue.
enum CorsairChannel {
    private static let vendorID = 0x1B1C
    private static let productID = 0x1D0D

    private final class Box { var reply: [UInt8]? }

    private static func exchange(_ command: UInt8, _ payload: [UInt8] = []) -> [UInt8]? {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID] as CFDictionary)
        guard let device = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first,
              IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return nil }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

        let box = Box()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        defer { buffer.deallocate() }
        let mode = CFRunLoopMode.defaultMode.rawValue
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { context, _, _, _, _, report, length in
            Unmanaged<Box>.fromOpaque(context!).takeUnretainedValue().reply = Array(UnsafeBufferPointer(start: report, count: length))
            CFRunLoopStop(CFRunLoopGetCurrent())
        }, Unmanaged.passUnretained(box).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), mode)
        defer {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), mode)
        }

        var frame = [UInt8](repeating: 0, count: 64)
        frame[0] = 0x01
        frame[1] = command
        for (index, byte) in payload.enumerated() { frame[6 + index] = byte }
        // The first command after the panel is plugged in can go unanswered, so try twice.
        for _ in 0..<2 {
            box.reply = nil
            guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x01, frame, frame.count) == kIOReturnSuccess else { return nil }
            CFRunLoopRunInMode(.defaultMode, 0.5, false)
            if let reply = box.reply, reply.count >= 12, reply[1] == command { return reply }
        }
        return nil
    }

    /// Backlight and contrast as the panel reports them, or nil if the channel did not answer.
    static func read() -> (backlight: Int, contrast: Int)? {
        exchange(0x0E).flatMap(parameters)
    }

    /// The backlight and contrast in a reply to the parameters command, or nil if it is not one.
    static func parameters(in reply: [UInt8]) -> (backlight: Int, contrast: Int)? {
        guard reply.count >= 12, reply[1] == 0x0E else { return nil }
        return (Int(reply[7]), Int(reply[8]))
    }

    static func setBacklight(_ value: Int) -> Bool {
        exchange(0x0F, [0x02, 0x00, UInt8(max(0, min(100, value)))]) != nil
    }
}
