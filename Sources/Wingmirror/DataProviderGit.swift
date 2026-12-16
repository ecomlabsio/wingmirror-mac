import Darwin
import Foundation

/// Reads the git state of the folders agents are working in, for the `git` topic.
///
/// The folders are the working directories of the running `claude` processes, read from the
/// process table as TerminalFinder reads them. Each one inside a work tree is described by its
/// repository, so two sessions in one repository give one entry. git is only ever asked
/// questions (`rev-parse`, `status`, `log`), with a time limit and without the locks it would
/// otherwise take to refresh its index, so a session's own git commands are never held up. Where the GitHub CLI is
/// installed it is asked, at most once a minute for each repository and for one repository in
/// each reading, about the branch's pull request; that is the one thing here that goes out to
/// the network, and any failure is taken as there being no pull request. One instance is used
/// from one queue.
final class GitReader {
    private static let git = "/usr/bin/git"
    private static let github = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }
    private static let pullRequestEvery: TimeInterval = 60

    /// The repository each folder turned out to be in. Only finds are kept: a folder that is not
    /// in one today may be tomorrow.
    private var roots: [String: String] = [:]
    private var pullRequests: [String: (at: Date, branch: String, found: [String: Any]?)] = [:]
    private var askedThisTime = false
    private let stamp = ISO8601DateFormatter()

    func read() -> [String: Any] {
        askedThisTime = false
        var repositories = Set<String>()
        for folder in Self.sessionFolders() {
            if roots[folder] == nil, let root = Self.run(Self.git, ["-C", folder, "rev-parse", "--show-toplevel"], limit: 3)?.trimmingCharacters(in: .newlines), root.hasPrefix("/") {
                roots[folder] = root
            }
            if let root = roots[folder] { repositories.insert(root) }
        }
        roots = roots.filter { repositories.contains($0.value) }
        pullRequests = pullRequests.filter { repositories.contains($0.key) }
        return ["repos": repositories.sorted().compactMap(describe)]
    }

    private func describe(_ root: String) -> [String: Any]? {
        guard let text = Self.run(Self.git, ["-C", root, "status", "--porcelain=v2", "--branch"], limit: 3) else { return nil }
        let status = Self.parseStatus(text)
        var last: Any = NSNull()
        if let line = Self.run(Self.git, ["-C", root, "log", "-1", "--format=%ct%x09%s"], limit: 3), let found = Self.parseLast(line) {
            last = ["subject": found.subject, "at": stamp.string(from: found.at)]
        }
        return [
            "folder": root, "name": URL(fileURLWithPath: root).lastPathComponent, "branch": status.branch,
            "ahead": status.ahead, "behind": status.behind,
            "staged": status.staged, "unstaged": status.unstaged, "untracked": status.untracked,
            "last": last, "pr": pullRequest(root, branch: status.detached ? nil : status.branch) ?? NSNull(),
        ]
    }

    /// The pull request for the branch as it was last heard of. A branch that has just been
    /// switched to has none until it is asked about again. Only one repository is asked about in
    /// a reading, so that a slow answer holds the figures up by seconds and not by minutes; the
    /// others keep what they had and take their turn in the readings after.
    private func pullRequest(_ root: String, branch: String?) -> [String: Any]? {
        // Asking about pull requests means the owner's GitHub tool talking to GitHub, so it
        // happens only once the owner has switched it on from the menu. Everything else here
        // is read from the folder and goes nowhere.
        guard UserDefaults.standard.bool(forKey: "lookUpPullRequests") else { pullRequests = [:]; return nil }
        guard let github = Self.github, let branch else { return nil }
        let known = pullRequests[root]
        if let known, askedThisTime || Date().timeIntervalSince(known.at) < Self.pullRequestEvery {
            return known.branch == branch ? known.found : nil
        }
        guard !askedThisTime else { return nil }
        askedThisTime = true
        let found = Self.run(github, ["pr", "view", "--json", "number,title,state,isDraft,statusCheckRollup,url"], limit: 5, folder: root).flatMap(Self.parsePullRequest)
        pullRequests[root] = (Date(), branch, found)
        return found
    }

    // MARK: what git and gh say

    struct Status: Equatable {
        var branch = ""
        var detached = false
        var ahead = 0, behind = 0
        var staged = 0, unstaged = 0, untracked = 0
    }

    /// `git status --porcelain=v2 --branch`. Header lines begin with `#`: `branch.oid` (a hash,
    /// or `(initial)` before the first commit), `branch.head` (a name, or `(detached)`) and, with
    /// an upstream, `branch.ab +ahead -behind`. Then one line for each path: `1` and `2` carry two
    /// letters, the first for the index and the second for the work tree, with `.` for no
    /// change; `u` is a conflict; `?` is untracked.
    static func parseStatus(_ text: String) -> Status {
        var status = Status()
        var commit = ""
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 3)
            guard let kind = fields.first else { continue }
            switch kind {
            case "#":
                guard fields.count >= 3 else { continue }
                if fields[1] == "branch.oid" { commit = String(fields[2]) }
                if fields[1] == "branch.head" { status.branch = String(line.dropFirst("# branch.head ".count)) }
                if fields[1] == "branch.ab", fields.count == 4 {
                    status.ahead = Int(fields[2].dropFirst()) ?? 0
                    status.behind = Int(fields[3].dropFirst()) ?? 0
                }
            case "1", "2":
                guard fields.count >= 2, fields[1].count == 2 else { continue }
                if fields[1].first != "." { status.staged += 1 }
                if fields[1].last != "." { status.unstaged += 1 }
            case "u":
                status.unstaged += 1
            case "?":
                status.untracked += 1
            default:
                continue
            }
        }
        if status.branch == "(detached)" {
            status.detached = true
            status.branch = String(commit.prefix(7))
        }
        return status
    }

    /// `git log -1 --format=%ct%x09%s`: the commit's time in Unix seconds, a tab, its subject.
    static func parseLast(_ line: String) -> (subject: String, at: Date)? {
        let parts = line.trimmingCharacters(in: .newlines).split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let seconds = TimeInterval(parts[0]) else { return nil }
        return (String(parts[1]), Date(timeIntervalSince1970: seconds))
    }

    /// `gh pr view --json number,title,state,isDraft,statusCheckRollup,url`. Each entry of the
    /// roll-up is a check run (`status`, and a `conclusion` once it is `COMPLETED`) or a commit
    /// status (`state`).
    static func parsePullRequest(_ text: String) -> [String: Any]? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], let number = object["number"] as? Int else { return nil }
        var passing = 0, failing = 0, pending = 0
        for check in object["statusCheckRollup"] as? [[String: Any]] ?? [] {
            if let state = check["state"] as? String {
                switch state {
                case "SUCCESS": passing += 1
                case "PENDING", "EXPECTED": pending += 1
                default: failing += 1
                }
            } else if check["status"] as? String == "COMPLETED" {
                switch check["conclusion"] as? String ?? "" {
                case "SUCCESS", "NEUTRAL", "SKIPPED": passing += 1
                default: failing += 1
                }
            } else {
                pending += 1
            }
        }
        return [
            "number": number, "title": object["title"] as? String ?? "", "state": (object["state"] as? String ?? "").lowercased(),
            "draft": object["isDraft"] as? Bool ?? false,
            "checks": ["passing": passing, "failing": failing, "pending": pending],
        ]
    }

    // MARK: running a command

    /// What a command printed, or nil if it could not be started, failed, or ran past its limit.
    private static func run(_ tool: String, _ arguments: [String], limit: TimeInterval, folder: String? = nil) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder) }
        var environment = ProcessInfo.processInfo.environment
        // Never wait on a lock, a password or a question.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        process.environment = environment
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }

        // Read as it runs, since a full pipe would stop the command, and give up at the limit.
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = output.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + limit) == .timedOut {
            // Something it started may still hold the pipe, so the reader is left to finish alone.
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: box.data, encoding: .utf8)
    }

    // MARK: where the sessions are

    /// Whether a process is a `claude` session. Started from the desktop app it has that name;
    /// installed for the terminal it runs as a file named for its version, in
    /// `~/.local/share/claude/versions`, and that number is all the process is called.
    private static func isSession(_ pid: pid_t) -> Bool {
        var name = [CChar](repeating: 0, count: 256)
        proc_name(pid, &name, UInt32(name.count))
        if String(cString: name) == "claude" { return true }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return String(cString: path).contains("/claude/versions/")
    }

    /// The working directory of every running session, each once.
    private static func sessionFolders() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var folders = Set<String>()
        for pid in pids.prefix(Int(max(filled, 0))) where pid > 0 {
            guard isSession(pid) else { continue }
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { continue }
            let folder = withUnsafePointer(to: &info.pvi_cdir.vip_path) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if folder.hasPrefix("/") { folders.insert(folder) }
        }
        return folders
    }
}
