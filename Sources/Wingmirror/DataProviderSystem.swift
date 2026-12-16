import Darwin
import Foundation
import IOKit.ps

/// Reads the Mac's own figures for the `system` topic: processor, memory, disk, battery, heat.
///
/// Everything comes from the kernel's counters and IOKit, so a sample costs a few system calls:
/// nothing is run and no process is looked at. Figures are rounded to what a widget shows (whole
/// percents, a tenth of a gigabyte, uptime to the minute) so that jitter nobody can see is not
/// sent on. One instance is used from one queue.
final class SystemSampler {
    static let historyLength = 60
    /// The disk moves slowly and asking for it is the dearest call here, so it is asked for on
    /// every fifteenth sample.
    private static let diskEvery = 15

    private let host = mach_host_self()
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var cpuHistory: [Int] = []
    private var memoryHistory: [Int] = []
    private var disk: [String: Any]?
    private var samples = 0

    /// The figures now, or nil on the first call: processor use is the change between two
    /// readings, and the first has nothing to be compared with.
    func sample() -> [String: Any]? {
        defer { samples += 1 }
        guard let ticks = ticks() else { return nil }
        defer { lastTicks = ticks }
        guard let last = lastTicks, ticks.total > last.total, ticks.busy >= last.busy else { return nil }
        let cpu = Self.percent(Double(ticks.busy - last.busy) / Double(ticks.total - last.total))
        guard let memory = memory() else { return nil }
        if disk == nil || samples % Self.diskEvery == 0 { disk = Self.disk() }

        cpuHistory = Array((cpuHistory + [cpu]).suffix(Self.historyLength))
        memoryHistory = Array((memoryHistory + [memory.percent]).suffix(Self.historyLength))
        var load = [Double](repeating: 0, count: 3)
        let loads = getloadavg(&load, 3)
        return [
            "cpu": cpu,
            "cores": ProcessInfo.processInfo.activeProcessorCount,
            "load": loads == 3 ? load.map { ($0 * 100).rounded() / 100 } : [],
            "memory": memory.figures,
            "disk": disk ?? NSNull(),
            "battery": Self.battery() ?? NSNull(),
            "thermal": Self.thermal(),
            "uptime_s": Self.uptime() ?? NSNull(),
            "history": ["cpu": cpuHistory, "memory": memoryHistory],
        ]
    }

    static func percent(_ fraction: Double) -> Int { Int((max(0, min(1, fraction)) * 100).rounded()) }
    static func gigabytes(_ bytes: UInt64) -> Double { (Double(bytes) / 1_073_741_824 * 10).rounded() / 10 }

    // MARK: processor

    /// Ticks since boot over every core: those spent working, and all of them.
    private func ticks() -> (busy: UInt64, total: UInt64)? {
        var cores: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS, let info else { return nil }
        // The kernel hands over a fresh buffer on every call and it is ours to give back.
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        for core in 0..<Int(cores) {
            let base = core * Int(CPU_STATE_MAX)
            guard base + Int(CPU_STATE_MAX) <= Int(count) else { break }
            func state(_ index: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[base + Int(index)])) }
            let working = state(CPU_STATE_USER) + state(CPU_STATE_SYSTEM) + state(CPU_STATE_NICE)
            busy += working
            total += working + state(CPU_STATE_IDLE)
        }
        return total > 0 ? (busy, total) : nil
    }

    // MARK: memory

    /// Used is what Activity Monitor calls Memory Used: app memory, wired and compressed.
    /// Pressure is how little the kernel says is left to hand out, as 0 (plenty) to 100 (none),
    /// with the kernel's own level beside it.
    private func memory() -> (figures: [String: Any], percent: Int)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        var page: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &page) == KERN_SUCCESS else { return nil }
        let total = ProcessInfo.processInfo.physicalMemory
        let app = UInt64(stats.internal_page_count) >= UInt64(stats.purgeable_count) ? UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count) : 0
        let used = min(total, (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * UInt64(page))
        var figures: [String: Any] = ["used_gb": Self.gigabytes(used), "total_gb": Self.gigabytes(total)]
        figures["pressure"] = Self.number("kern.memorystatus_level").map { max(0, min(100, 100 - $0)) } ?? NSNull()
        switch Self.number("kern.memorystatus_vm_pressure_level") {
        case 1: figures["level"] = "normal"
        case 2: figures["level"] = "warning"
        case 4: figures["level"] = "critical"
        default: figures["level"] = NSNull()
        }
        return (figures, total > 0 ? Self.percent(Double(used) / Double(total)) : 0)
    }

    private static func number(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0, size == MemoryLayout<Int32>.size else { return nil }
        return Int(value)
    }

    // MARK: disk, battery, heat, uptime

    /// The startup volume. Free is what Finder shows, which counts space the system will give up
    /// when asked. The URL is made afresh each time because it remembers the answers it gave.
    private static func disk() -> [String: Any]? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys), let total = values.volumeTotalCapacity, total > 0 else { return nil }
        let important = values.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : Int64(values.volumeAvailableCapacity ?? 0)
        return ["free_gb": gigabytes(UInt64(max(0, free))), "total_gb": gigabytes(UInt64(total))]
    }

    /// The internal battery, or nil on a Mac without one.
    private static func battery() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let about = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = about[kIOPSCurrentCapacityKey] as? Int, let most = about[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
            return [
                "percent": percent(Double(now) / Double(most)),
                "charging": about[kIOPSIsChargingKey] as? Bool ?? false,
                "on_battery": about[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
            ]
        }
        return nil
    }

    private static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "nominal"
        }
    }

    /// Seconds since the Mac started, time asleep included, to the minute.
    private static func uptime() -> Int? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        let seconds = Int(Date().timeIntervalSince1970) - boot.tv_sec
        return max(0, seconds - seconds % 60)
    }
}
