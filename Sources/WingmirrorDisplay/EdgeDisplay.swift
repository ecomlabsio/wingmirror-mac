import Foundation
import WingmirrorBus

/// The real Xeneon Edge.
///
/// Everything that touches the panel happens on one serial queue, with a gap between writes.
/// Changes are recorded at once and written in the background, where a newer value for the same
/// control replaces one still waiting. Blanking first saves the recovery level synchronously
/// on the bus's dedicated display queue, so a failed save can be reported to the caller.
///
/// DDC/CI over the DisplayPort link is the main route. If it is not there (an HDMI link, most
/// often) the Edge's USB channel still gives the backlight and contrast readings and sets the
/// backlight; contrast, preset and sharpness then cannot be changed.
///
/// There are two ways to go dark. "blank" turns the backlight to zero: the panel still glows a
/// little, but it stays fully awake, so a touch can wake it. "standby" also puts the panel into
/// DDC standby, which is truly dark; the panel stays on the link, so macOS does not rearrange
/// windows, but it switches its touch controller off, so only the app can wake it. The Edge
/// remembers both settings, so the backlight to come back to is saved to disk before anything is
/// written, and the panel is woken and relit on wake, on `shutdown()`, and at the next start if
/// the app died while it was dark. Without DDC (an HDMI link) both are the backlight at zero.
///
/// The hardware link and retry timers are confined to `io`. The display snapshot, file,
/// work list, timer lifetime and callback are shared under `lock`. The callback itself
/// is invoked after unlocking, on `io`, so it can safely read back the panel.
public final class EdgeDisplay: DisplayControlling, @unchecked Sendable {
    public var onChange: (() -> Void)? {
        get { lock.withLock { callback } }
        set { lock.withLock { callback = newValue } }
    }

    /// What "reset picture" writes. The panel's own restore commands (VCP 0x05, 0x08) do nothing
    /// on this unit, so these are the values it was found with, plus the sharpness that reads best.
    public static let pictureDefaults = DisplayChanges(brightness: 95, contrast: 50, power: "on", preset: 11, sharpness: 4)

    private let io = DispatchQueue(label: "wingmirror.display.io")
    private let lock = NSLock()
    private let saved: URL?

    // Guarded by `lock`.
    private var timer: DispatchSourceTimer?
    private var callback: (() -> Void)?
    private var state: DisplayState?
    private var reason = "the panel has not been read yet"
    private var waiting: [DDC.Code: Int] = [:]
    private var draining = false
    private var stopped = false
    /// A backlight left on disk by a run that ended while the panel was dark, still to be put back.
    private var restoring: Int?
    private var cleanupPending = false
    /// The backlight to return to while blanked; nil when the panel is on.
    private var beforeBlank: Int?
    /// Set while a wake is on its way to the panel: the power state to fall back to if it does not land.
    private var wakingFrom: String?

    /// Time between writes. The panel dropped requests sent back to back in Phase 0 and was
    /// reliable with a 40 ms pause; this leaves margin while keeping a dragged slider responsive.
    private static let writeGap: TimeInterval = 0.1
    /// How long a panel coming out of standby is given before it is read a second time.
    private static let wakeSettle: TimeInterval = 1.2
    private static let standby = 4
    private static let awake = 1

    /// How soon an unreachable panel is looked for again, and the longest that wait grows to.
    private static let firstRetry: TimeInterval = 2
    private static let longestRetry: TimeInterval = 30

    // Used on `io` only.
    private let hardware: EdgeHardware
    private var ddc: DDCLink?
    private var retryPending = false
    private var retryDelay = EdgeDisplay.firstRetry
    private var retryGeneration = 0

    /// Nothing is read or written until `start()`.
    ///
    /// - Parameter savedState: where the backlight to restore is kept while the panel is blanked.
    public convenience init(savedState: URL?) {
        self.init(savedState: savedState, hardware: .real)
    }

