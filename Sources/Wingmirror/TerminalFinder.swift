import AppKit
import Darwin
import WingmirrorTerminal

/// Brings the terminal an agent session is running in to the front: the Terminal button.
///
/// A Claude Code session's status line reports its terminal program, its tty and, where the
/// terminal sets one, its own identifier for the session. With those, Terminal and iTerm are asked
/// by AppleScript to select the session's tab and raise its window. Any other terminal has its app
/// brought forward, found from the processes on the tty. With nothing reported, the app is found
/// from a `claude` process whose working directory is the session's, walking up its parents to the
/// first ordinary app; when there is none, as when the session runs under a multiplexer that has
/// no window of its own, a terminal app that is running is used.
///
/// Scripting Terminal or iTerm makes macOS ask once whether Wingmirror may control it. The prompt
/// appears only if the bundle's Info.plist has `NSAppleEventsUsageDescription`, and a build signed
/// with the hardened runtime also needs the `com.apple.security.automation.apple-events`
/// entitlement; without them, or if the answer is no, the script fails and the app is brought
/// forward as before.
enum TerminalFinder {
    private static let terminals = [
        "com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal", "dev.warp.Warp-Stable", "com.github.wez.wezterm",
        "net.kovidgoyal.kitty", "org.alacritty", "com.microsoft.VSCode", "dev.zed.Zed",
    ]

