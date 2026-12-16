import Foundation

/// What Claude Code says of one running session in the record it keeps for it.
public struct ClaudeSessionRecord: Equatable, Sendable {
    /// The value of `waitingFor` while a permission prompt is open.
    public static let permissionPrompt = "permission prompt"

    public var pid: Int32
    public var sessionID: String
    /// `busy`, `waiting` or `idle`.
    public var status: String
    /// What a waiting session is waiting for; nil when it is not waiting.
    public var waitingFor: String?
    /// When the status was last set.
    public var statusSince: Date

    public init(pid: Int32, sessionID: String, status: String, waitingFor: String? = nil, statusSince: Date) {
        self.pid = pid
        self.sessionID = sessionID
        self.status = status
        self.waitingFor = waitingFor
        self.statusSince = statusSince
    }

    /// A permission prompt is open in the session.
    public var isAsking: Bool { status == "waiting" && waitingFor == ClaudeSessionRecord.permissionPrompt }
    /// Nothing at all is being asked: the session is at work or at rest. A status this was not
    /// written for is neither asking nor settled, and nothing is made of it.
    public var isSettled: Bool { status == "busy" || status == "idle" }

    private struct Shape: Decodable {
        let pid: Int32
        let sessionId: String
        let status: String
        let waitingFor: String?
        let statusUpdatedAt: Double
    }

    /// A record, if the bytes are one: an object with the process, the session's id, the status
    /// and when it was set (milliseconds). Half a file, or one laid out some other way, is none.
    public static func parse(_ data: Data) -> ClaudeSessionRecord? {
        guard let shape = try? JSONDecoder().decode(Shape.self, from: data), shape.pid > 1, !shape.sessionId.isEmpty, shape.sessionId.count <= 200,
              shape.statusUpdatedAt.isFinite, shape.statusUpdatedAt > 0 else { return nil }
        return ClaudeSessionRecord(pid: shape.pid, sessionID: shape.sessionId, status: shape.status, waitingFor: shape.waitingFor,
                                   statusSince: Date(timeIntervalSince1970: shape.statusUpdatedAt / 1000))
    }
}

/// What a session's record says of its permission prompt, as told to whoever follows it.
public enum PromptWord: Equatable, Sendable {
    /// A permission prompt is open in the session, and has been since the given time.
    case asking(Date)
    /// The prompt that was said to be open has gone. `busy` when the record then said the
    /// session was at work; anything else it said, at rest among them, is not.
    case settled(busy: Bool, at: Date)
    /// The record that said a prompt was open is no longer there, or can no longer be
    /// believed: its process has gone, or it speaks of another session.
    case unknown
}

/// Decides, from what a session's record says each time it changes, when the permission prompt
/// behind one held request has been answered at the session's own prompt.
///
/// The record has one status for the whole session, so the rule is narrow, and when in doubt it
/// says nothing, which leaves the request to be cleared the slower ways it always was:
///
/// - Nothing is made of the record until it has said that a permission prompt is open, with a
///   status set no earlier than the request was held. A status older than that speaks of
///   something before this request.
/// - The prompt counts as answered once the record then says the session is at work or at
///   rest, with a status set after the one that said it was asking, and still says so a moment
///   later. Claude Code opens the next of several prompts within a few thousandths of a second
///   of the last being answered (seen on 2.1.334), and the second look keeps the gap between
///   them from being taken for an answer to the one that has just opened.
/// - A record that cannot be read, that is another session's, or that says something this was
///   not written for changes nothing.
final class PromptWatch {
    /// How much earlier than the request was held the record's "asking" may be stamped. The
    /// record is written a few thousandths of a second after the hook is sent; this allows for
    /// the two being seen the other way round.
    static let slack: TimeInterval = 0.05
    /// How long after the record first says the prompt is gone it is looked at again.
    static let confirmSeconds: TimeInterval = 0.2

    private let sessionID: String
    private let heldAt: Date
    private let read: () -> ClaudeSessionRecord?
    private let later: (TimeInterval, @escaping () -> Void) -> Void
    private let answered: (Date) -> Void
    /// When the record said the prompt opened, once it has.
    private var askingSince: Date?
    /// Counts every look that found the session asking, so a second look can tell one came between.
    private var askings = 0
    private var waitingToConfirm = false
    private(set) var finished = false

