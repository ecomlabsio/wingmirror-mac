import Foundation
import WingmirrorBus

/// Figures the widgets show that do not come from an agent: the Mac's own state (`system`) and
/// the git state of each session's folder (`git`). Each is published to the bus as it changes.
enum DataProviders {
    private static let systemQueue = DispatchQueue(label: "wingmirror.data.system", qos: .utility)
    private static let gitQueue = DispatchQueue(label: "wingmirror.data.git", qos: .utility)
    // Held here so the timers live as long as the app does.
    @MainActor private static var timers: [DispatchSourceTimer] = []

    /// Starts whatever providers this run should have. `demo` asks for made-up figures, for
    /// pictures taken off screen.
    @MainActor static func start(bus: Bus, demo: Bool) {
        guard timers.isEmpty else { return }
        if demo {
            // Published once and at once: a picture is taken moments after launch, and nothing
            // here reads the Mac or runs git.
            bus.publish("system", demoSystem())
            bus.publish("git", demoGit(now: Date()))
            return
        }
        // Each works only while a widget that shows its figures is on one of the owner's pages.
        // With none, nothing is sampled and no command is run, and what was published is withdrawn.
        let sampler = SystemSampler()
        every(2, on: systemQueue) {
            guard bus.wants("system") else { return bus.publish("system", nil) }
            if let figures = sampler.sample() { bus.publish("system", figures) }
        }
        let reader = GitReader()
        every(10, on: gitQueue) {
            guard bus.wants("git") else { return bus.publish("git", nil) }
            bus.publish("git", reader.read())
        }
    }

    /// Each timer has a queue of its own and that queue is serial, so a slow run delays the next
    /// one and never overlaps it.
    @MainActor private static func every(_ seconds: Int, on queue: DispatchQueue, _ work: @escaping () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(seconds), leeway: .milliseconds(200))
        timer.setEventHandler(handler: work)
        timer.resume()
        timers.append(timer)
    }

    // MARK: made-up figures

    static func demoSystem() -> [String: Any] {
        // A build that started a minute ago over a quiet machine, and memory creeping up with it.
        let cpu = (0..<SystemSampler.historyLength).map { index -> Int in
            let wobble = Int((sin(Double(index) * 0.9) * 6 + sin(Double(index) * 0.37) * 4).rounded())
            return max(2, min(100, (index < 28 ? 12 : index < 34 ? 12 + (index - 27) * 9 : 58 - (index - 34)) + wobble))
        }
        let memory = (0..<SystemSampler.historyLength).map { index in 52 + index / 8 + (index > 30 ? 2 : 0) }
        return [
            "cpu": cpu.last ?? 0,
            "cores": 10,
            "load": [3.42, 2.87, 2.51],
            "memory": ["used_gb": 21.4, "total_gb": 36.0, "pressure": 38, "level": "normal"],
            "disk": ["free_gb": 412.6, "total_gb": 994.7],
            "battery": ["percent": 78, "charging": false, "on_battery": true],
            "thermal": "nominal",
            "uptime_s": 3 * 86400 + 4 * 3600 + 12 * 60,
            "history": ["cpu": cpu, "memory": memory],
        ]
    }

    static func demoGit(now: Date) -> [String: Any] {
        let stamp = ISO8601DateFormatter()
        func ago(_ minutes: Double) -> String { stamp.string(from: now.addingTimeInterval(-minutes * 60)) }
        func repo(_ name: String, _ branch: String, ahead: Int, behind: Int, staged: Int, unstaged: Int, untracked: Int,
                  subject: String, minutes: Double, pr: [String: Any]?) -> [String: Any] {
            ["folder": "/Users/demo/Code/\(name)", "name": name, "branch": branch, "ahead": ahead, "behind": behind,
             "staged": staged, "unstaged": unstaged, "untracked": untracked,
             "last": ["subject": subject, "at": ago(minutes)], "pr": pr ?? NSNull()]
        }
        return ["repos": [
            repo("atlas-api", "fix/webhook-retries", ahead: 2, behind: 1, staged: 3, unstaged: 5, untracked: 2,
                 subject: "Retry failed webhook deliveries with backoff", minutes: 12,
                 pr: ["number": 214, "title": "Retry failed webhook deliveries", "state": "open", "draft": false,
                      "checks": ["passing": 11, "failing": 2, "pending": 0]]),
            repo("field-notes", "main", ahead: 0, behind: 0, staged: 0, unstaged: 0, untracked: 0,
                 subject: "Tidy the export screen", minutes: 26 * 60, pr: nil),
            repo("storefront", "feature/gift-cards", ahead: 4, behind: 0, staged: 0, unstaged: 2, untracked: 0,
                 subject: "Add gift card balance to the cart drawer", minutes: 95,
                 pr: ["number": 87, "title": "Gift cards in the cart", "state": "open", "draft": true,
                      "checks": ["passing": 6, "failing": 0, "pending": 3]]),
        ]]
    }
}