    /// The short form is asked for because the full one is refused for another user's process, and
    /// `login`, which runs as root, sits between a shell and its terminal.
    private static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbsi_ppid)
    }

    private static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    private static func startTime(of pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buffer, UInt32(buffer.count))
        return String(cString: buffer)
    }

    private static func allProcesses() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(filled, 0))).filter { $0 > 0 }
    }

    /// The name a process was started under: the last part of the first of its arguments.
    /// Nil for a process that is not this user's, or has gone.
    private static func startedAs(_ pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        // The count of arguments, the path of the program, padding of zero bytes, then the arguments.
        var at = MemoryLayout<Int32>.size
        while at < size, buffer[at] != 0 { at += 1 }
        while at < size, buffer[at] == 0 { at += 1 }
        let start = at
        while at < size, buffer[at] != 0 { at += 1 }
        guard start < at else { return nil }
        let first = String(decoding: buffer[start..<at], as: UTF8.self)
        return first.split(separator: "/").last.map(String.init)
    }

    /// A program installed under a folder for each version is named for the version by the
    /// system, not for itself: Claude Code's is "2.1.331", say. So a process also counts when
    /// it was started under the wanted name.
    private static func processes(named wanted: String) -> [pid_t] {
        allProcesses().filter { name(of: $0) == wanted || startedAs($0) == wanted }
    }

    /// The processes whose controlling terminal is a tty device.
    private static func processes(on device: String) -> [pid_t] {
        var status = stat()
        guard stat(device, &status) == 0, status.st_mode & S_IFMT == S_IFCHR else { return [] }
        let wanted = UInt32(bitPattern: status.st_rdev)
        return allProcesses().filter { pid in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.e_tdev == wanted
        }
    }

    /// The first ordinary app at or above a process.
    private static func app(above start: pid_t) -> NSRunningApplication? {
        var pid = start
        for _ in 0..<32 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app }
            guard let next = parent(of: pid), next > 1 else { return nil }
            pid = next
        }
        return nil
    }

    // MARK: the session's own window or tab

    private static func running(_ bundleID: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    /// Runs a script on the main thread, where NSAppleScript has to be used. False if it could not
    /// be compiled or ended in an error: permission refused, no such tab, the app not answering.
    private static func run(_ source: String) -> Bool {
        guard Thread.isMainThread, let script = NSAppleScript(source: source) else { return false }
        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        return error == nil
    }

    /// Asks a terminal by script. A terminal that is not running is not started just to be asked.
    private static func scripted(_ route: TerminalRoute) -> Bool {
        guard let script = route.script, running(script.app) else { return false }
        return run(script.source)
    }

    /// Brings the session's own window or tab forward when its terminal is known, and the app
    /// otherwise. Returns what was brought forward, or nil if nothing suitable is running.
    @discardableResult
    static func open(program: String?, tty: String?, session: String?, agent: String, cwd: String?) -> String? {
        guard agent != "codex" else { return activate(agent: agent, cwd: cwd) }
        // The checks on what was reported, the scripts and the order of attempts are in
        // WingmirrorTerminal, where they can be tested.
        for route in TerminalRoute.routes(program: program, tty: tty, session: session) {
            switch route {
            case .terminalTab(let device):
                if scripted(route) { return "Terminal tab on \(device.path)" }
            case .iTermSession(let session):
                if scripted(route) { return "iTerm session \(session.id)" }
            case .iTermTab(let device):
                if scripted(route) { return "iTerm session on \(device.path)" }
            case .owner(let device):
                if let target = processes(on: device.path).lazy.compactMap({ app(above: $0) }).first {
                    target.activate(options: [.activateAllWindows])
                    return target.localizedName ?? target.bundleIdentifier
                }
            case .search:
                break
            }
        }
        return activate(agent: agent, cwd: cwd)
    }

    /// Whether a Claude Code session's program is still there: a `claude` on the tty the session
    /// reported, or failing that one working in its directory. With neither to go by the answer
    /// is yes, since a session that cannot be looked for must not be taken for gone.
    static func running(tty: String?, cwd: String?) -> Bool {
        if let device = TerminalDevice(tty) {
            let named = Set(processes(named: "claude"))
            return processes(on: device.path).contains { named.contains($0) }
        }
        guard let cwd else { return true }
        let resolved = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
        return processes(named: "claude").contains { pid in
            workingDirectory(of: pid).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == resolved } ?? false
        }
    }

    /// Asks a Claude Code session to stop, the way closing its terminal would, and says whether
    /// it was found. The process is the `claude` on the tty the session reported, or failing
    /// that the only `claude` working in the session's directory. If two could be the one, none
    /// is touched: stopping the wrong session is worse than stopping none.
    ///
    /// The process must also have been running before the panel first heard from the session.
    /// A card can outlast its session for a few minutes, and a new session started meanwhile in
    /// the same tab or folder would otherwise be the one match: it is younger than the card, so
    /// it is left alone.
    static func end(tty: String?, cwd: String?, firstHeard: Date) -> Bool {
        var candidates: [pid_t] = []
        if let device = TerminalDevice(tty) {
            let named = Set(processes(named: "claude"))
            candidates = processes(on: device.path).filter { named.contains($0) }
        } else if let cwd {
            let resolved = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
            candidates = processes(named: "claude").filter { pid in
                workingDirectory(of: pid).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == resolved } ?? false
            }
        }
        guard candidates.count == 1, let pid = candidates.first, pid > 1 else { return false }
        // A second's grace: a session's first word can come within the second it starts in.
        guard let started = startTime(of: pid), started <= firstHeard.addingTimeInterval(1) else { return false }
        return kill(pid, SIGTERM) == 0
    }

    /// Returns what was brought forward, for the log, or nil if nothing suitable is running.
    @discardableResult
    static func activate(agent: String, cwd: String?) -> String? {
        var target: NSRunningApplication?
        if agent == "codex" {
            target = NSWorkspace.shared.runningApplications.first { $0.activationPolicy == .regular && ($0.localizedName ?? "").localizedCaseInsensitiveContains("codex") }
        } else if let cwd {
            let resolved = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
            for pid in processes(named: "claude") {
                guard let directory = workingDirectory(of: pid), URL(fileURLWithPath: directory).resolvingSymlinksInPath().path == resolved else { continue }
                if let found = app(above: pid) {
                    target = found
                    break
                }
            }
        }
        if target == nil {
            let running = NSWorkspace.shared.runningApplications
            target = terminals.lazy.compactMap { id in running.first { $0.bundleIdentifier == id } }.first
        }
        guard let target else { return nil }
        target.activate(options: [.activateAllWindows])
        return target.localizedName ?? target.bundleIdentifier
    }
}