    /// `read` gives the record as it is now, `later` runs a closure after some seconds on the
    /// queue everything here is called on, and `answered` is told once, with when the record
    /// says the prompt went.
    init(sessionID: String, heldAt: Date, read: @escaping () -> ClaudeSessionRecord?, later: @escaping (TimeInterval, @escaping () -> Void) -> Void,
         answered: @escaping (Date) -> Void) {
        self.sessionID = sessionID
        self.heldAt = heldAt
        self.read = read
        self.later = later
        self.answered = answered
    }

    func stop() { finished = true }

    /// The record may have changed. Called once when the watch begins and at every change after.
    func look() {
        guard !finished, let record = read(), record.sessionID == sessionID else { return }
        if record.status == "waiting" {
            // Asking, for this or for anything else: whatever was about to be confirmed is not.
            askings += 1
            if record.isAsking, record.statusSince >= heldAt.addingTimeInterval(-PromptWatch.slack) { askingSince = record.statusSince }
            return
        }
        guard record.isSettled, let askingSince, record.statusSince > askingSince, !waitingToConfirm else { return }
        waitingToConfirm = true
        let seen = askings
        let went = record.statusSince
        later(PromptWatch.confirmSeconds) { [weak self] in
            guard let self, !self.finished else { return }
            self.waitingToConfirm = false
            guard self.askings == seen, let now = self.read(), now.sessionID == self.sessionID, now.isSettled else { return self.look() }
            self.finished = true
            self.answered(went)
        }
    }
}

/// Watches the records Claude Code keeps of its running sessions, one small file to a process
/// (`<folder>/<pid>.json`, normally under `~/.claude/sessions`), for the moment a permission
/// prompt is answered at the session's own prompt.
///
/// Claude Code tells its hooks nothing when a prompt is answered at the keyboard, and it leaves
/// the held hook request open when the answer was yes, so without this a card went on asking
/// until the approved tool had finished. The record is what `claude agents --json` reports from:
/// `status` is `busy`, `waiting` or `idle`, and `waitingFor` is `permission prompt` while one is
/// open. The file is another program's own, in a shape nobody has promised to keep, so it is
/// only ever read and only ever taken as a hint: with no record, or one that is not laid out as
/// expected, nothing is known and nothing changes.
///
/// A file is watched for that only while a request of its session is held, by the system's own
/// notice of a change to it and not by looking again and again, and is read (a few hundred
/// bytes) only when it changes. All of it runs on a queue of its own.
///
/// The records are also followed for the sessions the panel shows (`follow`), so that a session
/// with a permission prompt open says so on its card whether or not the panel holds a request
/// it can answer: see there.
///
/// Concurrency invariant: all mutable state lives on the serial records queue. Only
/// immutable ids, record values and Sendable callbacks cross its boundary. Neither a
/// PromptWatch nor a Followed object escapes the queue, even for delayed work.
public final class ClaudeSessionRecords: @unchecked Sendable {
    /// No more files than this are looked through for a session's record, and none larger is read.
    static let filesMost = 500
    static let sizeLimit = 64 * 1024
    /// How long after the folder changes it is looked through again, so that a burst of
    /// changes costs one look.
    static let scanDelay: TimeInterval = 0.5
    /// How often a record that says a prompt is open is read again though nothing has said it
    /// changed, in case a change was missed or its process went unnoticed.
    static let recheckSeconds: TimeInterval = 30

    private let folder: URL
    private let queue = DispatchQueue(label: "app.wingmirror.session-records")
    private let onQueue = DispatchSpecificKey<Bool>()
    /// Whether a process is still there. A record left behind by one that has gone says nothing.
    private let isRunning: @Sendable (Int32) -> Bool

    /// One followed session: its record's file, and what has been told of it.
    private final class Followed {
        // A session can be detached and followed again while a timer is pending.
        let token = UUID()
        let sessionID: String
        let file: URL
        let pid: Int32
        var fileSource: DispatchSourceFileSystemObject?
        var stopWatchingExit: (() -> Void)?
        /// The stamp of the open prompt that has been told of, while one stands.
        var claimed: Date?
        /// Counts every look that found the session waiting, so a second look can tell one came between.
        var askings = 0
        var confirming = false
        var rereading = false

        init(sessionID: String, file: URL, pid: Int32) {
            self.sessionID = sessionID
            self.file = file
            self.pid = pid
        }
    }

    /// The sessions to follow, what to tell, and the ones whose record has been found.
    private var wanted: Set<String> = []
    private var tell: (@Sendable (String, PromptWord) -> Void)?
    private var followed: [String: Followed] = [:]
    private var folderSource: DispatchSourceFileSystemObject?
    private var scanQueued = false
    private var recheck: DispatchSourceTimer?
    /// How many times the folder has been looked through, and how many times a record has
    /// been read on a file's change or the timer's word: for measuring what following costs.
    private var scans = 0
    private var looks = 0