    /// The same driver over whatever stands in for the panel.
    init(savedState: URL?, hardware: EdgeHardware) {
        saved = savedState
        self.hardware = hardware
    }

    /// Returns once everything already handed to the panel's queue has been done. Must not be
    /// called from `onChange`, which runs on that queue.
    func waitUntilIdle() {
        io.sync {}
    }

    /// Begins talking to the panel. Kept out of `init` so that a launch which turns out not to
    /// own the panel (another copy is already running) never writes to it.
    public func start() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil, !stopped else { return }
        io.async { [weak self] in
            guard let self else { return }
            // The app may have been killed while the panel was dark.
            self.lock.withLock { self.restoring = self.loadSaved() }
            self.refresh()
        }
        let timer = DispatchSource.makeTimerSource(queue: io)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        // While the panel is unreachable the retry below sets the pace, not this check.
        timer.setEventHandler { [weak self] in
            guard let self, !self.retryPending else { return }
            self.refresh()
        }
        timer.resume()
        self.timer = timer
    }

    /// Looks for the panel now, instead of at the next check. Call when the screens change.
    public func probe() {
        io.async { [weak self] in
            guard let self else { return }
            self.retryGeneration += 1
            self.retryPending = false
            self.retryDelay = EdgeDisplay.firstRetry
            self.refresh()
        }
    }

    // MARK: DisplayControlling

    public func read() throws -> DisplayState {
        lock.lock(); defer { lock.unlock() }
        guard let state else { throw DisplayError.unavailable(reason) }
        return state
    }

    public func apply(_ changes: DisplayChanges) throws -> DisplayState {
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { throw DisplayError.unavailable("the display driver has stopped") }
        guard var next = state else { throw DisplayError.unavailable(reason) }
        // The writer may already be draining a previous change. Never expose zero or standby
        // to it until the file is in place. A refused save leaves the entire change untouched.
        let power = changes.power ?? next.power
        let brightness = changes.brightness.map { max(0, min(next.maxBrightness, $0)) }
        let replacesRestore = restoring != nil && (changes.power != nil || brightness != nil)
        if replacesRestore, let restoring {
            next.brightness = max(0, min(next.maxBrightness, restoring))
        }
        if power != "on", power != next.power || brightness != nil {
            try store(brightness ?? next.brightness)
        }
        if replacesRestore {
            restoring = nil
            // A failed startup restore can leave the backlight reading zero. An explicit wake
            // still needs to write the saved level, and only settleWake may remove the file.
            if power == "on" {
                wakingFrom = "blank"
                if changes.power == "on" { waiting[.power] = EdgeDisplay.awake }
                waiting[.backlight] = brightness ?? next.brightness
            }
        }
        // The bus has already held these to the panel's limits. They are held again here, so that
        // nothing past what the panel reported can reach it whoever is calling.
        if let wanted = changes.contrast {
            let value = max(0, min(next.maxContrast, wanted))
            next.contrast = value
            waiting[.contrast] = value
        }
        if let value = changes.preset, next.presets.contains(value) { next.preset = value; waiting[.preset] = value }
        if let wanted = changes.sharpness {
            let value = max(0, min(next.maxSharpness, wanted))
            next.sharpness = value
            waiting[.sharpness] = value
        }
        if let value = brightness {
            next.brightness = value
            // While blanked the new level is only remembered; the backlight stays off.
            if beforeBlank != nil { beforeBlank = value } else { waiting[.backlight] = value }
        }
        if let power = changes.power, power != next.power {
            if power == "on" {
                waiting[.power] = EdgeDisplay.awake
                // The level may have been saved before the panel reported a lower maximum.
                next.brightness = max(0, min(next.maxBrightness, beforeBlank ?? next.brightness))
                waiting[.backlight] = next.brightness
                if beforeBlank != nil { wakingFrom = next.power }
                beforeBlank = nil
            } else {
                wakingFrom = nil
                if beforeBlank == nil { beforeBlank = next.brightness }
                waiting[.backlight] = 0
                // Standby is the dark one; a plain blank keeps the panel, and its touch, awake.
                waiting[.power] = power == "standby" ? EdgeDisplay.standby : EdgeDisplay.awake
            }
            next.power = power
        }
        state = next
        if !draining && !waiting.isEmpty {
            draining = true
            io.async { [weak self] in self?.drain() }
        }
        return next
    }

    public func reset() throws -> DisplayState {
        try apply(EdgeDisplay.pictureDefaults)
    }

    /// Lights the panel again if it was blanked. Blocks until the write is done; call when quitting.
    public func shutdown() {
        lock.withLock {
            stopped = true
            timer?.cancel()
            timer = nil
        }
        io.sync {
            retryGeneration += 1
            lock.lock()
            let level = beforeBlank
            // The level may have come from disk; it is held to the most the panel has reported.
            let maximum = state?.maxBrightness ?? 100
            beforeBlank = nil
            waiting = [:]
            lock.unlock()
            guard let level else { return }
            connect()
            _ = write(.power, EdgeDisplay.awake)
            hardware.pause(EdgeDisplay.writeGap)
            if write(.backlight, max(0, min(maximum, level))) { lock.withLock { clearSaved() } }
        }
    }

    // MARK: on the io queue

    private func connect() {
        if ddc == nil { ddc = hardware.connect() }
    }

    /// One write, over DDC if it is there, otherwise over USB for the backlight only.
    private func write(_ code: DDC.Code, _ value: Int) -> Bool {
        if let ddc, ddc.set(code, value) { return true }
        // The handle may be stale after a replug: look once more.
        ddc = hardware.connect()
        if let ddc, ddc.set(code, value) { return true }
        return code == .backlight && hardware.usbSetBacklight(value)
    }

    private func drain() {
        while true {
            lock.lock()
            // Waking comes before anything else and standby after everything else, so the panel is
            // never sent a setting it is asleep for.
            let order: [DDC.Code] = waiting[.power] != EdgeDisplay.standby ? [.power, .backlight, .contrast, .preset, .sharpness]
                                                                         : [.backlight, .contrast, .preset, .sharpness, .power]
            guard let code = order.first(where: { waiting[$0] != nil }), let value = waiting[code] else {
                draining = false
                lock.unlock()
                break
            }
            waiting[code] = nil
            lock.unlock()
            let written = write(code, value)
            if code == .backlight { settleWake(written: written) }
            hardware.pause(EdgeDisplay.writeGap)
        }
        // Something was just written, so the panel is looked for at the quick pace again, however
        // long it had been away.
        retryGeneration += 1
        retryPending = false
        retryDelay = EdgeDisplay.firstRetry
        refresh()
        // Coming out of standby the panel can miss the first read; give it a moment and look again.
        lock.lock()
        let missing = state == nil
        lock.unlock()
        if missing {
            hardware.pause(EdgeDisplay.wakeSettle)
            refresh()
        }
    }

    /// Called after each backlight write. If that write was a wake, the saved level is dropped
    /// when it landed; when it did not, the panel is still dark, so it goes back to being blanked
    /// and can be woken again.
    private func settleWake(written: Bool) {
        lock.lock()
        // Blanked again since, or a newer level is still to be written: that write settles it.
        guard let from = wakingFrom, beforeBlank == nil, waiting[.backlight] == nil else {
            lock.unlock()
            return
        }
        wakingFrom = nil
        if written {
            clearSaved()
            lock.unlock()
            return
        }
        guard var back = state else {
            lock.unlock()
            return
        }
        beforeBlank = back.brightness
        back.power = from
        state = back
        // The original recovery file is still there if the new brightness cannot be saved.
        try? store(back.brightness)
        lock.unlock()
        onChange?()
    }

    /// Wakes and relights a panel that a previous run left dark. The level on disk is clamped to
    /// the maximum the panel reports, so nothing is written until the panel has answered.
    private func relight(_ level: Int) -> Bool {
        _ = write(.power, EdgeDisplay.awake)
        hardware.pause(EdgeDisplay.writeGap)
        let maximum: Int
        if let answer = ddc?.get(.backlight) {
            maximum = answer.maximum
        } else if hardware.usbRead() != nil {
            maximum = 100
        } else {
            return false
        }
        guard write(.backlight, max(0, min(maximum, level))) else { return false }
        hardware.pause(EdgeDisplay.writeGap)
        return true
    }

    private func refresh() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        if cleanupPending { clearSaved() }
        let level = restoring
        lock.unlock()
        connect()
        if let level, relight(level) {
            lock.withLock {
                // A manual change made during the hardware writes owns the file now.
                if restoring == level { restoring = nil; clearSaved() }
            }
        }
        var found: DisplayState?
        var why = "the Xeneon Edge is not connected"
        if let ddc, let backlight = ddc.get(.backlight), let contrast = ddc.get(.contrast) {
            let preset = ddc.get(.preset)
            let sharpness = ddc.get(.sharpness)
            found = DisplayState(brightness: backlight.current, contrast: contrast.current, power: "on", preset: preset?.current ?? 0,
                                 sharpness: sharpness?.current ?? 0, maxBrightness: backlight.maximum, maxContrast: contrast.maximum,
                                 maxSharpness: sharpness?.maximum ?? 0, presets: StubDisplay.defaults.presets)
        } else {
            ddc = nil
            if let usb = hardware.usbRead() {
                // No DDC on this link: backlight only, and nothing else can be changed.
                found = DisplayState(brightness: usb.backlight, contrast: usb.contrast, power: "on", preset: 0, sharpness: 0,
                                     maxBrightness: 100, maxContrast: usb.contrast, maxSharpness: 0, presets: [])
            } else {
                why = "the Xeneon Edge is not answering over DisplayPort or USB"
            }
        }

        lock.lock()
        // A write queued since the read started would be undone by storing what was read.
        guard waiting.isEmpty, !draining || found == nil else {
            lock.unlock()
            return
        }
        let reached = found != nil
        if var next = found {
            if let level = beforeBlank {
                next.brightness = level
                next.power = state?.power == "standby" ? "standby" : "blank"
            }
            found = next
        } else if beforeBlank != nil, state != nil {
            // A blanked panel that stops answering is still blanked. Forgetting it would take the
            // tap-to-wake page away and leave no state to wake from.
            found = state
        }
        let changed = found != state
        state = found
        if found == nil { reason = why }
        lock.unlock()
        if changed { onChange?() }
        guard !reached else {
            retryDelay = EdgeDisplay.firstRetry
            return
        }
        // An unreachable panel is looked for again soon, not at the next slow check: it is usually
        // just waking, or has just been plugged in. One that stays away is asked less and less often.
        if !retryPending {
            retryPending = true
            let generation = retryGeneration
            let delay = retryDelay
            retryDelay = min(delay * 2, EdgeDisplay.longestRetry)
            hardware.after(io, delay) { [weak self] in
                guard let self, self.retryGeneration == generation else { return }
                self.retryPending = false
                self.refresh()
            }
        }
    }

    // MARK: the saved backlight

    private func loadSaved() -> Int? {
        guard let saved, let data = try? Data(contentsOf: saved),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (object["backlight_before_blank"] as? NSNumber)?.intValue
    }

    /// The file and its matching in-memory transition always change under the same lock.
    private func store(_ level: Int) throws {
        guard let saved else { throw DisplayError.recoveryUnavailable }
        do {
            let data = try JSONSerialization.data(withJSONObject: ["backlight_before_blank": level])
            try FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: saved, options: .atomic)
            cleanupPending = false
        } catch {
            throw DisplayError.recoveryUnavailable
        }
    }

    private func clearSaved() {
        guard let saved else { return }
        // Retry a transient cleanup failure on the next probe. Never remove a directory.
        cleanupPending = unlink(saved.path) != 0 && errno != ENOENT
    }
}
