import Foundation
import IOKit
import IOKit.hid

/// The Edge's touch controller, held exclusively.
///
/// Left to itself macOS treats the controller as an absolute mouse and clicks wherever it decides
/// the "mouse" points, which is whichever display has the pointer. Seizing the device stops the
/// system seeing it at all; its reports come here instead. Releasing it (or quitting) hands it back.
///
/// The manager is registered on the main run loop. Its C callbacks can enter the main actor
/// synchronously, preserving report order and the lifetime of each borrowed HID buffer.
@MainActor
public final class TouchDevice {
    nonisolated public static let vendorID = 0x27C0
    nonisolated public static let productID = 0x0859

    public enum Status: Equatable, Sendable {
        case off
        case waitingForDevice
        case active
        /// Input Monitoring has not been granted, or the open failed for another reason.
        case denied(String)
    }

    public private(set) var status: Status = .off { didSet { if status != oldValue { onStatus?(status) } } }
    public var onStatus: (@MainActor (Status) -> Void)?
    /// A parsed report and when it arrived (seconds, monotonic).
    public var onSample: (@MainActor (TouchSample, TimeInterval) -> Void)?
    /// The device was unplugged or released.
    public var onLost: (@MainActor () -> Void)?
    /// How many reports have arrived since the controller was opened, and how many of them
    /// were not a touch report that could be read. For the diagnostics' once-a-minute line.
    public private(set) var reports = 0
    public private(set) var unread = 0

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    /// A controller that would not open and is being tried again.
    private var refused: IOHIDDevice?
    /// Changes whenever a waiting retry should no longer run.
    private var retryGeneration = 0
    /// How long to wait before each further try at opening the controller.
    private static let retryDelays: [TimeInterval] = [1, 2, 4]
    private static let capacity = 64
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: TouchDevice.capacity)

    public init() {}

    #if compiler(>=6.2)
    isolated deinit {
        stop()
        buffer.deallocate()
    }
    #else
    // On older toolchains the main-thread app delegate owns the controller until quit.
    deinit {
        MainActor.assumeIsolated {
            stop()
            buffer.deallocate()
        }
    }
    #endif

    public static func accessGranted() -> Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// Asks macOS to show the Input Monitoring prompt if it has not been answered yet.
    public static func requestAccess() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    public func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // The controller has three interfaces; only the absolute-mouse one reports on macOS.
        let match: [String: Any] = [
            kIOHIDVendorIDKey: TouchDevice.vendorID, kIOHIDProductIDKey: TouchDevice.productID,
            kIOHIDPrimaryUsagePageKey: kHIDPage_GenericDesktop, kIOHIDPrimaryUsageKey: kHIDUsage_GD_Mouse,
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            MainActor.assumeIsolated {
                Unmanaged<TouchDevice>.fromOpaque(context!).takeUnretainedValue().attach(device)
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            MainActor.assumeIsolated {
                Unmanaged<TouchDevice>.fromOpaque(context!).takeUnretainedValue().detach(device)
            }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.manager = manager
        status = .waitingForDevice
    }

    public func stop() {
        retryGeneration += 1
        refused = nil
        if let device {
            release(device)
        }
        if let manager {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            self.manager = nil
        }
        status = .off
    }

    private func attach(_ candidate: IOHIDDevice, attempt: Int = 0) {
        guard device == nil, manager != nil else { return }
        let result = IOHIDDeviceOpen(candidate, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else {
            let allowed = TouchDevice.accessGranted()
            status = .denied(allowed ? String(format: "could not open the touch controller (0x%08x)", UInt32(bitPattern: result))
                                     : "Input Monitoring is not allowed for this app")
            // A refusal with the permission in place is usually passing (the controller is still
            // settling, or something else holds it for a moment), so it is tried a few more times.
            // Without the permission another try cannot do better; `stop()` then `start()` tries afresh.
            guard allowed, attempt < TouchDevice.retryDelays.count else { return }
            refused = candidate
            retryGeneration += 1
            let generation = retryGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + TouchDevice.retryDelays[attempt]) { [weak self] in
                // Only the generation crosses the delay. A stop, unplug or successful open
                // removes the candidate on this actor, so an old retry cannot reopen it.
                guard let self, self.retryGeneration == generation, let candidate = self.refused else { return }
                self.refused = nil
                self.attach(candidate, attempt: attempt + 1)
            }
            return
        }
        refused = nil
        device = candidate
        IOHIDDeviceRegisterInputReportCallback(candidate, buffer, Self.capacity, { context, _, _, _, _, report, length in
            MainActor.assumeIsolated {
                Unmanaged<TouchDevice>.fromOpaque(context!).takeUnretainedValue().receive(report, length: length)
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        status = .active
    }

    func receive(_ report: UnsafePointer<UInt8>, length: Int) {
        reports += 1
        guard (0...Self.capacity).contains(length),
              let sample = TouchSample(report: Array(UnsafeBufferPointer(start: report, count: length))) else {
            unread += 1
            return
        }
        onSample?(sample, ProcessInfo.processInfo.systemUptime)
    }

    private func release(_ current: IOHIDDevice) {
        device = nil
        IOHIDDeviceRegisterInputReportCallback(current, buffer, Self.capacity, nil, nil)
        IOHIDDeviceClose(current, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        onLost?()
    }

    private func detach(_ gone: IOHIDDevice) {
        if gone == refused {
            // Unplugged while waiting to be tried again.
            refused = nil
            retryGeneration += 1
            status = .waitingForDevice
            return
        }
        guard gone == device else { return }
        release(gone)
        status = .waitingForDevice
    }
}