    public convenience init(folder: URL) {
        self.init(folder: folder, isRunning: { kill($0, 0) == 0 || errno == EPERM })
    }

    /// How a followed session's process is watched for its going: given the process, the queue
    /// to say so on and what to call, it returns what stops the watching.
    typealias ExitWatch = @Sendable (Int32, DispatchQueue, @escaping @Sendable () -> Void) -> (() -> Void)
    private let watchExit: ExitWatch
    private let recheckSeconds: TimeInterval
    /// How long a followed record has to go on saying its prompt has gone before that is told.
    private let confirmSeconds: TimeInterval

    /// By the system's own notice of a process ending.
    static let systemExitWatch: ExitWatch = { pid, queue, gone in
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        source.setEventHandler(handler: gone)
        source.resume()
        return { source.cancel() }
    }

    init(folder: URL, isRunning: @escaping @Sendable (Int32) -> Bool, watchExit: @escaping ExitWatch = ClaudeSessionRecords.systemExitWatch,
         recheckSeconds: TimeInterval = ClaudeSessionRecords.recheckSeconds, confirmSeconds: TimeInterval = PromptWatch.confirmSeconds) {
        self.folder = folder
        self.isRunning = isRunning
        self.watchExit = watchExit
        self.recheckSeconds = recheckSeconds
        self.confirmSeconds = confirmSeconds
        queue.setSpecific(key: onQueue, value: true)
    }

    static func record(at url: URL) -> ClaudeSessionRecord? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0, size <= sizeLimit,
              let data = try? Data(contentsOf: url) else { return nil }
        return ClaudeSessionRecord.parse(data)
    }

    /// The one record of a session: a file named for the process it speaks of, which is still
    /// running. With none, or with two that could be it, there is none.
    func file(for sessionID: String) -> URL? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.prefix(ClaudeSessionRecords.filesMost)
        var found: [URL] = []
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true, values.isSymbolicLink != true,
                  let record = ClaudeSessionRecords.record(at: file), record.sessionID == sessionID,
                  file.deletingPathExtension().lastPathComponent == String(record.pid), isRunning(record.pid) else { continue }
            found.append(file)
        }
        return found.count == 1 ? found[0] : nil
    }

    /// Each held request has its own registration, including simultaneous requests in
    /// one session. A watch has at most one pending confirmation.
    private struct Registration {
        let source: DispatchSourceFileSystemObject
        let watch: PromptWatch
        var confirmation: (() -> Void)?
        var unreadable = false
    }
    private var registrations: [UUID: Registration] = [:]

    private func stop(_ id: UUID) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let registration = registrations.removeValue(forKey: id) else { return }
        registration.watch.stop()
        registration.source.cancel()
    }

    /// Watches for the permission prompt behind a request held at `heldAt` being answered in
    /// the session itself. `answered` is called at most once, on a queue of this object's own,
    /// with when the record says the prompt went. Returns what stops the watching; it must be
    /// called when the request is over, however it ended. Safe to call from any thread, and
    /// returns at once: the looking is done on the other queue.
    public func watch(sessionID: String, heldAt: Date, answered: @escaping @Sendable (Date) -> Void) -> @Sendable () -> Void {
        let id = UUID()
        queue.async { [self] in
            guard let file = file(for: sessionID) else { return }
            let descriptor = open(file.path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename], queue: queue)
            let watch = PromptWatch(sessionID: sessionID, heldAt: heldAt, read: { [weak self] in
                let record = ClaudeSessionRecords.record(at: file)
                self?.registrations[id]?.unreadable = record == nil
                return record
            }, later: { [weak self] seconds, work in
                guard let self else { return }
                self.registrations[id]?.confirmation = work
                self.queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
                    guard let self, let confirm = self.registrations[id]?.confirmation else { return }
                    self.registrations[id]?.confirmation = nil
                    confirm()
                }
            }, answered: answered)
            registrations[id] = Registration(source: source, watch: watch)
            source.setEventHandler { [weak self] in self?.recordChanged(id) }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watch.look()
        }
        // Registration and cancellation are ordered on the same queue. Cancellation
        // remains safe if more than one caller stops the watch, or stops it immediately.
        return { [self] in queue.async { [self] in stop(id) } }
    }

    private func recordChanged(_ id: UUID) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let registration = registrations[id] else { return }
        if registration.watch.finished || !registration.source.data.isDisjoint(with: [.delete, .rename]) {
            return stop(id)
        }
        registration.watch.look()
        // Retry a file caught half-written, provided nobody stopped this watch.
        if registrations[id]?.unreadable == true {
            queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.registrations[id]?.watch.look() }
        }
    }

    // MARK: following the sessions on the panel

    /// Follows the records of the sessions named, replacing whichever were followed before, and
    /// tells what each says of its permission prompt: `asking` when one is open (at once if it
    /// already is), `settled` once a prompt that was told of has gone and has stayed gone for a
    /// moment (the same second look as `PromptWatch`, so the gap between two prompts is not
    /// told as an answer), and `unknown` when a record that said a prompt was open has gone or
    /// can no longer be believed. Nothing is told of a session whose record never said a prompt
    /// was open, and nothing of one with no record that can be trusted: a file named for its
    /// process, whose process is running, which is the only one claiming the session.
    ///
    /// It is done with the system's own notices and no looking again and again: one on the
    /// folder, for records coming and going; one on each followed record's file, read when it
    /// changes; one on each followed session's process, for its going. Only a record that says
    /// a prompt is open is read on a timer as well, every half minute, so that such a claim
    /// can never outlive what it was made from. With no session named nothing at all is
    /// watched. `tell` is called on a queue of this object's own. Safe to call from any thread.
    public func follow(_ sessions: Set<String>, tell: @escaping @Sendable (String, PromptWord) -> Void) {
        queue.async { [self] in
            self.tell = tell
            wanted = sessions
            for (id, one) in followed where !sessions.contains(id) { drop(one, telling: false) }
            guard !sessions.isEmpty else {
                folderSource?.cancel()
                folderSource = nil
                return
            }
            watchFolder()
            scan()
        }
    }

    /// Reads one followed session's record again and tells what it says now, where there is
    /// something to tell: `asking` again if a prompt is open, even if that was told before.
    /// For whoever acted on something else in the meantime and needs the record's word afresh.
    public func look(_ sessionID: String) {
        queue.async { [self] in
            if let one = followed[sessionID] { look(one, again: true) } else if wanted.contains(sessionID) { scan() }
        }
    }

    /// What is being watched and how much reading it has taken, for the tests and for measuring.
    public var cost: (records: Int, folder: Bool, timer: Bool, scans: Int, looks: Int) {
        // A callback can ask for a measurement too. Never sync back onto its own queue.
        func measure() -> (Int, Bool, Bool, Int, Int) {
            dispatchPrecondition(condition: .onQueue(queue))
            return (followed.count, folderSource != nil, recheck != nil, scans, looks)
        }
        return DispatchQueue.getSpecific(key: onQueue) == true ? measure() : queue.sync(execute: measure)
    }

    private func watchFolder() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard folderSource == nil else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: queue)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source, self.folderSource === source else { return }
            // The folder itself taken away: whatever comes in its place is watched from the next look.
            if !source.data.isDisjoint(with: [.delete, .rename]) {
                source.cancel()
                self.folderSource = nil
            }
            self.scanSoon()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        folderSource = source
    }

    private func scanSoon() {
        guard !scanQueued else { return }
        scanQueued = true
        queue.asyncAfter(deadline: .now() + ClaudeSessionRecords.scanDelay) { [weak self] in
            guard let self else { return }
            self.scanQueued = false
            guard !self.wanted.isEmpty else { return }
            self.watchFolder()
            self.scan()
        }
    }

    /// Looks through the folder for the records of the sessions wanted. A session has a record
    /// when exactly one file claims it, is named for its own process, and that process runs.
    private func scan() {
        dispatchPrecondition(condition: .onQueue(queue))
        scans += 1
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.prefix(ClaudeSessionRecords.filesMost)
        var found: [String: [(file: URL, pid: Int32)]] = [:]
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true, values.isSymbolicLink != true,
                  let record = ClaudeSessionRecords.record(at: file), wanted.contains(record.sessionID),
                  file.deletingPathExtension().lastPathComponent == String(record.pid), isRunning(record.pid) else { continue }
            found[record.sessionID, default: []].append((file, record.pid))
        }
        for id in wanted {
            let claims = found[id] ?? []
            let one = claims.count == 1 ? claims[0] : nil
            if let had = followed[id] {
                if let one, one.file == had.file, one.pid == had.pid { continue }
                drop(had, telling: true)
            }
            if let one { attach(id, one.file, one.pid) }
        }
    }

    private func attach(_ sessionID: String, _ file: URL, _ pid: Int32) {
        let descriptor = open(file.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let one = Followed(sessionID: sessionID, file: file, pid: pid)
        let changes = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename], queue: queue)
        changes.setEventHandler { [weak self, weak one, weak changes] in
            guard let self, let one, let changes, self.followed[sessionID] === one else { return }
            // A file taken away or put under another name is no longer the one being written:
            // the folder is looked through again for whatever is the session's record now.
            if !changes.data.isDisjoint(with: [.delete, .rename]) {
                self.drop(one, telling: true)
                return self.scanSoon()
            }
            self.look(one, again: false)
        }
        changes.setCancelHandler { close(descriptor) }
        one.fileSource = changes
        // The session's process going is the end of anything its record said.
        one.stopWatchingExit = watchExit(pid, queue) { [weak self, token = one.token] in
            guard let self else { return }
            dispatchPrecondition(condition: .onQueue(self.queue))
            guard let one = self.followed[sessionID], one.token == token else { return }
            self.drop(one, telling: true)
        }
        followed[sessionID] = one
        changes.resume()
        look(one, again: false)
    }

    /// Stops following a record. If it had said a prompt was open, that can no longer be stood by.
    private func drop(_ one: Followed, telling: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard followed[one.sessionID] === one else { return }
        followed[one.sessionID] = nil
        one.fileSource?.cancel()
        one.fileSource = nil
        one.stopWatchingExit?()
        one.stopWatchingExit = nil
        if telling, one.claimed != nil { tell?(one.sessionID, .unknown) }
        one.claimed = nil
        tendRecheck()
    }

    /// The record may have changed. `again` tells of an open prompt even if it was told before.
    private func look(_ one: Followed, again: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard followed[one.sessionID] === one else { return }
        looks += 1
        guard let record = ClaudeSessionRecords.record(at: one.file) else {
            // Caught half written, most likely: read once more when the writing is done. A
            // record that still cannot be read says nothing, so nothing it said is stood by.
            guard !one.rereading else { return }
            one.rereading = true
            queue.asyncAfter(deadline: .now() + 0.05) { [weak self, id = one.sessionID, token = one.token] in
                guard let self, let one = self.followed[id], one.token == token else { return }
                one.rereading = false
                if ClaudeSessionRecords.record(at: one.file) != nil { return self.look(one, again: again) }
                if one.claimed != nil {
                    one.claimed = nil
                    self.tell?(one.sessionID, .unknown)
                    self.tendRecheck()
                }
            }
            return
        }
        // The file now speaks of another session (a new conversation in the same program), or
        // its process has gone: it is not this session's record any more.
        guard record.sessionID == one.sessionID, record.pid == one.pid, isRunning(one.pid) else {
            drop(one, telling: true)
            return scanSoon()
        }
        if record.status == "waiting" { one.askings += 1 }
        if record.isAsking {
            if one.claimed != record.statusSince || again {
                one.claimed = record.statusSince
                tell?(one.sessionID, .asking(record.statusSince))
                tendRecheck()
            }
            return
        }
        // Not asking for permission. If it was said to be, that is over once it has stayed so
        // for a moment: the next of several prompts opens within a few thousandths of a second
        // of the last being answered.
        guard one.claimed != nil, !one.confirming else { return }
        one.confirming = true
        let seen = one.askings
        let went = record.statusSince
        queue.asyncAfter(deadline: .now() + confirmSeconds) { [weak self, id = one.sessionID, token = one.token] in
            guard let self, let one = self.followed[id], one.token == token else { return }
            one.confirming = false
            guard one.askings == seen, one.claimed != nil, let now = ClaudeSessionRecords.record(at: one.file),
                  now.sessionID == one.sessionID, !now.isAsking else { return self.look(one, again: false) }
            one.claimed = nil
            self.tell?(one.sessionID, .settled(busy: now.status == "busy", at: went))
            self.tendRecheck()
        }
    }

    /// Keeps the half-minute timer going while any record says a prompt is open, and only then.
    private func tendRecheck() {
        let claiming = followed.values.contains { $0.claimed != nil }
        if claiming, recheck == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + recheckSeconds, repeating: recheckSeconds, leeway: .milliseconds(Int(recheckSeconds * 100)))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                for one in self.followed.values where one.claimed != nil { self.look(one, again: false) }
            }
            timer.resume()
            recheck = timer
        } else if !claiming, let timer = recheck {
            timer.cancel()
            recheck = nil
        }
    }
}
