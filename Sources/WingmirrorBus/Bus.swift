import Foundation

public struct BusConfig {
    /// Port on 127.0.0.1. Zero picks a free port.
    public var port: UInt16 = 7317
    /// How long a session's own permission request is held, for every agent but Claude Code
    /// when `claudeHoldSeconds` is set, and the most a question is held. It stays below the
    /// 600 s that Codex's hook is given and that an agent waits by default.
    public var mainHoldSeconds: TimeInterval = 590
    /// How long a subagent permission request (one carrying `agent_id`) is held.
    public var subagentHoldSeconds: TimeInterval = 30
    /// The same, where the owner can choose it: asked for each helper's request, so a change
    /// counts at once. Nil holds for `subagentHoldSeconds`. The prompt of a helper working in
    /// the background is not shown in the terminal until its request has been let go, so a
    /// longer hold keeps the panel in charge for longer and keeps the prompt from someone at
    /// the keyboard for as long.
    public var subagentHold: (() -> TimeInterval)?
    /// The most a Claude Code session's own permission request is held: what the app works out
    /// with `hold(underHookTimeout:)` from the timeout its installer writes for the
    /// PermissionRequest hook, so the two cannot drift apart. Nil holds for `mainHoldSeconds`.
    public var claudeHoldSeconds: TimeInterval?
    /// The timeout, in seconds, that the PermissionRequest hook has in Claude Code's settings
    /// on this Mac as they stand, or nil when that cannot be read. A connection made by an
    /// earlier version has a shorter one than this version writes, and Claude Code gives up on
    /// the request then whatever the bus would like, so no request is held past it: see
    /// `claudeHold`. The bus cannot look for itself, since the settings are the owner's. Asked
    /// when the bus is made and now and then after, never on the queue that answers requests.
    /// With no way to ask at all (nil here), requests are held for `claudeHoldSeconds`.
    public var claudeHookTimeout: (() -> TimeInterval?)?
    /// How much sooner than the hook's timeout the bus lets a request go, so that the answer
    /// "nobody decided" is the bus's own and is never Claude Code giving up first.
    public static let holdMargin: TimeInterval = 10
    /// What Claude Code waits for a hook that names no timeout, which is also what a
    /// connection is taken to have when its settings cannot be read.
    public static let defaultHookTimeout: TimeInterval = 600

    /// How long a request can be held under a hook timeout: the margin less, and never nothing.
    public static func hold(underHookTimeout timeout: TimeInterval) -> TimeInterval {
        max(1, timeout - holdMargin)
    }

    /// How long a Claude Code session's own request is held: the most this version would hold
    /// one, cut down to what the connection as installed allows. `asked` is whether there was
    /// any way to ask what is installed; with one, an answer of nil is taken as the default.
    public static func claudeHold(most: TimeInterval, asked: Bool, installedTimeout: TimeInterval?) -> TimeInterval {
        guard asked else { return most }
        return min(most, hold(underHookTimeout: installedTimeout ?? defaultHookTimeout))
    }
    public var tickSeconds: TimeInterval = 5
    /// The least time between two snapshots sent to the panel. Sessions report in several times a
    /// second between them; the panel gets the first change at once and the rest together.
    public var broadcastSeconds: TimeInterval = 0.1
    /// A running or idle session with no heartbeat for this long is marked stale.
    public var staleAfter: TimeInterval = 120
    /// A running or idle session with no heartbeat for this long is hidden.
    public var hideAfter: TimeInterval = 600
    /// A Codex session whose thread was shut down stays on the panel as idle for this long. The
    /// Codex app shuts a thread down soon after its turn ends, and opens it again when it is
    /// picked up, so an end there is rarely the end of the work.
    public var endedLingers: TimeInterval = 3600
    /// A Claude Code session that says it has ended is kept this long, in case it has not.
    public var endGrace: TimeInterval = 20
    /// A Claude Code session that is waiting for you, has nothing left that can be tapped, and has
    /// sent no heartbeat for this long is taken to have gone without saying so. Long, because
    /// Claude Code hides its status line while some prompts are open and may not run it then.
    public var waitingGoneAfter: TimeInterval = 6 * 3600
    public var now: () -> Date = { Date() }
    /// Folder holding the panel's web app (index.html, host.js, SDK, styles, fonts). Nil serves none.
    public var webRoot: URL?
    /// Folders of built-in widgets, one subfolder each.
    public var builtInWidgetRoots: [URL] = []
    /// Folders of the owner's own widgets, one subfolder each. A built-in widget wins a clash of ids.
    public var userWidgetRoots: [URL] = []
    /// Claude Code's transcript folder, normally ~/.claude/projects. Nil leaves token totals out.
    public var claudeTranscripts: URL?
    /// How often the transcripts are re-read for today's token totals.
    public var tokenScanSeconds: TimeInterval = 60
    /// Where the grants given to the owner's widgets are kept. Nil keeps them in memory.
    public var grantsURL: URL?
    /// Live app only. Refuse to reload a grant file left behind by a failed revocation.
    public var grantDefaults: UserDefaults?
    /// Proves a request comes from the app itself, not from the panel's page. Needed to grant a
    /// widget anything; nil means nothing can be granted.
    public var adminToken: String?
    /// Proves a request comes from the panel's own page. The app hands it to the page directly
    /// and it is never served, so another program on the Mac, an agent included, cannot answer a
    /// request or change a setting by calling the bus itself. Nil asks for no proof.
    public var panelToken: String?
    /// Runs one of the owner's own actions by its id, for the action grid, and returns what went
    /// wrong or nil. The actions are defined on the Mac, never by a widget or an agent; the bus
    /// only passes the id along. Nil means there are none.
    public var runOwnerAction: ((String) -> String?)?
    /// The folder the owner's logo is kept in, as `logo.png`, `.jpg`, `.jpeg`, `.svg` or `.webp`. The bar
    /// and the ambient page show it in place of the mark. Nil means there is never one.
    public var logoFolder: URL?
    /// Opens the Mac's file chooser for a logo, for the settings area on the panel, which cannot
    /// pick a file itself. Returns what went wrong or nil. Nil means this run keeps no logo.
    public var chooseLogo: (() -> String?)?
    /// Takes the owner's logo away, for the same row of the settings area. Returns what went
    /// wrong or nil. Nil means this run keeps no logo.
    public var removeLogo: (() -> String?)?
    /// The folder the owner's own pictures for agents are kept in, one to an agent and named for
    /// it: `claude.png`, `my-agent.svg`. A session card shows the picture in place of the agent's
    /// two letters. Nothing is ever put there by the app. Nil means there are none.
    public var agentIconsFolder: URL?
    /// How often the owner's widget folders are checked for changes.
    public var widgetWatchSeconds: TimeInterval = 2
    /// Where the display rules are persisted. Nil keeps them in memory.
    public var rulesURL: URL?
    /// How long a manual brightness or blank change keeps the rules from overriding it.
    public var manualOverrideSeconds: TimeInterval = 600
    /// Where the layout is persisted. Nil keeps it in memory.
    public var layoutURL: URL?
    /// Where the daily tally of requests and sessions is persisted. Nil keeps it in memory.
    public var tallyURL: URL?
    /// Where the list of sessions is kept from one run to the next, so that the panel is not
    /// empty after a restart until each session next says something. Nil keeps none.
    public var sessionsURL: URL?
    /// The least time between two looks at whether that list needs writing again. Sessions
    /// report in many times a second while they work; the file is written once for all of it.
    public var sessionsSaveSeconds: TimeInterval = 2
    /// How often the list is written again when all that has changed is when each session was
    /// last heard from, which is every few seconds for a session with a heartbeat.
    public var sessionsRefreshSeconds: TimeInterval = 30
    /// The source version, also read by tools/make-app.sh via the executable's --version.
    public static let defaultVersion = "1.1.0"
    public var version = BusConfig.defaultVersion
    /// Whether diagnostics are being recorded when the bus starts. `setDiagnostics` changes it.
    public var diagnostics = false
    /// Receives one line for each refused request. Claude Code ignores a non-2xx hook reply
    /// silently, so a refusal that is not logged looks like nothing happening.
    public var log: (String) -> Void = { _ in }
    /// Receives every hook request as it arrived (path, headers, body). Used to capture fixtures.
    public var capture: ((String, [String: String], Data) -> Void)?
    /// Runs the `open_terminal` action: session id, the agent's name, and its working directory.
    public var openTerminal: (String, String, String?) -> Void = { _, _, _ in }
    /// The same, for a caller that can use what is known of the session's terminal (`program`,
    /// `tty`, `session`, any of which may be missing) to bring its own window or tab forward.
    /// When set it is called in place of `openTerminal`.
    public var openSessionTerminal: ((String, String, String?, [String: String]) -> Void)?
    /// Runs the `end_session` action for a Claude Code session: its working directory, what is
    /// known of its terminal, and when the panel first heard from it. Stops the session's own
    /// process and says whether one was found. The time is there so that a card left behind by
    /// a session that has gone is never taken for a newer session in the same place: the
    /// process to stop must be older than the card.
    public var endSession: ((String?, [String: String], Date) -> Bool)?
    /// Words and phrases of the owner's own that make a command one to ask about on the panel,
    /// beside the list built in. Asked each time, so a change to them counts at once.
    public var riskyPhrases: (() -> [String])?
    /// Whether a Claude Code session's own program is still running, from its working directory
    /// and what is known of its terminal. Asked only of a session that has been silent in the
    /// middle of a turn, to tell one at work from one that went without saying so.
    public var sessionRunning: ((String?, [String: String]) -> Bool)?
    /// Says which agents have Wingmirror's hooks in place to reach this bus, by name: `claude`,
    /// `codex`, `copilot`, `cursor`, `grok-build`. The bus cannot look for itself, since the hooks live in the
    /// agents' own settings. An agent left out, and every agent when this is nil, is reported
    /// as not known. Asked when the bus is made and now and then after, never on the queue
    /// that answers requests.
    public var agentsInstalled: (() -> [String: Bool])?
    /// How often that is asked again.
    public var installedCheckSeconds: TimeInterval = 30
    /// The Claude Code sessions the Claude desktop app lists as its own on this Mac, by the id
    /// their hooks carry. A session it runs sends no status line and is stopped and started
    /// again between turns, so without this its card would go with every turn. The bus does
    /// not look for itself: the records are in the owner's home folder. Nil, and any session
    /// left out, means not known to it, and such a session is treated as any other. Asked when
    /// the bus is made and now and then after, never on the queue that answers requests.
    public var desktopSessions: (() -> [String: DesktopSession])?
    /// How often that is asked again.
    public var desktopCheckSeconds: TimeInterval = 30
    /// Watches for a Claude Code session's permission prompt being answered in the session
    /// itself, while the bus holds the request for it: the session's id, when the request was
    /// held, and what to call, once and from any thread, with when the prompt was answered.
    /// Returns what stops the watching, which the bus calls when the request is over however it
    /// ended. Claude Code sends no hook when a prompt is answered at the keyboard and leaves
    /// the held request open when the answer was yes, so without this the card goes on asking
    /// until the approved tool has finished. The bus does not look for itself: what there is
    /// to watch is in the owner's home folder. Must return at once. Nil watches nothing.
    public var watchPrompt: ((String, Date, @escaping @Sendable (Date) -> Void) -> (() -> Void))?
    /// Follows what Claude Code's own records say of the permission prompts of the sessions
    /// named, which are the Claude Code sessions the bus knows of; called again with the whole
    /// set whenever it changes, and with none when there are none. What is to be told, from any
    /// thread: the session's id, and that a prompt is open in it and since when, that the one
    /// told of has gone, or that the record which said so can no longer be believed. A session
    /// with a prompt open needs the owner whether or not the bus holds a request the panel can
    /// answer (the hold ran out, the request never came, the app was restarted meanwhile), and
    /// this is how the bus knows: see `Bus.heard(_:of:)`. The bus does not look for itself:
    /// the records are in the owner's home folder. Must return at once. Nil follows nothing,
    /// and every session is shown by what its hooks said alone.
    public var followPrompts: ((Set<String>, @escaping @Sendable (String, PromptWord) -> Void) -> Void)?
    /// Has one followed session's record read again and its word told afresh, for when the bus
    /// has acted on something else and what it last heard may be out of date. Must return at
    /// once. Nil with `followPrompts` set means only changes are ever told.
    public var lookAtPrompt: ((String) -> Void)?
    /// How long after a request of a session's own stops being held, other than by its hold
    /// running out, the record's earlier word that a prompt is open is left out of account,
    /// before the record is read again. The record says the prompt has gone a few hundredths
    /// of a second after the answer and the follower waits a fifth of a second to be sure, so
    /// without this a card would say "answer in the terminal" for that long after every answer.
    public var promptSettleSeconds: TimeInterval = 0.6

    public init() {}
}

/// Mutable state belongs to queue. Public operations enqueue their work, except
/// wants (its own lock) and the serialized start/stop pair. Disk scans and display
/// calls deliver values back to queue before touching the model.
public final class Bus: @unchecked Sendable {
    private let lifecycle = NSLock()
    private let config: BusConfig
    private let display: DisplayControlling
    private let queue = DispatchQueue(label: "wingmirror.bus")
    private let server: HTTPServer
    private var port: UInt16 = 0
    private var ticker: DispatchSourceTimer?

    private var sessions: [String: Session] = [:]
    private var pending: [String: Pending] = [:]
    private var resolved: [String: String] = [:]
    private var nextSequence = 0
    /// Each quota window is reported independently. Keep the expiry of an undated
    /// reading private, since it isn't a reset time reported by Claude.
    private struct QuotaReading: Equatable {
        let used: Double
        let reset: TimeInterval?
    }
    private struct QuotaWindow {
        let reading: QuotaReading
        let expiresAt: TimeInterval
        let raw: [String: Any]
    }
    private var rateLimits: [String: QuotaWindow] = [:]
    /// When a request of each session was last settled, to tell a late notice from a new prompt.
    private var settledAt: [String: Date] = [:]
    /// How long after a request is settled a notice that a prompt is open is taken to be about
    /// that request.
    static let lateNoticeSeconds: TimeInterval = 20

    /// The timeout the PermissionRequest hook has in Claude Code's settings, as last asked.
    private var hookTimeout: TimeInterval?
    private var hookTimeoutTimer: DispatchSourceTimer?
    /// The Claude Code sessions whose records were last asked to be followed.
    private var followedSessions: Set<String> = []
    /// For a session whose own request has just stopped being held: the moment it did. Word
    /// from its record of a prompt opened no later than that is left out of account until the
    /// record has been read again (`promptSettleSeconds`), since it most likely speaks of the
    /// prompt that was just answered.
    private var promptSetAside: [String: Date] = [:]

    /// The end of a session's id, enough to tell sessions apart in the trail.
    static func short(_ id: String) -> String { "…" + id.suffix(4) }

    /// One line of what happened to a request or a session's state, for working out afterwards
    /// why a card showed what it did. Tools and states only: never a command or a path.
    private func trail(_ line: String) { config.log(line) }

    /// When each quiet session's program was last looked for, and whether it was found.
    private var runningChecks: [String: (at: Date, running: Bool)] = [:]
    /// Said once: a Copilot permission request arrived in a shape that could not be read.
    private var copilotShapeLogged = false
    /// What each session last sent for each quota window, to tell news from repetition.
    private var lastLimits: [String: [String: QuotaReading]] = [:]
    private var layout: [String: Any] = ["pages": [Any]()]
    private var rules: [String: Any] = Bus.defaultRules
    /// Calls into the display happen here, never on the queue that answers requests.
    private let displayQueue = DispatchQueue(label: "wingmirror.display.calls")
    /// The panel as last read, for the snapshot and the rules.
    private var displayState: DisplayState?
    /// The fingerprint of each of the owner's widgets, as last seen.
    private var widgetSignatures: [String: String] = [:]
    /// Counts up whenever the set of widgets or a grant changes; the panel reloads when it does.
    private var widgetsVersion = 0
    /// Widget id to the fingerprint it was granted at and the actions granted.
    private var grants: WidgetGrants
    private var watchTimer: DispatchSourceTimer?
    /// The agents with an adapter of their own. Any other name is one that reports over the
    /// generic endpoint or the tools server, and counts as `other`.
    static let namedAgents = ["claude", "codex", "copilot", "cursor", "grok-build"]
    /// The name the app's setup window asks its test question under. Nothing else uses it.
    public static let setupAgent = "wingmirror-setup"
    /// Whether an agent's name is that of the setup window's own test and not an agent's. The
    /// test is shown on the panel like any question, so the owner can see it and answer it, but
    /// it is nobody's work: it is left out of the tally and the activity timeline, and the
    /// display rules take no notice of it.
    static func isSetupTest(_ agent: String) -> Bool { agent == setupAgent }
    /// Which of those have their hooks in place, as last asked. One not listed is not known.
    private var installed: [String: Bool] = [:]
    /// Which agents have been heard from since the bus started, `other` among them.
    private var heardFrom: [String: Date] = [:]
    /// The request being handled came by the endpoint any agent may use, not by an adapter.
    private var byGenericRoute = false
    private var installedTimer: DispatchSourceTimer?
    /// What the Claude desktop app lists as its own sessions, as last asked.
    private var desktop: [String: DesktopSession] = [:]
    private var desktopTimer: DispatchSourceTimer?
    /// Each day's requests, how they ended and the sessions heard from, for the last two weeks.
    private var tally = Tally()
    /// The day the tally was last looked at on, to notice midnight going by.
    private var tallyDay = ""
    /// Compare values first. Most ticks have nothing to write and need no JSON encoding.
    private var sessionsWritten: [SavedSession]?
    private var tallySnapshot: (day: String, value: [String: Any])?
    /// When that list was last compared with what is on disk, and when it was last written.
    private var sessionsLookedAt = DispatchTime(uptimeNanoseconds: 0)
    private var sessionsWrittenAt = DispatchTime(uptimeNanoseconds: 0)
    private var sessionsLookQueued = false
    private var stopped = false
    /// The actions that reach outside the panel. Built-in widgets may use them; anyone else's needs a grant.
    static let guardedActions = ["resolve_pending", "answer_pending", "open_terminal", "set_display", "run_action", "hide_session", "end_session"]
    private var manualUntil: Date?
    /// The rules, not a person, blanked the panel, so the rules may wake it.
    private var rulesBlanked = false
    private var ruleInFlight = false
    private var nextBlankAttempt: Date?
    private var lastBusy = Date.distantPast
    private var streams: [Int: HTTPConnection] = [:]
    private var files = StaticFiles()
    private let widgetQueue = DispatchQueue(label: "wingmirror.widgets", qos: .utility)
    private let scanQueue = DispatchQueue(label: "wingmirror.tokens", qos: .utility)
    private var scanner: TranscriptUsage?
    private var scanTimer: DispatchSourceTimer?
    private var tokens: [String: Any]?
    /// Each session's states through the day, for the activity timeline. Kept after a session ends.
    private var history: [String: History] = [:] {
        didSet { activitySnapshot = nil }
    }
    private var activitySnapshot: [[String: Any]]?
    private var historyOrder: [String] = []
    /// When each session entered the state it is in now.
    private var stateSince: [String: (state: String, since: Date)] = [:]
    private var lastStaleSignature = ""
    /// Which agent the hook being handled came from. Claude Code's, Codex's and GitHub Copilot's
    /// hooks carry the same events in the same shape, so one set of handlers serves them all.
    private var speaker = "claude"
    /// Codex has reported through its hooks, so its older turn-ended notice is no longer needed.
    private var codexHooksSeen = false
    /// Topics supplied from outside the bus (system figures, git state, the action grid's buttons),
    /// each as its latest value. They ride in the snapshot under `extras`.
    private var extras: [String: Any] = [:]
    private var publishedBytes: [String: Data] = [:]
    /// Notes an agent has put on the panel, by agent and the id it gave. They carry text and a
    /// figure, never anything that can be pressed.
    private var cards: [String: Card] = [:]
    /// When each agent last posted a card, to keep one from flooding the panel.
    private var cardPosts: [String: [Date]] = [:]
    private let wantedLock = NSLock()
    private var wanted: Set<String> = []
    /// Which logo file is there and when it was last changed, or nil when there is none.
    private var logoVersion: String?
    /// Which agents have a picture of the owner's, each with a stamp that changes when its file does.
    private var agentIconVersions: [String: String] = [:]
    private var lastBroadcast = DispatchTime(uptimeNanoseconds: 0)
    private var broadcastQueued = false
    /// Action ids in the order they were settled, so the record of old ones can be dropped.
    private var resolvedOrder: [String] = []
    /// Whether diagnostics are being recorded. Off, nothing below is touched.
    private var diagnostics = false
    /// Hook requests heard, and requests of any kind refused, since the last health line.
    private var hooksHeard = 0
    private var requestsRefused = 0
    /// How many more lines the panel may write just now, and when that was last worked out.
    private var noteAllowance = Bus.noteBurst
    private var noteAllowanceAt = Date.distantPast
    private var notesDropped = 0
    /// The same for the app's own lines, one of which is written for each touch: a controller
    /// that chatters must not fill the log either.
    private var ownAllowance = Bus.ownBurst
    private var ownAllowanceAt = Date.distantPast
    private var ownDropped = 0
    static let ownBurst = 60.0
    static let ownPerSecond = 4.0
    /// The panel may write this many lines at once, and this many a second from then on, so a
    /// page that will not stop cannot fill the log.
    static let noteBurst = 30.0
    static let notesPerSecond = 2.0
    static let noteBodyLimit = 4096
    static let noteTextLimit = 200
    /// The kinds of line the panel's page may write. The rest are the app's own.
    static let panelNoteKinds: Set<String> = ["tap", "action", "again", "error", "widget", "page"]

    private static var defaultRules: [String: Any] { [
        "calm_brightness": NSNull(),
        "attention_brightness": NSNull(),
        "wake_on_attention": false,
        "blank_after_idle_minutes": NSNull(),
        "schedule": NSNull(),
        // How the rules blank the panel: "standby" is fully dark, "blank" can be woken by a touch.
        "blank_mode": "standby",
    ] }

    public init(config: BusConfig = BusConfig(), display: DisplayControlling = StubDisplay()) {
        self.config = config
        self.grants = WidgetGrants(url: config.grantsURL, defaults: config.grantDefaults)
        self.display = display
        self.server = HTTPServer(queue: queue)
        self.files = StaticFiles(webRoot: config.webRoot, builtInRoots: config.builtInWidgetRoots)
        self.diagnostics = config.diagnostics
        if let url = config.rulesURL, let data = try? Data(contentsOf: url),
           let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (key, value) in saved where rules[key] != nil && Bus.ruleProblem(key, value) == nil { rules[key] = value }
        }
        lastBusy = config.now()
        if let url = config.layoutURL, let data = try? Data(contentsOf: url),
           let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            layout = saved
        }
        installed = (config.agentsInstalled?() ?? [:]).filter { Bus.namedAgents.contains($0.key) }
        desktop = config.desktopSessions?() ?? [:]
        if let url = config.tallyURL { tally = Tally(data: try? Data(contentsOf: url)) }
        tally.prune(config.now())
        tally.unsaved = false
        tallyDay = Tally.day(config.now())
        hookTimeout = config.claudeHookTimeout?()
        if let url = config.sessionsURL { restore(SavedSession.read(try? Data(contentsOf: url))) }
    }

    /// Starts listening on 127.0.0.1 and returns the port in use.
    @discardableResult
    public func start() throws -> UInt16 {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        guard queue.sync(execute: { port == 0 && !stopped }) else { throw HTTPServerError.startFailed("bus already started or stopped") }
        server.onRequest = { [weak self] request, connection, respond in
            guard let self, self.port != 0, !self.stopped else { return respond(.empty(503)) }
            self.route(request, connection, respond)
        }
        server.onUpgrade = { [weak self] request in
            guard let self, self.port != 0, !self.stopped else { return .empty(503) }
            if let refusal = self.refuseHost(request) ?? self.refuseOrigin(request) ?? self.refuseStranger(request) { return refusal }
            return request.path == "/api/stream" ? nil : .error(404, "not_found")
        }
        server.onWebSocketOpen = { [weak self] connection in
            guard let self else { return }
            self.streams[connection.id] = connection
            self.server.sendText(connection, self.frame(["type": "snapshot", "state": self.snapshot()]))
        }
        server.onClose = { [weak self] connection in self?.connectionClosed(connection) }
        let bound = try server.start(port: config.port)
        queue.sync { startServices(on: bound) }
        return bound
    }

    private func startServices(on bound: UInt16) {
        dispatchPrecondition(condition: .onQueue(queue))
        port = bound
        let roots = config.userWidgetRoots
        let builtIns = Set(files.builtIns.map(\.id))
        files.custom = StaticFiles.read(roots, builtIn: false, excluding: builtIns)
        widgetSignatures = Self.revisions(files.custom)
        grants.revokeChanged(widgetSignatures)
        noteFollowed()
        _ = noteLogo()
        _ = noteAgentIcons()
        noteWanted()
        display.onChange = { [weak self] in self?.refreshDisplay() }
        refreshDisplay()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + config.tickSeconds, repeating: config.tickSeconds)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        ticker = timer

        if !config.userWidgetRoots.isEmpty {
            // File reads stay off the request queue. Publish the complete set
            // together so a changed script never inherits the old grants.
            let watch = DispatchSource.makeTimerSource(queue: widgetQueue)
            watch.schedule(deadline: .now() + config.widgetWatchSeconds, repeating: config.widgetWatchSeconds)
            watch.setEventHandler { [weak self] in
                let widgets = StaticFiles.read(roots, builtIn: false, excluding: builtIns)
                self?.queue.async { [weak self] in self?.widgetsSeen(widgets) }
            }
            watch.resume()
            watchTimer = watch
        }

        if let look = config.agentsInstalled {
            // Off the bus queue: it reads the agents' own settings files.
            let check = DispatchSource.makeTimerSource(queue: scanQueue)
            check.schedule(deadline: .now() + config.installedCheckSeconds, repeating: config.installedCheckSeconds)
            check.setEventHandler { [weak self] in
                let found = look().filter { Bus.namedAgents.contains($0.key) }
                self?.queue.async { [weak self] in
                    guard let self, !self.stopped, found != self.installed else { return }
                    self.installed = found
                    self.changed()
                }
            }
            check.resume()
            installedTimer = check
        }

        if let look = config.claudeHookTimeout {
            // Off the bus queue: it reads Claude Code's settings file.
            let check = DispatchSource.makeTimerSource(queue: scanQueue)
            check.schedule(deadline: .now() + config.installedCheckSeconds, repeating: config.installedCheckSeconds)
            check.setEventHandler { [weak self] in
                let found = look()
                self?.queue.async { [weak self] in
                    guard let self, !self.stopped, found != self.hookTimeout else { return }
                    self.trail("the Claude Code connection now waits \(found.map { "\(Int($0))s" } ?? "an unknown time") for a request: requests are held \(Int(BusConfig.claudeHold(most: self.config.claudeHoldSeconds ?? self.config.mainHoldSeconds, asked: true, installedTimeout: found)))s")
                    self.hookTimeout = found
                }
            }
            check.resume()
            hookTimeoutTimer = check
        }

        if let look = config.desktopSessions {
            // Off the bus queue: it reads the desktop app's files.
            let check = DispatchSource.makeTimerSource(queue: scanQueue)
            check.schedule(deadline: .now() + config.desktopCheckSeconds, repeating: config.desktopCheckSeconds)
            check.setEventHandler { [weak self] in
                let found = look()
                self?.queue.async { [weak self] in
                    guard let self, !self.stopped, found != self.desktop else { return }
                    self.desktop = found
                    for (id, session) in self.sessions where self.desktopKeeps(session) { self.sessions[id]?.fromDesktop = true }
                    self.changed()
                }
            }
            check.resume()
            desktopTimer = check
        }

        if let transcripts = config.claudeTranscripts {
            // Off the bus queue: the first read of a day's transcripts can take a few seconds.
            let scanner = TranscriptUsage(root: transcripts, now: config.now)
            self.scanner = scanner
            let scan = DispatchSource.makeTimerSource(queue: scanQueue)
            scan.schedule(deadline: .now(), repeating: config.tokenScanSeconds)
            scan.setEventHandler { [weak self] in
                let totals = scanner.scan()
                self?.queue.async { [weak self] in self?.store(totals) }
            }
            scan.resume()
            scanTimer = scan
        }
    }

    /// Count only the sessions shown on the panel. The menu does not need a
    /// serialised copy of every activity, prompt and file edit to draw its dot.
    public func waitingCount(_ reply: @escaping @Sendable (Int) -> Void) {
        queue.async { [self] in
            let now = config.now()
            let count = sessions.values.filter {
                Bus.waitingStates.contains($0.state) && !Bus.isSetupTest($0.agent) && !isHidden($0, now) && !isPutAway($0)
            }.count
            reply(count)
        }
    }

    /// Whether any widget on any page of the layout shows this topic. What supplies a topic from
    /// outside asks before doing its work, so nothing is sampled, and no command is run, for a
    /// figure nobody is showing. Safe to call from any thread.
    public func wants(_ topic: String) -> Bool {
        wantedLock.lock()
        defer { wantedLock.unlock() }
        return wanted.contains(topic)
    }

    /// Works out afresh which topics the widgets in the layout list. Called when the layout or
    /// the set of widgets changes.
    private func noteWanted() {
        var listed: [String: [String]] = [:]
        for widget in files.widgets { listed[widget.id] = (widget.manifest["data"] as? [String]) ?? [] }
        var topics = Set<String>()
        // The ambient page is a page like the others for this: a widget placed only there is shown.
        var pages = (layout["pages"] as? [[String: Any]]) ?? []
        if let ambient = layout["ambient"] as? [String: Any] { pages.append(ambient) }
        for page in pages {
            for slot in (page["widgets"] as? [[String: Any]]) ?? [] {
                if let id = slot["widget"] as? String { topics.formUnion(listed[id] ?? []) }
            }
        }
        wantedLock.lock()
        wanted = topics
        wantedLock.unlock()
    }

    /// Sets the latest value of a topic that comes from outside the bus, or removes it with nil.
    /// Nothing is sent when the value is what it already was. Safe to call from any thread.
    public func publish(_ topic: String, _ value: Any?) {
        // Freeze caller-owned Foundation objects before the queue hop. Compare
        // against the last encoding so an unchanged sample needs no decoding.
        let bytes: Data?
        if let value {
            guard JSONSerialization.isValidJSONObject([value]),
                  let data = try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys]) else { return }
            bytes = data
        } else { bytes = nil }
        queue.async { [weak self] in
            guard let self, !self.stopped, self.publishedBytes[topic] != bytes else { return }
            self.publishedBytes[topic] = bytes
            self.extras[topic] = bytes.flatMap { (try? JSONSerialization.jsonObject(with: $0) as? [Any])?.first }
            self.changed()
        }
    }

    // MARK: diagnostics

    /// Switches the recording of diagnostics on or off. The panel hears of it with the next
    /// snapshot, so nothing has to be loaded again. Safe to call from any thread.
    public func setDiagnostics(_ on: Bool) {
        queue.async { [weak self] in
            guard let self, self.diagnostics != on else { return }
            self.diagnostics = on
            self.hooksHeard = 0
            self.requestsRefused = 0
            self.notesDropped = 0
            self.noteAllowance = Bus.noteBurst
            self.ownDropped = 0
            self.ownAllowance = Bus.ownBurst
            self.changed()
        }
    }

    /// Writes one line of diagnostics from the app itself, if they are being recorded.
    /// Safe to call from any thread.
    public func note(_ kind: String, _ text: String) {
        queue.async { [weak self] in
            guard let self, self.diagnostics else { return }
            let now = self.config.now()
            self.ownAllowance = min(Bus.ownBurst, self.ownAllowance + max(0, now.timeIntervalSince(self.ownAllowanceAt)) * Bus.ownPerSecond)
            self.ownAllowanceAt = now
            guard self.ownAllowance >= 1 else {
                self.ownDropped += 1
                return
            }
            if self.ownDropped > 0 {
                self.config.log("diag dropped \(self.ownDropped) line\(self.ownDropped == 1 ? "" : "s") from the app: they came too fast")
                self.ownDropped = 0
            }
            self.ownAllowance -= 1
            self.config.log("diag \(kind) \(text)")
        }
    }

    /// The bus's share of the once-a-minute line: how many streams are connected, how many hook
    /// requests arrived and how many requests were refused since it was last asked, and how
    /// many sessions and open requests it holds. Safe to call from any thread.
    public func diagnosticsHealth(_ done: @escaping @Sendable (String) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let streams = self.streams.count
            let text = "\(streams) stream\(streams == 1 ? "" : "s"), \(self.hooksHeard) hook requests, \(self.requestsRefused) refused, \(self.sessions.count) sessions, \(self.pending.values.filter(\.live).count) waiting"
            self.hooksHeard = 0
            self.requestsRefused = 0
            done(text)
        }
    }

    /// One line as it will be written: on one line, with nothing in it that is not printable, and cut.
    static func noteText(_ value: Any?, limit: Int = Bus.noteTextLimit) -> String? {
        guard let raw = value as? String else { return nil }
        let clean = String(String.UnicodeScalarView(raw.unicodeScalars.map { $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}" ? " " : $0 }))
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : String(clean.prefix(limit))
    }

    /// Lines from the panel's page: what a tap landed on and what came of it, an error in the
    /// page or a widget, a widget's own note. `{"lines": [{"kind": "tap", "text": "…"}]}`.
    /// Refused while diagnostics are off, and when the lines come faster than a person could
    /// make them.
    private func panelNotes(_ request: HTTPRequest, _ respond: HTTPServer.Respond) {
        guard diagnostics else { return respond(.error(409, "diagnostics_off")) }
        guard request.body.count <= Bus.noteBodyLimit else { return respond(.error(413, "too_large")) }
        guard let lines = object(request)?["lines"] as? [Any] else { return respond(.error(400, "lines_must_be_a_list")) }
        let now = config.now()
        noteAllowance = min(Bus.noteBurst, noteAllowance + max(0, now.timeIntervalSince(noteAllowanceAt)) * Bus.notesPerSecond)
        noteAllowanceAt = now
        var written = 0
        for line in lines {
            guard let line = line as? [String: Any], let kind = line["kind"] as? String, Bus.panelNoteKinds.contains(kind), let text = Bus.noteText(line["text"]) else { continue }
            guard noteAllowance >= 1 else {
                notesDropped += 1
                continue
            }
            if notesDropped > 0 {
                config.log("diag dropped \(notesDropped) line\(notesDropped == 1 ? "" : "s") from the panel: they came too fast")
                notesDropped = 0
            }
            noteAllowance -= 1
            written += 1
            config.log("diag \(kind) \(text)")
        }
        respond(.json(200, ["written": written]))
    }

    public func stop() {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        queue.sync {
            guard !stopped else { return }
            grants.retry()
            ticker?.cancel()
            ticker = nil
            scanTimer?.cancel()
            scanTimer = nil
            watchTimer?.cancel()
            watchTimer = nil
            installedTimer?.cancel()
            installedTimer = nil
            desktopTimer?.cancel()
            desktopTimer = nil
            hookTimeoutTimer?.cancel()
            hookTimeoutTimer = nil
            // Nothing is followed once the bus has stopped.
            if !followedSessions.isEmpty {
                followedSessions = []
                config.followPrompts?([]) { _, _ in }
            }
            for action in Array(pending.values) { clear(action, outcome: "shutdown") }
            saveTally()
            writeSessions(last: true)
            stopped = true
            server.stop()
        }
    }

    // MARK: model

    /// Session ids in the generic API are local to each integration. The name cannot
    /// contain a slash, so even an external id with slashes has only one interpretation.
    static func genericID(_ agent: String, _ external: String) -> String { "agent/\(agent)/\(external)" }
    static func isGenericID(_ id: String) -> Bool { id.hasPrefix("agent/") }
    // Grok Build may share a workspace and source ID with another terminal integration.
    private static func isReservedID(_ id: String) -> Bool { isGenericID(id) || id.hasPrefix("grok-build/") }

    private struct Session {
        let id: String
        var agent: String
        var generic: Bool { Bus.isGenericID(id) }
        var claudeCode: Bool { !generic && agent == "claude" }
        var externalID: String { generic ? String(id.unicodeScalars.dropFirst(Bus.genericID(agent, "").count)) : id }
        // A caller with no project used to show its own id. Keep the routing prefix off the glass.
        var project: String? { cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? (generic ? externalID : nil) }
        var cwd: String?
        var model: String?
        var state: String
        var contextPct: Double?
        var lastTool: (tool: String, summary: String)?
        /// The last few tools the session itself finished, oldest first, and among them what
        /// the owner decided on the panel.
        var recentTools: [Recent] = []
        /// Context use each time it moved by a point or more, oldest first, for a small chart.
        var contextHistory: [Double] = []
        /// The tools the session itself has started and not yet finished, oldest first. Several
        /// can run at once.
        var running: [(id: String?, tool: String, summary: String, since: Date)] = []
        /// This session reports its tools as they start, so `running` can be trusted to say
        /// whether anything is still in hand.
        var reportsStarts = false
        /// The agent says when the session starts and ends but sends no heartbeat between, so
        /// silence does not mean it has gone.
        var keepsQuiet = false
        /// A status line has been heard from it: it runs in a terminal and has a heartbeat.
        var hasStatusLine = false
        /// The Claude desktop app has been seen to list it as one of its own. Such a session is
        /// kept between its turns, and goes when the desktop app no longer lists it.
        var fromDesktop = false
        /// It was at work, or waiting on a request, when an earlier run of the app stopped, and
        /// no hook of its own has been heard since. What it is doing now is not known.
        var interrupted = false
        /// Claude Code's own record of the session says a permission prompt is open in it, and
        /// has been since this time: it needs the owner at its own prompt, whether or not the
        /// panel holds a request it can answer. Nil when the record does not say so, when it
        /// cannot be trusted, and for every other agent. See `heard(_:of:)`.
        var promptOpen: Date?
        /// When the agent said the session had ended, for one that is kept a while after.
        var endedAt: Date?
        /// When the agent last said a turn of this session had ended. A turn can end without the
        /// state changing (one more reply from a session already done), so it is kept by itself.
        var turnEndedAt: Date?
        /// How long it is kept after that, when not the usual time.
        var endLingers: TimeInterval?
        /// The owner took the card off the panel while the session was in this state. It stays
        /// off until the session does something else or asks for something.
        var putAwayIn: String?
        /// Helpers the session has handed work to, by their id: the tool each last started, and
        /// when it finished if it has. One that has been quiet a while is taken to be done.
        var helpers: [String: (tool: String, summary: String, since: Date, done: Date?)] = [:]
        /// The terminal the session runs in, as its status line reported it: `program`, `tty`, `session`.
        var terminal: [String: String] = [:]
        var costUSD: Double?
        var linesAdded: Int?
        var linesRemoved: Int?
        var startedAt: Date
        var updatedAt: Date
        var lastHeartbeat: Date
    }

    /// One line of a session's recent list: a tool it finished, or what the owner decided on
    /// the panel about one it asked for.
    private struct Recent {
        var tool: String
        var summary: String
        var at: Date
        /// For a decision: `approved`, `denied` or `answered`. Nil for a tool that finished.
        var outcome: String?
        /// For a question that was answered, the answer chosen.
        var answer: String?

        func json(_ stamp: (Date) -> String) -> [String: Any] {
            guard let outcome else { return ["kind": "tool", "tool": tool, "summary": summary, "at": stamp(at)] }
            return ["kind": "decision", "outcome": outcome, "tool": tool, "summary": summary, "answer": answer ?? NSNull(), "at": stamp(at)]
        }
    }

    private final class Pending {
        let id: String
        let sessionID: String
        let call: ToolCall
        var agentID: String? { call.helper }
        var tool: String { call.tool }
        let summary: String
        /// Everything there is to read before approving, and whether it had to be cut.
        let detail: String
        let truncated: Bool
        let createdAt: Date
        let expiresAt: Date
        var connectionID: Int
        let sequence: Int
        let respond: HTTPServer.Respond
        /// Builds the reply body for a tapped decision, in the shape the asking agent expects.
        let decision: (String) -> [String: Any]
        var timeout: DispatchWorkItem?
        /// False once the held request has been answered or lost. The record is kept so the
        /// keyboard answer can still be matched, but it can no longer be tapped.
        var live = true
        /// For a question, the answers the owner may choose among; empty for a permission request.
        var choices: [String] = []
        /// All widgets must respect this limit, even those that offer one-tap file approvals.
        var canApprove: Bool { live && choices.isEmpty && !truncated }
        /// The agent asked of its own accord and nothing holds it to the answer: there is no
        /// hook behind the request, only the agent's word that it will wait and obey.
        var advisory = false
        /// Other held requests asking the very same thing at the same time. Codex runs its
        /// permission hook twice for one request; both get the one answer.
        var also: [(connectionID: Int, respond: HTTPServer.Respond)] = []
        /// When the held request ended without an answer, if it did.
        var lapsedAt: Date?
        /// Whether it is one of the day's requests for the tally. The setup window's test is not.
        var counted = true
        /// Stops the watch for the prompt behind it being answered in the session itself, if
        /// there is one. Called whenever the record is dropped.
        var stopWatching: (() -> Void)?

        init(id: String, sessionID: String, call: ToolCall, summary: String, detail: String, truncated: Bool,
             createdAt: Date, expiresAt: Date, connectionID: Int, sequence: Int, respond: @escaping HTTPServer.Respond,
             decision: @escaping (String) -> [String: Any]) {
            self.createdAt = createdAt
            self.id = id
            self.sessionID = sessionID
            self.call = call
            self.summary = summary
            self.detail = detail
            self.truncated = truncated
            self.expiresAt = expiresAt
            self.connectionID = connectionID
            self.sequence = sequence
            self.respond = respond
            self.decision = decision
        }
    }

    private struct Card {
        let key: String
        let agent: String
        var sessionID: String?
        var title: String
        var text: String
        var progress: Double?
        let createdAt: Date
        var updatedAt: Date
        var expiresAt: Date
    }

    private struct History {
        var project: String?
        var agent: String
        var segments: [(state: String, from: Date)]
    }

    private func store(_ totals: TokenTotals) {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let next: [String: Any] = ["day": formatter.string(from: config.now()), "estimate": true, "agents": ["claude": totals.json]]
        if let tokens, NSDictionary(dictionary: tokens).isEqual(to: next) { return }
        tokens = next
        changed()
    }

    private static let waitingStates: Set<String> = ["waiting_permission", "needs_input"]

    private let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func stamp(_ date: Date) -> String { iso.string(from: date) }

    /// Which Notification types move a session, and where. Any other type leaves the state alone.
    private static let notificationStates: [String: String] = [
        "permission_prompt": "waiting_permission",
        "idle_prompt": "idle",
        "agent_needs_input": "needs_input",
        "elicitation_dialog": "needs_input",
        "agent_completed": "completed",
    ]

    /// The most a request's short text runs to: what a card shows before the request is opened.
    static let summaryLimit = 2000

    /// The most of a request that is sent to be read before approving: a dozen or so pages when it
    /// is opened across the whole Agents widget. Anything longer is cut and flagged, and the panel
    /// will not offer Approve for a request it cannot show in full.
    static let detailLimit = 20_000

    /// Bash shows the command, Edit and Write the file path, everything else the tool name.
    static func summary(tool: String, input: [String: Any]?) -> String {
        describe(tool: tool, input: input).summary
    }

    /// A request as the panel shows it: `summary` is the short text for a card, `detail` everything
    /// there is to read before approving, and `truncated` says that `detail` had to be cut.
    ///
    /// Bash: the command, under a first line `# ` and the agent's own description of it when it
    /// gave one. Edit: the file path, then the text taken out on lines starting `- ` and the text
    /// put in on lines starting `+ `. Write: the file path, then the content. Anything else, or
    /// one of those without the fields it should have: the tool name, then its input as JSON.
    static func describe(tool: String, input: [String: Any]?) -> (summary: String, detail: String, truncated: Bool) {
        let path = input?["file_path"] as? String
        // A command line, whatever the agent calls the tool that runs it, and whether it is
        // given whole or as its words.
        let line = (input?["command"] as? String) ?? (input?["command"] as? [String])?.joined(separator: " ")
        let runs = tool == "Bash" || (line != nil && tool != "Edit" && tool != "Write")
        let short: String
        switch tool {
        case _ where runs: short = line ?? tool
        case "Edit", "Write": short = path ?? tool
        default: short = tool
        }

        var full: String?
        switch tool {
        case _ where runs:
            if let command = line {
                let said = ((input?["description"] as? String) ?? "")
                    .split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                full = said.isEmpty ? command : "# \(said)\n\(command)"
            }
        case "Edit":
            if let path, let old = input?["old_string"] as? String, let new = input?["new_string"] as? String {
                let marked = { (text: String, mark: String) in text.isEmpty ? [] : text.components(separatedBy: "\n").map { mark + $0 } }
                let everywhere = (input?["replace_all"] as? Bool) == true ? ["every occurrence"] : []
                full = ([path] + everywhere + marked(old, "- ") + marked(new, "+ ")).joined(separator: "\n")
            }
        case "Write":
            if let path, let content = input?["content"] as? String { full = path + "\n" + content }
        default: break
        }

        let detail = full ?? {
            // Sorted keys, so the same input always reads the same way.
            guard let input, !input.isEmpty, JSONSerialization.isValidJSONObject(input),
                  let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                  let json = String(data: data, encoding: .utf8) else { return tool }
            return tool + "\n" + json
        }()
        let cut = detail.count > detailLimit
        return (String(short.prefix(summaryLimit)), cut ? String(detail.prefix(detailLimit)) : detail, cut)
    }

    /// Finds or creates a session and marks it as heard from. `initial` is the state a new one starts in.
    private func touch(_ id: String, agent: String, cwd: String?, initial: String = "running") -> Session {
        let now = config.now()
        var session = sessions[id] ?? Session(id: id, agent: agent, cwd: cwd, model: nil, state: initial,
                                              contextPct: nil, startedAt: now, updatedAt: now, lastHeartbeat: now)
        if let cwd { session.cwd = cwd }
        session.updatedAt = now
        session.lastHeartbeat = now
        // Anything heard from a session means it has not ended, whatever was said before.
        session.endedAt = nil
        session.endLingers = nil
        session.interrupted = false
        heard(agent)
        if !Bus.isSetupTest(session.agent) {
            // Tallies are already split by agent. Preserve existing counts for custom
            // agents and keep generic reports under a built-in name apart from its hooks.
            tally.saw(session: Bus.namedAgents.contains(agent) ? id : session.externalID, agent: session.agent, at: now)
        }
        if desktopKeeps(session) { session.fromDesktop = true }
        return session
    }

    /// A Claude Code session the Claude desktop app runs, lists, and has not archived. The
    /// desktop app stops such a session's program a couple of minutes after each turn and
    /// starts it again, under the same id, for the next, and it sends no status line, so
    /// neither its silence nor word of its end means it is over. Nothing a hook carries says
    /// which program started a session, so the desktop app's own list is what tells one from
    /// a run with no terminal that really has finished (`claude -p`, a script). A session
    /// that has sent a status line runs in a terminal, whatever that list says, and is never
    /// one of these.
    private func desktopKeeps(_ session: Session) -> Bool {
        session.claudeCode && !session.hasStatusLine && desktop[session.id]?.archived == false
    }

    /// Notes that an agent has been heard from. It stays noted after its sessions have gone.
    /// It goes by the way the word came, not the name it came under: only an agent's own
    /// adapter counts for that agent, and whatever uses the endpoint open to any agent is
    /// `other`, even when it gives one of their names (the tools server takes its name from
    /// the program that started it, which can be one of the named agents).
    private func heard(_ agent: String) {
        heardFrom[Bus.namedAgents.contains(agent) && !byGenericRoute ? agent : "other"] = config.now()
    }

    /// Setup needs only the event times from this run. Restored sessions leave this empty.
    public func latestAgentEvents(_ receive: @escaping @MainActor @Sendable ([String: Date]) -> Void) {
        queue.async { [weak self] in
            guard let events = self?.heardFrom else { return }
            DispatchQueue.main.async { receive(events) }
        }
    }

    /// What is known of each agent's connection, as two separate facts. `installed`: whether
    /// its hooks are in place, as the app last found them, or null where nobody can say, which
    /// is always so for `other`. `seen`: whether anything has been heard from it since the bus
    /// started. Neither is proof the agent can reach the bus at this moment.
    private func connections() -> [String: Any] {
        var out: [String: Any] = [:]
        for agent in Bus.namedAgents + ["other"] {
            out[agent] = ["installed": installed[agent].map { $0 as Any } ?? NSNull(), "seen": heardFrom[agent] != nil] as [String: Any]
        }
        return out
    }

    /// A Claude Code session in the middle of a turn. It can be silent for a long while and be
    /// hard at work: thinking, or waiting on helpers that report under names of their own. That
    /// is the likeliest reason a card went while its session worked (18 Nov), though which of
    /// the two reasons it was has not been established. Its hooks say when the turn stops and
    /// when the session ends, so silence before either is not taken for its going. Only for a
    /// session whose hooks have been heard; one known by its status line alone has no way to
    /// say it stopped.
    private func isMidTurn(_ session: Session) -> Bool {
        session.claudeCode && session.state == "running" && session.reportsStarts
    }

    /// Whether the session's own program is still there, asked at most once a minute. Nil when
    /// nobody can say.
    private func stillRunning(_ session: Session, _ now: Date) -> Bool? {
        guard let look = config.sessionRunning else { return nil }
        if let last = runningChecks[session.id], now.timeIntervalSince(last.at) < 60 { return last.running }
        let running = look(session.cwd, session.terminal)
        runningChecks[session.id] = (now, running)
        if runningChecks.count > 200 { runningChecks = runningChecks.filter { sessions[$0.key] != nil } }
        return running
    }

    /// A session that has gone quiet is dropped. One that is waiting for you is kept however
    /// quiet it is, with one exception: Claude Code's status line is a heartbeat, so a Claude Code
    /// session that has been silent for six hours (`waitingGoneAfter`) with nothing left to tap
    /// was closed or killed before it could say it had ended.
    private func isHidden(_ session: Session, _ now: Date) -> Bool {
        let silence = now.timeIntervalSince(session.lastHeartbeat)
        if let ended = session.endedAt { return now.timeIntervalSince(ended) >= (session.endLingers ?? config.endedLingers) }
        // A session that went quiet in the middle of a turn is either hard at work or gone
        // without a word: its terminal closed, or it crashed. Whoever can look says which.
        if isMidTurn(session), silence >= config.hideAfter, stillRunning(session, now) == false { return true }
        // One that reports its own end is kept through its silences, and so is one in the middle
        // of a turn, but not for ever: an end that never came (the app was force-quit) is
        // assumed after a day.
        if session.keepsQuiet || isMidTurn(session) { return silence >= 86_400 }
        // One of the desktop app's sessions, between turns: it goes when the desktop app has
        // archived it or no longer lists it, and otherwise after as long a silence as a
        // session that is waiting is allowed.
        if session.fromDesktop, !Bus.waitingStates.contains(session.state) {
            return !desktopKeeps(session) || silence >= config.waitingGoneAfter
        }
        guard Bus.waitingStates.contains(session.state) else { return silence >= config.hideAfter }
        // Nor is it gone while its own record, which goes with its process, says it is asking.
        return session.claudeCode && silence >= config.waitingGoneAfter && session.promptOpen == nil
            && !pending.values.contains { $0.live && $0.sessionID == session.id }
    }

    /// A card the owner took off the panel stays off while the session is as it was then.
    private func isPutAway(_ session: Session) -> Bool {
        session.putAwayIn == session.state && !pending.values.contains { $0.sessionID == session.id }
    }

    /// Forgets the sessions that have gone quiet, so they stop counting as work for the display
    /// rules and their line on the activity timeline ends. A heartbeat brings one back as new.
    private func dropQuietSessions(_ now: Date) -> Bool {
        let gone = sessions.values.filter { isHidden($0, now) }
        for session in gone {
            for action in pending.values.filter({ $0.sessionID == session.id }) { clear(action, outcome: "session_ended") }
            sessions[session.id] = nil
        }
        return !gone.isEmpty
    }

    private func isStale(_ session: Session, _ now: Date) -> Bool {
        !session.keepsQuiet && !isMidTurn(session) && !desktopKeeps(session) && !Bus.waitingStates.contains(session.state)
            && now.timeIntervalSince(session.lastHeartbeat) >= config.staleAfter
    }

    private func pendingJSON(_ action: Pending, onCard: Bool = false) -> [String: Any] {
        var result: [String: Any] = [
            "id": action.id,
            "tool": action.tool,
            "summary": action.summary,
            "detail": action.detail,
            "truncated": action.truncated,
            "can_approve": action.canApprove,
            "advisory": action.advisory,
            "choices": action.choices,
            "created_at": stamp(action.createdAt),
            "expires_at": stamp(action.expiresAt),
            "lapses_at": lapsesAt(action),
        ]
        if !onCard {
            result["session_id"] = action.sessionID
            result["agent_id"] = action.agentID ?? NSNull()
        }
        return result
    }

    /// When the hold on a request runs out, for the panel to count down to: `expires_at` again,
    /// for a request whose asker is held to the answer. Null for an advisory one, where nothing
    /// but the agent's word says it waits that long.
    private func lapsesAt(_ action: Pending) -> Any {
        action.advisory ? NSNull() : stamp(action.expiresAt)
    }

    /// Records when a session's state last changed. Called after every mutation and before every snapshot.
    private func noteStates() {
        let now = config.now()
        for (id, session) in sessions {
            let project = session.project
            if stateSince[id]?.state != session.state {
                stateSince[id] = (session.state, now)
                if history[id] == nil {
                    history[id] = History(project: project, agent: session.agent, segments: [])
                    historyOrder.append(id)
                }
                history[id]?.segments.append((session.state, now))
                // A session that flaps for hours must not grow without limit.
                if let count = history[id]?.segments.count, count > 400 { history[id]?.segments.removeFirst(count - 400) }
            }
            if let project, history[id]?.project != project { history[id]?.project = project }
        }
        for id in stateSince.keys where sessions[id] == nil {
            stateSince[id] = nil
            history[id]?.segments.append(("ended", now))
        }
        // A day of history is kept.
        for id in historyOrder {
            guard let last = history[id]?.segments.last, last.state == "ended", now.timeIntervalSince(last.from) > 86_400 else { continue }
            history[id] = nil
        }
        historyOrder.removeAll { history[$0] == nil }
    }

    /// Actions that can still be answered from the panel, oldest first.
    private func orderedPending() -> [Pending] {
        pending.values.filter(\.live).sorted { $0.sequence < $1.sequence }
    }

    /// Tool and system updates need the same timeline until a state or project changes.
    /// Reuse the formatted timestamps across snapshots, including the first frame on reconnect.
    private func activityForPanel() -> [[String: Any]] {
        if let activitySnapshot { return activitySnapshot }
        let value = historyOrder.compactMap { id -> [String: Any]? in
            guard let entry = history[id], !Bus.isSetupTest(entry.agent) else { return nil }
            let segments: [[String: Any]] = entry.segments.indices.compactMap { index in
                let segment = entry.segments[index]
                guard segment.state != "ended" else { return nil }
                let end: Any = index + 1 < entry.segments.count ? stamp(entry.segments[index + 1].from) : NSNull()
                return ["state": segment.state, "from": stamp(segment.from), "to": end]
            }
            return ["id": id, "project": entry.project ?? NSNull(), "agent": entry.agent, "segments": segments]
        }
        activitySnapshot = value
        return value
    }

    /// Recompute the fourteen daily rows on rollover or when a count changes.
    private func tallyForPanel(_ now: Date) -> [String: Any] {
        let day = Tally.day(now)
        if let tallySnapshot, !tally.unsaved, tallySnapshot.day == day { return tallySnapshot.value }
        let value = tally.json(now)
        tallySnapshot = (day, value)
        return value
    }

    private func snapshot() -> [String: Any] {
        // Sessions whose time is up are forgotten before anything is counted, so what is sent
        // and what the timeline records agree.
        _ = dropQuietSessions(config.now())
        noteStates()
        let now = config.now()
        let actions = orderedPending()
        let visible = sessions.values.filter { !isHidden($0, now) && !isPutAway($0) }.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
        let sessionList: [[String: Any]] = visible.map { session in
            let action = actions.first { $0.sessionID == session.id }
            return [
                "id": session.id,
                "agent": session.agent,
                "generic": session.generic,
                "project": session.project ?? NSNull(),
                "cwd": session.cwd ?? NSNull(),
                "model": session.model ?? NSNull(),
                "state": session.state,
                "state_since": stamp(stateSince[session.id]?.since ?? session.updatedAt),
                "last_active": lastActive(session).map(stamp) ?? NSNull(),
                "stale": isStale(session, now),
                "interrupted": session.interrupted,
                "last_tool": session.lastTool.map { ["tool": $0.tool, "summary": $0.summary] as [String: Any] } ?? NSNull(),
                "context_pct": session.contextPct ?? NSNull(),
                "current_tool": session.running.last.map { ["tool": $0.tool, "summary": $0.summary, "since": stamp($0.since)] as [String: Any] } ?? NSNull(),
                "helpers": activeHelpers(session, now).map { ["tool": $0.tool, "summary": $0.summary, "since": stamp($0.since)] as [String: Any] },
                "context_history": session.contextHistory,
                "recent_tools": session.recentTools.map { $0.json(stamp) },
                "cost_usd": session.costUSD ?? NSNull(),
                "lines_added": session.linesAdded ?? NSNull(),
                "lines_removed": session.linesRemoved ?? NSNull(),
                "pending_action": action.map { pendingJSON($0, onCard: true) } ?? NSNull(),
                "started_at": stamp(session.startedAt),
                "updated_at": stamp(session.updatedAt),
                "terminal": session.terminal.isEmpty ? NSNull() : session.terminal as Any,
            ]
        }
        return [
            "sessions": sessionList,
            "pending": actions.map { pendingJSON($0) },
            "usage": ["raw": usageRaw(now), "tokens": tokens ?? NSNull()],
            "activity": activityForPanel(),
            "layout": layout,
            "display": displayState?.json ?? NSNull(),
            "widgets_version": widgetsVersion,
            "logo": logoVersion ?? NSNull(),
            "agent_icons": agentIconVersions,
            "diagnostics": diagnostics,
            "cards": cards.values.filter { $0.expiresAt > now }.sorted { ($0.updatedAt, $0.key) > ($1.updatedAt, $1.key) }.map { card in
                ["id": card.key, "agent": card.agent, "session_id": card.sessionID ?? NSNull(), "title": card.title, "text": card.text,
                 "progress": card.progress ?? NSNull(), "created_at": stamp(card.createdAt), "updated_at": stamp(card.updatedAt), "expires_at": stamp(card.expiresAt)] as [String: Any]
            },
            "extras": extras,
            "connections": connections(),
            "tally": tallyForPanel(now),
            // The cards the owner has put away and that are still away, so the panel can say
            // how many there are and bring them back.
            "hidden": sessions.values.filter { !isHidden($0, now) && isPutAway($0) }.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }.map { session in
                ["id": session.id, "agent": session.agent, "project": session.project ?? NSNull()] as [String: Any]
            },
        ]
    }

    private func frame(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private func changed() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !stopped else { return }
        noteFollowed()
        standByRecords()
        saveTally()
        noteStates()
        saveSessions()
        evaluateRules()
        guard !streams.isEmpty, !broadcastQueued else { return }
        let due = lastBroadcast + config.broadcastSeconds
        if DispatchTime.now() >= due { return broadcast() }
        broadcastQueued = true
        queue.asyncAfter(deadline: due) { [weak self] in
            self?.broadcastQueued = false
            self?.broadcast()
        }
    }

    private func broadcast() {
        lastBroadcast = .now()
        guard !streams.isEmpty else { return }
        let text = frame(["type": "snapshot", "state": snapshot()])
        for stream in streams.values { server.sendText(stream, text) }
    }

    /// Remembers how an action ended, so a late tap on its card gets a clear answer. Only the
    /// most recent are kept.
    private func settle(_ id: String, _ outcome: String) {
        if resolved[id] == nil { resolvedOrder.append(id) }
        resolved[id] = outcome
        if resolvedOrder.count > 500 {
            for old in resolvedOrder.prefix(resolvedOrder.count - 500) { resolved[old] = nil }
            resolvedOrder.removeFirst(resolvedOrder.count - 500)
        }
    }

    private static let logoTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "svg": "image/svg+xml", "webp": "image/webp"]

    /// The owner's logo file, if there is one of a kind and size worth serving.
    private func logoFile() -> (url: URL, type: String, version: String)? {
        guard let folder = config.logoFolder else { return nil }
        for (ending, type) in Bus.logoTypes.sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent("logo.\(ending)")
            guard let facts = Bus.picture(at: url, limit: 4 * 1024 * 1024) else { continue }
            return (url, type, "\(ending)-\(facts.changed)-\(facts.size)")
        }
        return nil
    }

    /// A picture can be at most this large to stand in for an agent's letters.
    static let agentIconLimit = 1024 * 1024
    /// No more of them than this are looked at, however many files the folder holds.
    static let agentIconsMost = 64

    /// The file itself, if it is one worth serving: a real file, not a link to one, not empty and
    /// within the size allowed. Looked at afresh every time, so what is served is what is there.
    private static func picture(at url: URL, limit: Int) -> (size: Int, changed: Int)? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path), facts[.type] as? FileAttributeType == .typeRegular,
              let size = (facts[.size] as? NSNumber)?.intValue, size > 0, size <= limit else { return nil }
        return (size, Int((facts[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0))
    }

    /// The owner's picture for one agent, if there is one. The name is the agent's and nothing
    /// else: the kind of file is found by looking, never taken from what was asked for.
    private func agentIconFile(_ agent: String) -> (url: URL, type: String, version: String)? {
        guard let folder = config.agentIconsFolder, Bus.isAgentName(agent) else { return nil }
        for (ending, type) in Bus.logoTypes.sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent("\(agent).\(ending)")
            guard let facts = Bus.picture(at: url, limit: Bus.agentIconLimit) else { continue }
            return (url, type, "\(ending)-\(facts.changed)-\(facts.size)")
        }
        return nil
    }

    /// Looks through the folder again; true if a picture appeared, changed or went.
    private func noteAgentIcons() -> Bool {
        var found: [String: String] = [:]
        if let folder = config.agentIconsFolder {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            for name in names {
                let file = URL(fileURLWithPath: name)
                let agent = file.deletingPathExtension().lastPathComponent
                guard Bus.logoTypes[file.pathExtension] != nil, found[agent] == nil, found.count < Bus.agentIconsMost,
                      let icon = agentIconFile(agent) else { continue }
                found[agent] = icon.version
            }
        }
        guard found != agentIconVersions else { return false }
        agentIconVersions = found
        return true
    }

    /// When a session that is now at rest last did something: the latest of the end of its last
    /// stretch of work or of waiting for the owner, the last end of a turn the agent reported,
    /// and its last finished tool. Nil while
    /// it is at work, and nil for one that has only ever been heard from at rest (a session
    /// already open when the app started says nothing of what it did before), since the time it
    /// was first heard from is not the time it last worked.
    private func lastActive(_ session: Session) -> Date? {
        guard ["idle", "completed"].contains(session.state) else { return nil }
        var last = [session.recentTools.last { $0.outcome == nil }?.at, session.turnEndedAt].compactMap { $0 }.max()
        if let segments = history[session.id]?.segments {
            for index in segments.indices.dropLast().reversed() where !["idle", "completed", "ended"].contains(segments[index].state) {
                let until = segments[index + 1].from
                if last.map({ until > $0 }) ?? true { last = until }
                break
            }
        }
        return last
    }

    /// The helpers still at work: in the middle of a tool, or between tools for less than 20 s.
    private func activeHelpers(_ session: Session, _ now: Date) -> [(tool: String, summary: String, since: Date, done: Date?)] {
        // By when each started its tool, and by id between two that started together, so the
        // order never depends on how the dictionary happens to be laid out.
        session.helpers.filter { $0.value.done.map { now.timeIntervalSince($0) < 20 } ?? (now.timeIntervalSince($0.value.since) < 1800) }
            .sorted { ($0.value.since, $0.key) < ($1.value.since, $1.key) }.map(\.value)
    }

    /// Looks for the logo again; true if it appeared, changed or went.
    private func noteLogo() -> Bool {
        let found = logoFile()?.version
        guard found != logoVersion else { return false }
        logoVersion = found
        return true
    }

    private func tick() {
        guard !stopped else { return }
        grants.retry()
        let now = config.now()
        let logoChanged = noteLogo()
        let iconsChanged = noteAgentIcons()
        let before = cards.count
        cards = cards.filter { $0.value.expiresAt > now }
        let cardsWent = cards.count != before
        // A window can end while every terminal is quiet. Tell subscribed widgets too.
        let quotaExpired = rateLimits.contains { $0.value.expiresAt <= now.timeIntervalSince1970 }
        if quotaExpired { rateLimits = rateLimits.filter { $0.value.expiresAt > now.timeIntervalSince1970 } }
        let dropped = dropQuietSessions(now)
        // Midnight has gone by: the days the tally shows have moved on by one.
        let today = Tally.day(now)
        let newDay = today != tallyDay
        if newDay {
            tallyDay = today
            tally.prune(now)
        }
        saveTally()
        saveSessions()
        let signature = sessions.values.sorted { $0.id < $1.id }
            .map { "\($0.id):\(isStale($0, now)):\(isHidden($0, now)):\(activeHelpers($0, now).count)" }.joined(separator: ",")
        if signature != lastStaleSignature || dropped || logoChanged || iconsChanged || cardsWent || quotaExpired || newDay {
            lastStaleSignature = signature
            changed()
        }
        refreshDisplay()
        evaluateRules()
        guard !streams.isEmpty else { return }
        let text = frame(["type": "tick", "at": stamp(now)])
        for stream in streams.values { server.sendText(stream, text) }
    }

    // MARK: the daily tally

    /// Writes the tally out if a figure in it has changed since it was last written, which
    /// is when a request is held or ends, or a session is heard from for the first time that
    /// day: a few times a minute at the busiest. A report that changes no figure, which is
    /// nearly all of them, writes nothing. Not left for the bus stopping, because the app
    /// can quit without stopping it.
    private func saveTally() {
        guard tally.unsaved else { return }
        tallySnapshot = nil
        guard let url = config.tallyURL else { tally.unsaved = false; return }
        guard let data = tally.data() else { return }
        do {
            try SettingsStore.write(data, to: url)
            tally.unsaved = false
        } catch {
            config.log("could not save tally, will retry")
        }
    }

    // MARK: sessions kept across a restart

    /// What is kept of a session on disk. See `SavedSession` for what that leaves out, and why.
    private func saved(_ session: Session) -> SavedSession {
        var out = SavedSession(id: session.externalID, agent: session.agent, state: session.state, startedAt: session.startedAt,
                               updatedAt: session.updatedAt, lastHeard: session.lastHeartbeat)
        out.generic = session.generic
        out.cwd = session.cwd
        out.model = session.model
        out.stateSince = stateSince[session.id].flatMap { $0.state == session.state ? $0.since : nil }
        out.terminal = session.terminal.filter { SavedSession.terminalKeys.contains($0.key) }
        out.hasStatusLine = session.hasStatusLine
        out.keepsQuiet = session.keepsQuiet
        out.putAway = session.putAwayIn == session.state
        out.interrupted = session.interrupted
        out.endedAt = session.endedAt
        out.endLingers = session.endLingers
        out.turnEndedAt = session.turnEndedAt
        out.contextPct = session.contextPct
        out.costUSD = session.costUSD
        out.linesAdded = session.linesAdded
        out.linesRemoved = session.linesRemoved
        return out
    }

    /// Puts back the sessions an earlier run left, then lets the usual rules judge each against
    /// the clock as it now stands, so one whose time ran out while the app was away is not shown.
    ///
    /// A session that was at work, or waiting on a request, cannot be taken to be so still: its
    /// turn may have ended unheard, and a request the old run held died with it. It comes back
    /// at rest and marked `interrupted` until one of its hooks is heard. No request is ever put
    /// back. Nothing here counts as hearing from a session: the tally and `connections` are told
    /// of it only when it speaks again.
    private func restore(_ kept: [SavedSession]) {
        let now = config.now()
        for old in kept where sessions[old.key] == nil && !Bus.isSetupTest(old.agent) {
            var session = Session(id: old.key, agent: old.agent, cwd: old.cwd, model: old.model, state: old.state, contextPct: old.contextPct,
                                  startedAt: min(old.startedAt, now), updatedAt: min(old.updatedAt, now), lastHeartbeat: min(old.lastHeard, now))
            session.interrupted = old.interrupted
            if ["running", "waiting_permission"].contains(old.state) {
                session.state = "idle"
                session.interrupted = true
            }
            // A Claude Code session that was asking when the last run stopped may be asking
            // still, and silently: its status line does not run behind a prompt. Where its own
            // record can be followed it is put back however long the app was away, with half a
            // minute left of the time a quiet session has for the record to say so. If the
            // record does, the card says it waits at its own prompt; if not, it goes as it would.
            if old.state == "waiting_permission", session.claudeCode, old.endedAt == nil, config.followPrompts != nil,
               now.timeIntervalSince(session.lastHeartbeat) > config.hideAfter - Bus.recordGrace {
                session.lastHeartbeat = now.addingTimeInterval(-max(0, config.hideAfter - Bus.recordGrace))
            }
            session.terminal = old.terminal
            session.hasStatusLine = old.hasStatusLine
            session.keepsQuiet = old.keepsQuiet
            if old.putAway { session.putAwayIn = session.state }
            session.endedAt = old.endedAt
            session.endLingers = old.endLingers
            session.turnEndedAt = old.turnEndedAt
            session.costUSD = old.costUSD
            session.linesAdded = old.linesAdded
            session.linesRemoved = old.linesRemoved
            if desktopKeeps(session) { session.fromDesktop = true }
            sessions[old.key] = session
            // A session in the state it was left in has been in it since then. Its line on the
            // day's timeline begins now all the same: what it did while nobody was listening
            // is not known, and the timeline of the earlier run went with that run.
            let since = session.state == old.state ? min(old.stateSince ?? now, now) : now
            stateSince[old.key] = (session.state, since)
            history[old.key] = History(project: session.project, agent: session.agent, segments: [(session.state, now)])
            historyOrder.append(old.key)
        }
        for session in sessions.values where isHidden(session, now) {
            sessions[session.id] = nil
            stateSince[session.id] = nil
            history[session.id] = nil
        }
        historyOrder.removeAll { history[$0] == nil }
    }

    /// Looks at whether the list on disk is still right, at most once in `sessionsSaveSeconds`
    /// however often it is asked: at once if it has not looked lately, and otherwise once more
    /// when that time is up, for everything that happened meanwhile.
    private func saveSessions() {
        guard config.sessionsURL != nil, !sessionsLookQueued, !stopped else { return }
        let due = sessionsLookedAt + config.sessionsSaveSeconds
        if DispatchTime.now() >= due { return writeSessions() }
        sessionsLookQueued = true
        queue.asyncAfter(deadline: due) { [weak self] in
            self?.sessionsLookQueued = false
            self?.writeSessions()
        }
    }

    /// Writes the list if it differs from what is on disk in anything but when each session
    /// was last heard from and its figures; and if only those have moved, when the list on disk
    /// has grown old or this is the last chance. So a session at work, or one only sending its
    /// heartbeat, does not have the file written for every word. Not left for the bus stopping, because the
    /// app can quit without stopping it.
    private func writeSessions(last: Bool = false) {
        guard let url = config.sessionsURL, !stopped else { return }
        sessionsLookedAt = .now()
        let now = config.now()
        let kept = sessions.values.filter { !Bus.isSetupTest($0.agent) && !isHidden($0, now) }
            .sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }.map(saved)
        if let previous = sessionsWritten {
            guard kept != previous else { return }
            if !last, DispatchTime.now() < sessionsWrittenAt + config.sessionsRefreshSeconds,
               kept.elementsEqual(previous, by: { $0.withoutProgress == $1.withoutProgress }) { return }
        }
        guard let data = SavedSession.data(kept, at: now), SavedSession.write(data, to: url) else { return }
        sessionsWritten = kept
        sessionsWrittenAt = .now()
    }

    /// Counts how a held request ended, at the moment it stops being held. The ends that say
    /// nothing of an answer (the session ending, the bus stopping) are not among the outcomes
    /// counted, so a day's requests can number more than its outcomes.
    private func count(_ action: Pending, _ outcome: String, at moment: Date? = nil) {
        let known: Tally.Outcome?
        switch outcome {
        case "allow": known = .approved
        case "deny": known = .denied
        case "answered": known = .answered
        case "answered_elsewhere": known = .answeredElsewhere
        case "expired": known = .lapsed
        default: known = nil
        }
        if let known, action.counted { tally.ended(known, heldAt: action.createdAt, at: moment ?? config.now()) }
    }

    // MARK: pending actions

    /// Answers the held hook request, if it is still open, and forgets the action.
    /// A nil body is the "no decision" answer. `answeredAt` is for the tally alone: when the
    /// answer is known to have been given, where that is earlier than the bus learning of it.
    private func clear(_ action: Pending, body: [String: Any]? = nil, outcome: String, answeredAt: Date? = nil) {
        guard pending[action.id] != nil else { return }
        pending[action.id] = nil
        action.timeout?.cancel()
        action.stopWatching?()
        action.stopWatching = nil
        trail("request \(action.tool) of \(Bus.short(action.sessionID)) cleared: \(outcome), \(action.live ? "still held" : "no longer held"), after \(Int(config.now().timeIntervalSince(action.createdAt)))s")
        settledAt[action.sessionID] = config.now()
        guard action.live else { return }
        action.live = false
        settle(action.id, outcome)
        count(action, outcome, at: answeredAt)
        if ["allow", "deny", "answered_elsewhere"].contains(outcome) { promptAnswered(action.sessionID) }
        let answer: HTTPResponse = body.map { .json(200, $0) } ?? .empty(200)
        action.respond(answer)
        for twin in action.also { twin.respond(answer) }
    }

    /// The held request is over without a decision: it ran out of time or its connection dropped.
    /// That is not an answer. The terminal dialog is still open (for a subagent it only now
    /// appears), so the session stays waiting and the record is kept, untappable, until the
    /// matching tool completion, a turn event or the end of the session clears it.
    private func lapse(_ action: Pending, outcome: String, reply: Bool) {
        guard action.live else { return }
        trail("request \(action.tool) of \(Bus.short(action.sessionID)) lapsed: \(outcome) after \(Int(config.now().timeIntervalSince(action.createdAt)))s")
        action.live = false
        action.lapsedAt = config.now()
        action.timeout?.cancel()
        settle(action.id, outcome)
        count(action, outcome)
        if reply {
            action.respond(.empty(200))
            for twin in action.also { twin.respond(.empty(200)) }
        }
        // From here the card stands on what the session's own record says: read it afresh.
        if followedSessions.contains(action.sessionID) { config.lookAtPrompt?(action.sessionID) }
    }

    /// How many lines of a session's recent list are kept.
    static let recentLimit = 8

    /// Puts what the owner decided on the panel into the session's recent list, beside the
    /// tools it has finished: the request in the short form its card showed, never the whole
    /// of it. A request settled anywhere else leaves no line, since the bus is not told how.
    private func noteDecision(_ action: Pending, outcome: String, answer: String? = nil) {
        guard var session = sessions[action.sessionID] else { return }
        session.recentTools.append(Recent(tool: action.tool, summary: String(action.summary.prefix(120)), at: config.now(), outcome: outcome, answer: answer))
        if session.recentTools.count > Bus.recentLimit { session.recentTools.removeFirst(session.recentTools.count - Bus.recentLimit) }
        sessions[action.sessionID] = session
    }

    /// The session leaves `waiting_permission` only when nothing else is still waiting on it.
    private func resume(_ sessionID: String, to state: String = "running") {
        guard var session = sessions[sessionID] else { return }
        if session.state == "waiting_permission", pending.values.contains(where: { $0.sessionID == sessionID }) { return }
        session.state = state
        session.updatedAt = config.now()
        sessions[sessionID] = session
    }

    /// How long a session that was asking when the app last stopped, and has been silent past
    /// its time since, is kept after the app opens again for its record to say it still asks.
    static let recordGrace: TimeInterval = 30

    /// How near to Claude Code's default hook timeout a hang-up has to come to be taken for
    /// Claude Code giving up on the request, in seconds either side.
    static let gaveUpWithin: TimeInterval = 2

    private func connectionClosed(_ connection: HTTPConnection) {
        streams[connection.id] = nil
        // Claude Code closes the held request as soon as the prompt is answered at the keyboard
        // (seen on 2.1.325), so a dropped connection is taken to mean the question is settled:
        // the card goes and the session is no longer waiting. The bus's own hold is shorter than
        // the timeout the hook is installed with, so this is not often Claude Code giving up on a
        // prompt that is still open; but a session started before the connection was last updated
        // keeps the shorter timeout it started with, and gives up at that. The session's record
        // is therefore read again a moment later (`promptAnswered`), and if it still says a
        // prompt is open the card says so: it is to be answered in the terminal.
        // One of two requests asking the same thing has gone: the other still stands.
        for action in pending.values where action.live {
            action.also.removeAll { $0.connectionID == connection.id }
            if action.connectionID == connection.id, let next = action.also.first { action.connectionID = next.connectionID }
        }
        let orphaned = pending.values.filter { $0.live && $0.connectionID == connection.id }
        guard !orphaned.isEmpty else { return }
        for action in orphaned {
            // Said in the log, with how long it took: whether the agent hangs up when its prompt
            // is answered at the keyboard is what decides how soon the card can go.
            let heldFor = config.now().timeIntervalSince(action.createdAt)
            config.log("request \(action.tool) from \(sessions[action.sessionID]?.agent ?? "?") ended: the agent hung up after \(Int(heldFor))s")
            // Claude Code hangs up in just the same way when it gives up on a hook at its
            // timeout (seen on 2.1.335, at 600.1 s), with its prompt still open. A hang-up at the
            // very moment of the timeout it has by default, which is what a session started
            // before the connection was last updated still has, is therefore the hold running
            // out and not an answer: the request is kept as one that can no longer be tapped,
            // and the session goes on waiting.
            if sessions[action.sessionID]?.claudeCode == true, action.choices.isEmpty, abs(heldFor - BusConfig.defaultHookTimeout) <= Bus.gaveUpWithin {
                lapse(action, outcome: "expired", reply: false)
                continue
            }
            pending[action.id] = nil
            action.timeout?.cancel()
            action.stopWatching?()
            action.stopWatching = nil
            action.live = false
            settledAt[action.sessionID] = config.now()
            settle(action.id, "answered_elsewhere")
            count(action, "answered_elsewhere")
            promptAnswered(action.sessionID)
            resume(action.sessionID)
        }
        changed()
    }

    /// Claude Code's own record of the session says the permission prompt behind a request has
    /// been answered in the session itself (`BusConfig.watchPrompt`). The card goes at once and
    /// the held request is let go with no decision, which Claude Code takes as none having
    /// been made: by then it has its answer. Whether that was yes or no is not known here.
    ///
    /// The record has one status for the whole session, so it is believed only for the one
    /// request of the session's own that is waiting. With another beside it there is no telling
    /// which was answered, and with the same thing asked twice one of the two may still be on
    /// the screen; a helper's request is held before its prompt is shown at all. In each of
    /// those nothing is done, and the request is cleared the ways it always was.
    private func answeredAtItsPrompt(_ id: String, at moment: Date) {
        guard let action = pending[id], action.agentID == nil, action.also.isEmpty, action.choices.isEmpty,
              !pending.values.contains(where: { $0 !== action && $0.sessionID == action.sessionID && $0.agentID == nil }) else { return }
        // The record's clock is the Mac's own. Kept between when the request was held and now.
        let answered = min(max(moment, action.createdAt), config.now())
        config.log("request \(action.tool) from \(sessions[action.sessionID]?.agent ?? "?") ended: answered at its own prompt \(String(format: "%.1f", answered.timeIntervalSince(action.createdAt)))s after it was held, by the session's record, \(action.live ? "with the request still held" : "after the hold ran out")")
        // The record has itself said that the prompt it spoke of has gone.
        if let open = sessions[action.sessionID]?.promptOpen, open <= moment { sessions[action.sessionID]?.promptOpen = nil }
        clear(action, outcome: "answered_elsewhere", answeredAt: answered)
        resume(action.sessionID)
        changed()
    }

    // MARK: what a session's own record says

    /// Keeps the set of sessions whose records are followed the same as the Claude Code
    /// sessions on the panel. Asked again only when the set has changed.
    private func noteFollowed() {
        guard let follow = config.followPrompts, !stopped else { return }
        let ids = Set(sessions.values.filter { $0.claudeCode && $0.endedAt == nil }.map(\.id))
        guard ids != followedSessions else { return }
        // A session let go of is told of no more, so what its record said cannot be stood by
        // from here: it is withdrawn, as it is for a record that can no longer be believed.
        // If the session is heard from again it is followed afresh, and its record says anew.
        for id in followedSessions.subtracting(ids) {
            guard var session = sessions[id], session.promptOpen != nil else { continue }
            session.promptOpen = nil
            if session.state == "waiting_permission", !pending.values.contains(where: { $0.sessionID == id }) { session.state = "idle" }
            sessions[id] = session
        }
        followedSessions = ids
        for id in promptSetAside.keys where !ids.contains(id) { promptSetAside[id] = nil }
        follow(ids) { [weak self] id, word in self?.queue.async { [weak self] in self?.heard(word, of: id) } }
    }

    /// A session whose record says a permission prompt is open is waiting for the owner,
    /// whatever its hooks last led the panel to think: a hold that ran out, a turn that ended
    /// beside a helper still asking, a tool finishing, a notice that came late. Its card says
    /// so, in the state it already has for a request that cannot be answered here. Run before
    /// anything is made of the states, so nothing ever sees the state in between.
    private func standByRecords() {
        for (id, session) in sessions where session.promptOpen != nil && session.state != "waiting_permission" && session.endedAt == nil {
            sessions[id]?.state = "waiting_permission"
            sessions[id]?.updatedAt = config.now()
        }
    }

    /// A request has stopped being held, by an answer or by what is taken for one. Whatever
    /// the session's record said before of an open prompt was most likely about that request,
    /// and the record takes a moment to say otherwise, so its word up to now is set aside; a
    /// moment later the record is read again. If it then still says a prompt is open, one is:
    /// the card says it is to be answered in the terminal. That is what happens when the
    /// request ended because Claude Code gave up waiting for the bus. A helper's request
    /// counts as much as the session's own: the prompt of a helper that works in the
    /// foreground is on the screen while its request is held (seen on 2.1.335), and for one
    /// in the background, whose prompt is not, the second reading puts back whatever stands.
    private func promptAnswered(_ sessionID: String) {
        guard followedSessions.contains(sessionID) else { return }
        let moment = config.now()
        sessions[sessionID]?.promptOpen = nil
        promptSetAside[sessionID] = moment
        queue.asyncAfter(deadline: .now() + config.promptSettleSeconds) { [weak self] in
            guard let self, !self.stopped, self.promptSetAside[sessionID] == moment else { return }
            self.promptSetAside[sessionID] = nil
            self.config.lookAtPrompt?(sessionID)
        }
    }

    /// Word from Claude Code's own record of a session (`BusConfig.followPrompts`).
    ///
    /// - A prompt is open: the session is waiting for the owner from now until the record says
    ///   otherwise. Nothing held is touched: a request that can still be answered here keeps
    ///   its Approve, and the card of one that cannot says to answer in the terminal.
    /// - The prompt has gone, and stayed gone a moment: nothing is being asked in the session,
    ///   so a request that could no longer be answered here was answered there, and a session
    ///   shown as waiting with nothing held is at work again, or at rest. A request still held
    ///   is left alone: a background helper's is held before its prompt is shown at all, and
    ///   there is no telling which request a prompt that went was for.
    /// - The record can no longer be believed: what it said is withdrawn. A session that was
    ///   waiting on its word alone is at rest as far as anyone knows, and is dealt with from
    ///   there as any silent session is.
    private func heard(_ word: PromptWord, of id: String) {
        // Only of a session that is being followed: word that was on its way when a session
        // was let go of is word about nothing.
        guard !stopped, followedSessions.contains(id), var session = sessions[id], session.claudeCode else { return }
        let held = pending.values.contains { $0.live && $0.sessionID == id }
        switch word {
        case .asking(let since):
            if let aside = promptSetAside[id], since <= aside { return }
            guard session.promptOpen != since else { return }
            trail("record of claude \(Bus.short(id)): a permission prompt is open, was \(session.state), \(held ? "a request is held" : "no request held")")
            session.promptOpen = since
            sessions[id] = session
        case .settled(let busy, let at):
            promptSetAside[id] = nil
            session.promptOpen = nil
            sessions[id] = session
            let over = pending.values.filter { !$0.live && $0.sessionID == id }
            for action in over { clear(action, outcome: "answered_elsewhere", answeredAt: at) }
            guard session.state == "waiting_permission", !held else { break }
            trail("record of claude \(Bus.short(id)): its permission prompt has gone, now \(busy ? "running" : "idle")")
            sessions[id]?.state = busy ? "running" : "idle"
            sessions[id]?.updatedAt = config.now()
        case .unknown:
            promptSetAside[id] = nil
            guard session.promptOpen != nil else { return }
            session.promptOpen = nil
            trail("record of claude \(Bus.short(id)): no longer to be believed, was \(session.state)")
            if session.state == "waiting_permission", !pending.values.contains(where: { $0.sessionID == id }) {
                session.state = "idle"
                session.updatedAt = config.now()
            }
            sessions[id] = session
        }
        changed()
    }

    // MARK: routing

    /// Requests must be addressed to the loopback name and, when a browser sent them, come from
    /// the panel's own origin. This keeps other web pages from reading the stream or posting a decision.
    private var hosts: [String] { ["127.0.0.1:\(port)", "localhost:\(port)"] }

    private func refuseHost(_ request: HTTPRequest) -> HTTPResponse? {
        guard let host = request.header("Host"), hosts.contains(host) else {
            config.log("refused \(request.method) \(request.path): Host \(request.header("Host") ?? "missing")")
            if diagnostics { requestsRefused += 1 }
            return .error(403, "bad_host")
        }
        return nil
    }

    private func refuseOrigin(_ request: HTTPRequest) -> HTTPResponse? {
        if let origin = request.header("Origin"), !hosts.map({ "http://\($0)" }).contains(origin) {
            config.log("refused \(request.method) \(request.path): Origin \(origin)")
            if diagnostics { requestsRefused += 1 }
            return .error(403, "bad_origin")
        }
        return nil
    }

    /// Anything that answers a request or changes how the panel behaves must come from the
    /// panel's page or from the app, each of which holds a secret no other program is given.
    private func refuseStranger(_ request: HTTPRequest) -> HTTPResponse? {
        guard let token = config.panelToken, !token.isEmpty else { return nil }
        let changes = request.path.hasPrefix("/api/actions/") || (request.method != "GET" && request.path.hasPrefix("/api/"))
        // What the agents are asking to run, whole files included, is in the state and the
        // stream, so reading those takes the same proof as answering.
        let reads = request.path == "/api/state" || request.path == "/api/stream"
        guard changes || reads else { return nil }
        if request.header("X-Wingmirror-Panel") == token { return nil }
        // A page cannot put a header on a WebSocket, so there the secret comes as a subprotocol.
        if let offered = request.header("Sec-WebSocket-Protocol"),
           offered.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces) == token }) { return nil }
        if let admin = config.adminToken, !admin.isEmpty, request.header("X-Wingmirror-Admin") == admin { return nil }
        config.log("refused \(request.method) \(request.path): not from the panel")
        if diagnostics { requestsRefused += 1 }
        return .error(403, "not_from_the_panel")
    }

    private func object(_ request: HTTPRequest) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
    }

    private func route(_ request: HTTPRequest, _ connection: HTTPConnection, _ respond: @escaping HTTPServer.Respond) {
        // Captured before any refusal, so the headers of a refused hook can still be inspected.
        if request.path.hasPrefix("/hooks/") {
            config.capture?(request.path, request.headers, request.body)
            if diagnostics { hooksHeard += 1 }
        }
        if let refusal = refuseHost(request) { return respond(refusal) }
        let method = request.method
        // The web app and widget files are public and read-only, so any origin may fetch them: widget
        // frames are sandboxed and send `Origin: null`. Everything else stays closed to other origins.
        if request.path == "/logo" || request.path.hasPrefix("/agent-icons/") {
            // Shown as a picture and nothing more: an SVG served here can run no script and load nothing.
            // An agent's picture is asked for by the agent's name alone, so nothing asked for can
            // name a file: no ending, no folder, nothing but the letters an agent's name may have.
            guard method == "GET" else { return respond(HTTPResponse(status: 405, headers: ["Allow": "GET"])) }
            let found = request.path == "/logo" ? logoFile() : agentIconFile(String(request.path.dropFirst("/agent-icons/".count)))
            guard let picture = found, let data = try? Data(contentsOf: picture.url) else { return respond(.error(404, "not_found")) }
            return respond(HTTPResponse(status: 200, headers: [
                "Content-Type": picture.type, "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff",
                "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox",
            ], body: data))
        }
        if StaticFiles.isStaticPath(request.path) {
            guard method == "GET" else { return respond(HTTPResponse(status: 405, headers: ["Allow": "GET"])) }
            return respond(files.response(for: request.path, port: port))
        }
        if let refusal = refuseOrigin(request) { return respond(refusal) }
        if let refusal = refuseStranger(request) { return respond(refusal) }

        func only(_ allowed: String..., run: () -> Void) {
            if allowed.contains(method) { run() } else { respond(HTTPResponse(status: 405, headers: ["Allow": allowed.joined(separator: ", ")])) }
        }
        /// Hook endpoints take a JSON object that names its session.
        func hook(_ key: String = "session_id", run: ([String: Any], String) -> Void) {
            only("POST") {
                guard let body = object(request) else { return respond(.error(400, "invalid_json")) }
                guard let id = body[key] as? String, !id.isEmpty else { return respond(.error(400, "missing_\(key)")) }
                guard byGenericRoute || !Bus.isReservedID(id) else { return respond(.error(400, "reserved_session_id")) }
                run(body, id)
            }
        }

        switch request.path {
        case "/api/health":
            only("GET") { respond(.json(200, ["ok": true, "version": config.version])) }
        case "/api/state":
            only("GET") { respond(.json(200, snapshot())) }
        case "/api/stream":
            only("GET") { respond(HTTPResponse(status: 426, headers: ["Upgrade": "websocket"])) }
        case "/api/widgets":
            only("GET") { respond(.json(200, ["widgets": files.widgets.map(widgetJSON), "widgets_version": widgetsVersion])) }
        case "/api/widgets/demo":
            // Never send installed widget names, settings or grants to the recording view.
            only("GET") { respond(.json(200, ["widgets": files.builtIns.map(\.json)])) }
        case "/api/layout":
            only("GET", "PUT") { method == "GET" ? respond(.json(200, layout)) : putLayout(request, respond) }
        case "/api/display":
            only("GET", "PUT") { method == "GET" ? callDisplay(respond) { try $0.read() } : putDisplay(request, respond) }
        case "/api/display/reset":
            only("POST") {
                manualUntil = config.now().addingTimeInterval(config.manualOverrideSeconds)
                rulesBlanked = false
                callDisplay(respond) { try $0.reset() }
            }
        case "/api/display/rules":
            only("GET", "PUT") { method == "GET" ? respond(.json(200, rules)) : putRules(request, respond) }
        case "/api/tally":
            only("GET") { respond(.json(200, tally.json(config.now()))) }
        case "/api/diagnostics":
            only("POST") { panelNotes(request, respond) }
        case "/hooks/claude/statusline":
            hook { body, id in statusLine(body, id, request); respond(.empty(204)) }
        case "/hooks/claude/notification":
            hook { body, id in notification(body, id); respond(.json(200, [String: Any]())) }
        case "/hooks/claude/permission":
            hook { body, id in permission(body, id, connection, respond) }
        case "/hooks/claude/tool-start":
            hook { body, id in toolStart(body, id); respond(.empty(204)) }
        case "/hooks/claude/batch-done":
            hook { body, id in batchDone(body, id); respond(.empty(204)) }
        case "/hooks/claude/helper-done":
            hook { body, id in helperDone(body, id); respond(.empty(204)) }
        case "/hooks/claude/tool-done":
            hook { body, id in toolDone(body, id); respond(.empty(204)) }
        case "/hooks/claude/turn":
            hook { body, id in turn(body, id); respond(.empty(204)) }
        case "/hooks/claude/session-end":
            hook { body, id in claudeEnded(body, id); respond(.empty(204)) }
        case "/hooks/codex/notify":
            hook("thread-id") { body, id in codexNotify(body, id); respond(.empty(204)) }
        case "/hooks/codex/session-start", "/hooks/codex/session-end", "/hooks/codex/turn", "/hooks/codex/tool-start",
             "/hooks/codex/tool-done", "/hooks/codex/helper-done", "/hooks/codex/permission":
            // Codex's hooks: the same events as Claude Code's, handled by the same code.
            hook { body, id in
                speaker = "codex"
                defer { speaker = "claude" }
                let event = request.path.dropFirst("/hooks/codex/".count)
                // The Codex desktop app keeps a thread ready that is never given a prompt, and
                // when it replaces it, Codex runs the end hook and no other, from "/" (seen
                // 10 Dec). An end for a thread never heard of is no session to show or count.
                if event == "session-end", sessions[id] == nil {
                    codexHooksSeen = true
                    trail("session end from codex for \(Bus.short(id)), never heard of: not shown")
                    return respond(.empty(204))
                }
                codexSeen(body, id)
                switch event {
                case "session-end": codexEnded(id); respond(.empty(204))
                case "turn": turn(body, id); respond(.empty(204))
                case "tool-start": toolStart(body, id); respond(.empty(204))
                case "tool-done": toolDone(body, id); respond(.empty(204))
                case "helper-done": helperDone(body, id); respond(.empty(204))
                case "permission": permission(body, id, connection, respond)
                default: changed(); respond(.empty(204))
                }
            }
        case "/hooks/copilot/permission":
            only("POST") {
                guard let body = object(request) else { return respond(.error(400, "invalid_json")) }
                guard let id = (body["session_id"] ?? body["sessionId"]) as? String, !id.isEmpty else { return respond(.error(400, "missing_session_id")) }
                guard !Bus.isReservedID(id) else { return respond(.error(400, "reserved_session_id")) }
                speaker = "copilot"
                defer { speaker = "claude" }
                copilotSeen(body, id)
                copilotPermission(body, id, connection, respond)
            }
        case "/hooks/copilot/session-start", "/hooks/copilot/session-end", "/hooks/copilot/turn", "/hooks/copilot/tool-done",
             "/hooks/copilot/helper-done", "/hooks/copilot/notification":
            // GitHub Copilot's hooks. Registered under the names it shares with Claude Code, it
            // sends those events in Claude Code's shape, and the same code handles them. Its
            // notification has one shape of its own, which names the session `sessionId`.
            only("POST") {
                guard let body = object(request) else { return respond(.error(400, "invalid_json")) }
                guard let id = (body["session_id"] ?? body["sessionId"]) as? String, !id.isEmpty else { return respond(.error(400, "missing_session_id")) }
                guard !Bus.isReservedID(id) else { return respond(.error(400, "reserved_session_id")) }
                speaker = "copilot"
                defer { speaker = "claude" }
                copilotSeen(body, id)
                switch request.path.dropFirst("/hooks/copilot/".count) {
                case "session-end": sessionEnd(id)
                case "turn": turn(body, id)
                case "tool-done": copilotToolDone(body, id)
                case "helper-done": helperDone(body, id)
                case "notification": copilotNotification(body, id)
                default: changed()
                }
                respond(.empty(204))
            }
        case "/hooks/grok/status":
            hook("sessionId") { body, external in
                let id = "grok-build/" + external
                let state: String
                switch body["hookEventName"] as? String {
                case "SessionStart", "Stop", "StopFailure", "StopCancelled": state = "idle"
                case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure": state = "running"
                case "SessionEnd":
                    heard("grok-build")
                    sessionEnd(id)
                    return respond(.empty(204))
                default: return respond(.error(400, "unknown_hook_event"))
                }
                // Read the hook's status fields only. There are no decisions, tool
                // arguments or transcripts here. Normal quiet expiry covers lost ends.
                let root = (body["workspaceRoot"] as? String).flatMap { $0.hasPrefix("/") ? $0 : nil }
                var session = touch(id, agent: "grok-build", cwd: root, initial: state)
                session.state = state
                sessions[id] = session
                changed()
                respond(.empty(204))
            }
        case "/hooks/cursor/session-start", "/hooks/cursor/session-end", "/hooks/cursor/prompt", "/hooks/cursor/stop",
             "/hooks/cursor/tool-start", "/hooks/cursor/tool-done", "/hooks/cursor/permission":
            // Cursor's hooks. It names a session `conversation_id` on every event; the editor
            // adds `session_id` with the same value, and its command line tool does not.
            only("POST") {
                guard let sent = object(request) else { return respond(.error(400, "invalid_json")) }
                guard let id = [sent["conversation_id"], sent["session_id"]].compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) else {
                    return respond(.error(400, "missing_conversation_id"))
                }
                guard !Bus.isReservedID(id) else { return respond(.error(400, "reserved_session_id")) }
                speaker = "cursor"
                defer { speaker = "claude" }
                let event = String(request.path.dropFirst("/hooks/cursor/".count))
                let body = Bus.cursorBody(sent, event)
                cursorSeen(body, id, saysWhenItStops: ["session-start", "prompt", "stop"].contains(event))
                switch event {
                case "session-end": sessionEnd(id)
                case "prompt", "stop": turn(body, id)
                case "tool-start": toolStart(body, id)
                case "tool-done": toolDone(body, id)
                case "permission": return cursorPermission(body, id, connection, respond)
                default: changed()
                }
                // Never a body: Cursor reads what a hook prints as its answer.
                respond(.empty(204))
            }
        default:
            if request.path.hasPrefix("/api/actions/") {
                let id = String(request.path.dropFirst("/api/actions/".count))
                only("POST") { action(id, request, respond) }
            } else if request.path.hasPrefix("/api/widgets/"), request.path.hasSuffix("/check") {
                let id = String(request.path.dropFirst("/api/widgets/".count).dropLast("/check".count))
                only("POST") {
                    guard let body = object(request), let action = body["action"] as? String,
                          let revision = body["revision"] as? String, revision == widgetSignatures[id],
                          grants.allowed(id, revision: revision).contains(action) else { return respond(.error(403, "not_allowed")) }
                    respond(.empty(204))
                }
            } else if request.path.hasPrefix("/api/widgets/"), request.path.hasSuffix("/grants") {
                let id = String(request.path.dropFirst("/api/widgets/".count).dropLast("/grants".count))
                only("PUT") { putGrants(id, request, respond) }
            } else if request.path.hasPrefix("/hooks/agent/") {
                let parts = request.path.dropFirst("/hooks/agent/".count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard parts.count <= 2, Bus.isAgentName(parts[0]), parts.count == 1 || ["permission", "ask", "card"].contains(parts[1]) else { return respond(.error(404, "not_found")) }
                byGenericRoute = true
                defer { byGenericRoute = false }
                // A card or a question need not belong to a session the agent has reported.
                if parts.count == 2, parts[1] != "permission" {
                    return only("POST") {
                        guard let body = object(request) else { return respond(.error(400, "invalid_json")) }
                        if parts[1] == "card" { respond(agentCard(parts[0], body)) } else { agentAsk(parts[0], body, connection, respond) }
                    }
                }
                hook { body, external in
                    let id = Bus.genericID(parts[0], external)
                    if parts.count == 2 {
                        agentPermission(parts[0], body, id, connection, respond)
                    } else if let problem = agentEvent(parts[0], body, id) {
                        respond(.error(400, problem))
                    } else {
                        respond(.empty(204))
                    }
                }
            } else {
                respond(.error(404, "not_found"))
            }
        }
    }

    // MARK: Claude Code hooks

    private func statusLine(_ body: [String: Any], _ id: String, _ request: HTTPRequest) {
        let workspace = body["workspace"] as? [String: Any]
        // The status line also runs as a heartbeat while nothing is happening, so on its own it says
        // only that the session exists. Prompts and tool completions are what mark it as running.
        let isNew = sessions[id] == nil
        var session = touch(id, agent: "claude", cwd: (workspace?["current_dir"] as? String) ?? (body["cwd"] as? String), initial: "idle")
        // A status line comes from a terminal: whatever the desktop app lists, this is not one of its own.
        session.hasStatusLine = true
        session.fromDesktop = false
        // A status line says the session is there, not what it is doing: one that was at work
        // when the app last stopped is no better known for it.
        session.interrupted = !isNew && (sessions[id]?.interrupted ?? false)
        // A session that was already open when the bus started is as old as Claude Code says it is.
        if isNew, let age = ((body["cost"] as? [String: Any])?["total_duration_ms"] as? NSNumber)?.doubleValue, age > 0 {
            session.startedAt = config.now().addingTimeInterval(-age / 1000)
        }
        if let name = (body["model"] as? [String: Any])?["display_name"] as? String { session.model = name }
        if let used = ((body["context_window"] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue {
            session.contextPct = used
            if abs((session.contextHistory.last ?? -100) - used) >= 1 {
                session.contextHistory.append(used)
                if session.contextHistory.count > 60 { session.contextHistory.removeFirst(session.contextHistory.count - 60) }
            }
        }
        if let cost = body["cost"] as? [String: Any] {
            if let spent = (cost["total_cost_usd"] as? NSNumber)?.doubleValue { session.costUSD = spent }
            if let added = (cost["total_lines_added"] as? NSNumber)?.intValue { session.linesAdded = added }
            if let removed = (cost["total_lines_removed"] as? NSNumber)?.intValue { session.linesRemoved = removed }
        }
        // The status line script says which terminal it is running in, so the Terminal button can
        // bring that window forward and not just the app.
        for (key, header) in [("program", "X-Wingmirror-Term-Program"), ("tty", "X-Wingmirror-Tty"), ("session", "X-Wingmirror-Term-Session")] {
            if let value = request.header(header), !value.isEmpty, value.count <= 200 { session.terminal[key] = value }
        }
        noteLimits(body["rate_limits"], from: id)
        sessions[id] = session
        changed()
    }

    /// Every session repeats the quota from its own last reply. An idle session
    /// can therefore be a window behind one that is still working.
    private func noteLimits(_ value: Any?, from sessionID: String) {
        guard let windows = value as? [String: Any] else { return }
        let now = config.now().timeIntervalSince1970
        func number(_ value: Any?) -> Double? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        for (key, raw) in windows {
            guard let window = raw as? [String: Any], let used = number(window["used_percentage"]),
                  (0...100).contains(used) else { continue }
            let reset = number(window["resets_at"])
            if let field = window["resets_at"], !(field is NSNull) {
                // Milliseconds interpreted as seconds would suppress every later report.
                guard let reset, reset > now, reset < Date.distantFuture.timeIntervalSince1970 else { continue }
            }

            let reading = QuotaReading(used: used, reset: reset)
            let before = lastLimits[sessionID]?[key]
            if before == reading { continue }
            if let held = rateLimits[key], held.expiresAt > now, let heldReset = held.reading.reset {
                // A partial report or a changed figure for an older period cannot
                // replace a complete current reading or disturb its replay check.
                guard let reset, reset >= heldReset - 60 else { continue }
                // A first report may be stale. A change in the same session can
                // legitimately go down if the quota was reset early.
                if before?.reset == nil, reset <= heldReset + 60, used < held.reading.used {
                    lastLimits[sessionID, default: [:]][key] = reading
                    continue
                }
            }
            lastLimits[sessionID, default: [:]][key] = reading
            // A percentage without a reset can still be useful, but a repeated
            // heartbeat must never keep it alive beyond one whole window.
            let lifetime: TimeInterval = key == "five_hour" ? 5 * 3600 : 7 * 86_400
            rateLimits[key] = QuotaWindow(reading: reading, expiresAt: reset ?? now + lifetime, raw: window)
        }
        // Sessions come and go; what the gone ones last sent is of no use.
        if lastLimits.count > 200 { lastLimits = lastLimits.filter { sessions[$0.key] != nil } }
    }

    /// The quota for the snapshot, without any window whose reset time has passed: its figure
    /// describes a week or a five hours that are over.
    private func usageRaw(_ now: Date) -> Any {
        let current = rateLimits.filter { $0.value.expiresAt > now.timeIntervalSince1970 }.mapValues(\.raw)
        return current.isEmpty ? NSNull() : ["rate_limits": current]
    }

    private func notification(_ body: [String: Any], _ id: String) {
        var session = touch(id, agent: speaker, cwd: body["cwd"] as? String)
        if let type = body["notification_type"] as? String, let state = Bus.notificationStates[type] {
            // Claude Code says it is waiting for the next prompt, or has finished, only when no
            // permission dialog is open: a request that can no longer be tapped was settled at
            // the keyboard, or its turn was interrupted, and neither sends anything of its own.
            if !Bus.waitingStates.contains(state) {
                for action in pending.values.filter({ $0.sessionID == id && !$0.live }) { clear(action, outcome: "answered_elsewhere") }
            }
            // A permission that is still pending outranks an idle or completed notice.
            let holding = pending.values.contains { $0.sessionID == id }
            // Word that a prompt is open can come after the prompt was answered: the request it
            // speaks of was settled a moment ago and nothing is being asked now. Taken at its
            // word it would leave the card saying it needs approval until something else moved.
            let late = state == "waiting_permission" && !holding
                && (settledAt[id].map { config.now().timeIntervalSince($0) < Bus.lateNoticeSeconds } ?? false)
            trail("notice \(type) for \(speaker) \(Bus.short(id)): was \(session.state)\(late ? ", ignored as late" : ""), \(holding ? "a request is open" : "no request open")")
            if !late, !(holding && !Bus.waitingStates.contains(state)) { session.state = state }
        }
        sessions[id] = session
        changed()
    }

    private func permission(_ body: [String: Any], _ id: String, _ connection: HTTPConnection, _ respond: @escaping HTTPServer.Respond) {
        let tool = (body["tool_name"] as? String) ?? "unknown"
        let input = body["tool_input"] as? [String: Any]
        let agentID = body["agent_id"] as? String
        let described = Bus.describe(tool: tool, input: input)
        hold(agent: speaker, sessionID: id, event: body, agentID: agentID, tool: tool, input: input,
             summary: described.summary, detail: described.detail, truncated: described.truncated,
             seconds: agentID != nil ? helperHold() : speaker == "claude" ? claudeHold() : config.mainHoldSeconds,
             connection: connection, respond: respond, watched: speaker == "claude" && agentID == nil) { behavior in
            ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": behavior]]]
        }
    }

    /// How long a Claude Code session's own request is held: for as long as this version would,
    /// but never past what the connection on this Mac lets Claude Code wait. One made by an
    /// earlier version waits ten minutes until the owner updates it.
    private func claudeHold() -> TimeInterval {
        BusConfig.claudeHold(most: config.claudeHoldSeconds ?? config.mainHoldSeconds, asked: config.claudeHookTimeout != nil, installedTimeout: hookTimeout)
    }

    /// How long a helper's request is held: what the owner chose where there is a choice, at
    /// least a second, and never longer than the session's own request would be.
    private func helperHold() -> TimeInterval {
        guard let chosen = config.subagentHold?(), chosen.isFinite else { return config.subagentHoldSeconds }
        return min(max(chosen, 1), speaker == "claude" ? claudeHold() : config.mainHoldSeconds)
    }

    /// Registers a pending decision and keeps the asking request open until it is answered, cleared or lapses.
    private func hold(agent: String, sessionID id: String, event: [String: Any], agentID: String?, tool: String, input: [String: Any]?,
                      summary: String, detail: String, truncated: Bool, seconds hold: TimeInterval, connection: HTTPConnection,
                      respond: @escaping HTTPServer.Respond, choices: [String] = [], advisory: Bool = false, watched: Bool = false,
                      decision: @escaping (String) -> [String: Any]) {
        let call = ToolCall(agent: agent, tool: tool, helper: agentID, input: input, event: event)
        var session = touch(id, agent: agent, cwd: event["cwd"] as? String)
        session.state = "waiting_permission"
        sessions[id] = session
        // The same thing asked again while the first asking is still open is one question, and
        // gets the one answer. Codex asks twice at once for a single request.
        if choices.isEmpty, let same = pending.values.first(where: {
            $0.live && $0.choices.isEmpty && $0.sessionID == id && $0.call.duplicates(call)
        }) {
            same.also.append((connection.id, respond))
            return
        }
        nextSequence += 1
        // Random ids, so a card left over from an earlier run can never answer a different request.
        let actionID = "act_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        let action = Pending(id: actionID, sessionID: id, call: call,
                             summary: summary, detail: detail, truncated: truncated, createdAt: config.now(), expiresAt: config.now().addingTimeInterval(hold),
                             connectionID: connection.id, sequence: nextSequence, respond: respond, decision: decision)
        action.choices = choices
        action.advisory = advisory
        action.counted = !Bus.isSetupTest(agent)
        if action.counted { tally.held(at: action.createdAt) }
        trail("request \(tool) held for \(agent) \(Bus.short(id))\(agentID == nil ? "" : ", a helper's")\(advisory ? ", advisory" : "")")
        let timeout = DispatchWorkItem { [weak self, weak action] in
            guard let self, let action else { return }
            if action.choices.isEmpty {
                self.lapse(action, outcome: "expired", reply: true)
            } else {
                // A question nobody answered is over: there is no terminal prompt behind it to wait on.
                self.clear(action, outcome: "expired")
                self.resume(action.sessionID)
            }
            self.changed()
        }
        action.timeout = timeout
        pending[action.id] = action
        // By the clock on the wall, as `expires_at` is and as the agent's own timeout may be: a
        // hold can now last hours, and time the Mac spends asleep must count towards it.
        queue.asyncAfter(wallDeadline: .now() + hold, execute: timeout)
        // A request of a Claude Code session's own is also watched for in the session's record.
        // The answer comes back on another thread, by the request's id, and is checked again
        // on this queue: a word that comes late can never clear a request other than its own.
        if watched, let watch = config.watchPrompt {
            action.stopWatching = watch(id, action.createdAt) { [weak self] moment in
                self?.queue.async { [weak self] in self?.answeredAtItsPrompt(actionID, at: moment) }
            }
        }
        changed()
    }

    /// A tool is about to run. Only the session's own tools are followed, not a subagent's; the
    /// answer is always empty, so this never has a say in whether the tool runs.
    private func toolStart(_ body: [String: Any], _ id: String) {
        // A tool starting is not taken as a sign that an earlier request was settled. Claude Code
        // says a tool is starting before it asks whether the tool may run (the start came just
        // ahead of the request on 2.1.334), so a start says nothing of any answer, and a card
        // that lingers is a smaller fault than one that goes while the terminal waits.
        let asker = body["agent_id"] as? String
        var session = touch(id, agent: speaker, cwd: body["cwd"] as? String)
        if let asker, let tool = body["tool_name"] as? String {
            // A helper the session handed work to: followed by what it is doing now.
            let summary = String(Bus.summary(tool: tool, input: body["tool_input"] as? [String: Any]).prefix(120))
            session.helpers[asker] = (tool, summary, config.now(), nil)
            if session.helpers.count > 32, let oldest = session.helpers.min(by: { $0.value.since < $1.value.since }) { session.helpers[oldest.key] = nil }
        }
        if body["agent_id"] == nil, let tool = body["tool_name"] as? String {
            let summary = String(Bus.summary(tool: tool, input: body["tool_input"] as? [String: Any]).prefix(120))
            session.running.append((body["tool_use_id"] as? String, tool, summary, config.now()))
            session.reportsStarts = true
            // A start whose finish never came must not pile up.
            if session.running.count > 16 { session.running.removeFirst(session.running.count - 16) }
            if ["idle", "completed"].contains(session.state) { session.state = "running" }
        }
        sessions[id] = session
        changed()
    }

    private func toolDone(_ body: [String: Any], _ id: String) {
        let tool = body["tool_name"] as? String
        let input = body["tool_input"] as? [String: Any]
        let agentID = body["agent_id"] as? String
        // Most tools never needed permission. Avoid encoding their input for comparison.
        let candidates = pending.values.filter { $0.sessionID == id && $0.tool == tool && $0.choices.isEmpty }
        let match: Pending?
        if let tool, !candidates.isEmpty {
            let finished = ToolCall(agent: speaker, tool: tool, helper: agentID, input: input, event: body)
            match = finished.completed(among: candidates, call: \.call)
        } else {
            match = nil
        }
        if let action = match {
            if action.live {
                config.log("request \(action.tool) from \(speaker) ended: its tool finished after \(Int(config.now().timeIntervalSince(action.createdAt)))s with the request still held")
            }
            // Time a keyboard answer to the tool's start if Claude Code gave us its duration.
            let ran = speaker == "claude" ? (body["duration_ms"] as? NSNumber)?.doubleValue : nil
            let began = ran.flatMap { $0 >= 0 ? max(action.createdAt, config.now().addingTimeInterval(-$0 / 1000)) : nil }
            clear(action, outcome: "answered_elsewhere", answeredAt: began)
        }
        // A tool finishing means the session is working, whatever it was showing before.
        var session = touch(id, agent: speaker, cwd: body["cwd"] as? String)
        if let agentID, var helper = session.helpers[agentID] {
            helper.done = config.now()
            session.helpers[agentID] = helper
        }
        if agentID == nil, ["idle", "completed"].contains(session.state) { session.state = "running" }
        if agentID == nil, let tool {
            // The one that started is the one that finished: by its id when both gave one,
            // otherwise the oldest of that tool still running.
            let useID = body["tool_use_id"] as? String
            if let index = session.running.firstIndex(where: { useID != nil && $0.id == useID }) ?? session.running.firstIndex(where: { $0.tool == tool }) {
                session.running.remove(at: index)
            }
            // A session shown as waiting with nothing to tap was asking in its terminal: the
            // request came while the panel could not hold it. A tool whose prompt is open has
            // started and not finished, so once the session's own tools have all finished, no
            // prompt is left and it is working again. Only for a session that reports its starts;
            // without them there is no telling a prompt from a tool running beside it.
            if session.reportsStarts, session.running.isEmpty, session.state == "waiting_permission",
               !pending.values.contains(where: { $0.sessionID == id }) {
                session.state = "running"
            }
            let summary = String(Bus.summary(tool: tool, input: input).prefix(120))
            session.lastTool = (tool, summary)
            session.recentTools.append(Recent(tool: tool, summary: summary, at: config.now()))
            if session.recentTools.count > Bus.recentLimit { session.recentTools.removeFirst(session.recentTools.count - Bus.recentLimit) }
        }
        sessions[id] = session
        if match != nil { resume(id) }
        changed()
    }

    /// Every tool that was called together has been dealt with: run, failed or refused. Nothing
    /// of that caller's is waiting on a prompt any more, which is the only word the panel gets
    /// of a request that was refused at the keyboard.
    private func batchDone(_ body: [String: Any], _ id: String) {
        guard var session = sessions[id] else { return }
        let caller = body["agent_id"] as? String
        for action in pending.values.filter({ !$0.live && $0.sessionID == id && $0.agentID == caller }) { clear(action, outcome: "answered_elsewhere") }
        if caller == nil {
            session.running = []
            session.lastHeartbeat = config.now()
            sessions[id] = session
        }
        // With no request left, tappable or not, a session shown as asking is working again.
        if !pending.values.contains(where: { $0.sessionID == id }), sessions[id]?.state == "waiting_permission" { resume(id) }
        changed()
    }

    /// A helper has stopped: it is no longer at work, and a request of its that could no longer
    /// be tapped has been settled one way or the other.
    private func helperDone(_ body: [String: Any], _ id: String) {
        guard var session = sessions[id], let helper = body["agent_id"] as? String else { return }
        session.helpers[helper] = nil
        sessions[id] = session
        let theirs = pending.values.filter { !$0.live && $0.sessionID == id && $0.agentID == helper }
        for action in theirs { clear(action, outcome: "answered_elsewhere") }
        if !theirs.isEmpty { resume(id) }
        changed()
    }

    private func turn(_ body: [String: Any], _ id: String) {
        // A prompt can be typed and sent while a request is still on the screen: it waits its turn
        // behind the request, which is still being asked (seen with Claude Code on 17 Nov). So a
        // new prompt clears only what is no longer held; a request whose connection is open
        // stays until it is answered, dropped or timed out. A turn that ends clears everything
        // of the session's own, and of a helper's what can no longer be answered here. A helper's
        // request that is still held stays: a helper at work in the background goes on after the
        // session's turn has ended and can still be asking, and its request used to be let go
        // then with no decision, leaving its prompt in the terminal and nothing on the card
        // (seen 2 Dec). It goes when it is answered, when its hold runs out, or with its helper.
        let prompt = body["hook_event_name"] as? String == "UserPromptSubmit"
        let caller = body["agent_id"] as? String
        trail("turn \((body["hook_event_name"] as? String) ?? "?") for \(speaker) \(Bus.short(id)): state \(sessions[id]?.state ?? "new"), \(pending.values.filter { $0.sessionID == id }.count) request(s) on the card")
        for action in pending.values.filter({ $0.sessionID == id && !(prompt && $0.live) && !($0.live && $0.agentID != nil && $0.agentID != caller) }) {
            clear(action, outcome: "answered_elsewhere")
        }
        guard caller == nil else { return changed() }
        var session = touch(id, agent: speaker, cwd: body["cwd"] as? String)
        // A turn beginning or ending leaves nothing running: a tool that was interrupted sends no finish.
        session.running = []
        session.helpers = [:]
        sessions[id] = session
        switch body["hook_event_name"] as? String {
        // An interrupted turn has stopped as surely as a finished one.
        case "Stop", "Interrupt":
            sessions[id]?.turnEndedAt = config.now()
            resume(id, to: "idle")
        case "UserPromptSubmit": resume(id, to: "running")
        default: resume(id)
        }
        changed()
    }

    /// Claude Code says a session has ended. It is believed, but not on the instant: the card
    /// goes a few seconds later unless the session is heard from again. Cards have been seen to
    /// vanish and come back while their sessions worked (18 Nov), and an end that was not the
    /// session's own is one way that could happen; it has not been caught in the act, so each
    /// end is said in the log. One that names a helper is the helper's end, not the session's.
    ///
    /// For one of the Claude desktop app's sessions that is between turns it is not the end at
    /// all: the desktop app stops the program after each turn (seen about two minutes after
    /// the turn's Stop, with the reason `other`) and starts it again for the next. Its card
    /// stays as it is. In the middle of a turn, or while it is asking, the end is believed
    /// like any other.
    private func claudeEnded(_ body: [String: Any], _ id: String) {
        config.log("session end from claude: reason \((body["reason"] as? String) ?? "none"), helper \(body["agent_id"] != nil)")
        guard body["agent_id"] == nil else { return }
        for action in pending.values.filter({ $0.sessionID == id }) { clear(action, outcome: "session_ended") }
        guard var session = sessions[id] else { return changed() }
        session.running = []
        session.helpers = [:]
        if desktopKeeps(session), ["idle", "completed"].contains(session.state) {
            trail("session end for claude \(Bus.short(id)) not taken as its end: the desktop app lists it")
            session.fromDesktop = true
            sessions[id] = session
            return changed()
        }
        session.endedAt = config.now()
        session.endLingers = config.endGrace
        sessions[id] = session
        changed()
    }

    private func sessionEnd(_ id: String) {
        for action in pending.values.filter({ $0.sessionID == id }) { clear(action, outcome: "session_ended") }
        sessions[id] = nil
        changed()
    }

    // MARK: Codex

    /// Every Codex hook says which session it is, where, and on which model. A session first
    /// heard of is waiting for a prompt until one of its hooks says otherwise.
    private func codexSeen(_ body: [String: Any], _ id: String) {
        codexHooksSeen = true
        var session = touch(id, agent: "codex", cwd: body["cwd"] as? String, initial: "idle")
        if let model = body["model"] as? String, !model.isEmpty { session.model = model }
        session.keepsQuiet = true
        session.endedAt = nil
        sessions[id] = session
    }

    /// A Codex thread was shut down. Whatever it was asking is settled, and nothing is running,
    /// but the card stays as idle for a while: see `endedLingers`.
    private func codexEnded(_ id: String) {
        for action in pending.values.filter({ $0.sessionID == id }) { clear(action, outcome: "session_ended") }
        guard var session = sessions[id] else { return changed() }
        session.state = "idle"
        session.running = []
        session.helpers = [:]
        session.endedAt = config.now()
        sessions[id] = session
        changed()
    }

    private func codexNotify(_ body: [String: Any], _ id: String) {
        // Once the hooks are reporting, this would only add a second card for the same session:
        // the notice names it by a thread id, the hooks by a session id.
        guard !codexHooksSeen else { return }
        var session = touch(id, agent: "codex", cwd: body["cwd"] as? String)
        switch body["type"] as? String {
        case "approval-requested": session.state = "waiting_permission"
        case "agent-turn-complete":
            session.state = "completed"
            session.turnEndedAt = config.now()
        default: break
        }
        sessions[id] = session
        changed()
    }

    // MARK: GitHub Copilot

    /// Commands worth a tap before they run. Copilot hands over every request, most of which it
    /// would have allowed by itself, and Cursor every shell command; only these are held.
    static let riskyCommands: [NSRegularExpression] = [
        #"(^|[\s;&|(])rm\s"#, #"\bsudo\b"#, #"\bgit\s+push\b"#, #"\bgit\s+reset\s+--hard\b"#, #"\bgit\s+clean\b"#, #"\bgit\s+branch\s+-D\b"#,
        #"--force\b"#, #"\bdeploy\b"#, #"\bpublish\b"#, #"\bterraform\s+(apply|destroy)\b"#, #"\bkubectl\s+delete\b"#, #"\bdrop\s+(table|database)\b"#,
        #"\bgh\s+pr\s+merge\b"#, #"\bchmod\s+-R\b"#, #"\bchown\s+-R\b"#, #"\bmkfs\b"#, #"\bdd\s+if="#, #"\btruncate\b"#, #"\bkillall\b"#,
        // Deleting by other means, running what was just fetched, and throwing work away.
        #"\s-delete\b"#, #"\bshred\b"#, #"\bxargs\s+(-\S+\s+)*rm\b"#, #"\|\s*(sudo\s+)?(ba|z)?sh\b"#, #"\bgit\s+(checkout|restore)\s+(--\s+)?\."#,
        #"\bgit\s+stash\s+(drop|clear)\b"#, #"\bdocker\s+\S+\s+prune\b"#, #"\bdropdb\b"#, #"\bdiskutil\s+erase"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// The list above, and the owner's own words and phrases: a command with any of them in it,
    /// in any case, is held for the panel too.
    func looksRiskyHere(_ command: String) -> Bool {
        if Bus.looksRisky(command) { return true }
        let lowered = command.lowercased()
        return (config.riskyPhrases?() ?? []).contains { !$0.isEmpty && lowered.contains($0.lowercased()) }
    }

    static func looksRisky(_ command: String) -> Bool {
        let whole = NSRange(command.startIndex..., in: command)
        return riskyCommands.contains { $0.firstMatch(in: command, range: whole) != nil }
    }

    /// Copilot's permission request, which it sends for everything but reads and before its own
    /// rules. What it carries is not laid out in its reference, so the tool and its input are
    /// read under either spelling. A command that does not look destructive is answered at once
    /// with nothing, which leaves it to Copilot; one that does is held for the panel.
    private func copilotPermission(_ body: [String: Any], _ id: String, _ connection: HTTPConnection, _ respond: @escaping HTTPServer.Respond) {
        let tool = ((body["tool_name"] ?? body["toolName"]) as? String) ?? "unknown"
        var input = (body["tool_input"] ?? body["toolInput"] ?? body["toolArgs"]) as? [String: Any]
        // Arguments can come as JSON in a string.
        if input == nil, let text = (body["toolArgs"] ?? body["toolInput"]) as? String, let data = text.data(using: .utf8) {
            input = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        let described = Bus.describe(tool: tool, input: input)
        // A request with nothing in it that can be read is let through like any other, but it
        // is said once in the log: it means Copilot sends something other than what is read
        // here, and nothing would ever be held.
        if input == nil, !copilotShapeLogged {
            copilotShapeLogged = true
            config.log("copilot permission request had no tool input that could be read; keys: \(body.keys.sorted().joined(separator: ", "))")
        }
        guard looksRiskyHere(described.detail) else {
            changed()
            return respond(.json(200, [String: Any]()))
        }
        // The script waits a little under five minutes; the bus lets go before it does.
        hold(agent: "copilot", sessionID: id, event: body, agentID: nil, tool: tool, input: input,
             summary: described.summary, detail: described.detail, truncated: described.truncated, seconds: min(config.mainHoldSeconds, 285),
             connection: connection, respond: respond) { behavior in ["behavior": behavior] }
    }

    /// Every Copilot hook says which session it is and where. Like Codex it says when a session
    /// ends and sends nothing in between, so a session is kept through its silences, and one
    /// first heard of is waiting for a prompt until a hook says otherwise.
    private func copilotSeen(_ body: [String: Any], _ id: String) {
        var session = touch(id, agent: "copilot", cwd: body["cwd"] as? String, initial: "idle")
        session.keepsQuiet = true
        sessions[id] = session
    }

    /// Copilot's permission prompts and questions are answered in Copilot itself, and it does
    /// not say when one has been. A tool finishing, whether it ran or failed and whoever called
    /// it, is the first word that the session has moved on, so it is taken as working again.
    /// When tools are called together one can finish while another's prompt is still open, and
    /// the card then reads as running until the next notification.
    private func copilotToolDone(_ body: [String: Any], _ id: String) {
        if let session = sessions[id], Bus.waitingStates.contains(session.state) { resume(id) }
        toolDone(body, id)
    }

    /// Only the two notifications that mean the session is waiting for its owner are followed.
    /// The rest report a shell or a helper in the background, and `agent_completed`, which from
    /// Claude Code means the session has finished, here means only that a helper has.
    private func copilotNotification(_ body: [String: Any], _ id: String) {
        guard let type = body["notification_type"] as? String, ["permission_prompt", "elicitation_dialog"].contains(type) else { return changed() }
        notification(body, id)
    }

    // MARK: Cursor

    /// One of Cursor's events as the handlers shared with the other agents read it.
    ///
    /// The project is the first of `workspace_roots`: the `cwd` Cursor gives with a tool is the
    /// folder that tool runs in, and can be empty. The two events that begin and end a turn
    /// are given the names those handlers know. A tool called by a subagent carries
    /// `parent_tool_call_id`, which is read as the helper it belongs to; that field is in the
    /// editor's own code (3.30.14) and not in Cursor's reference.
    static func cursorBody(_ sent: [String: Any], _ event: String) -> [String: Any] {
        var body = sent
        let folders = ((sent["workspace_roots"] as? [Any]) ?? []).compactMap { $0 as? String } + [(sent["cwd"] as? String) ?? ""]
        body["cwd"] = folders.first { !$0.isEmpty }
        switch event {
        case "prompt": body["hook_event_name"] = "UserPromptSubmit"
        case "stop": body["hook_event_name"] = "Stop"
        default: break
        }
        body["agent_id"] = (sent["parent_tool_call_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return body
    }

    /// Every Cursor hook says which conversation it is, in which folder and on which model. One
    /// first heard of is waiting for a prompt until a hook says otherwise.
    ///
    /// A session that has said it started, or begun or ended a turn, is one whose Cursor also
    /// says when it stops and ends, so it is kept through its silences. One known only by its
    /// tools comes from a Cursor that sends nothing else (its command line tool of January
    /// 2026 is one), and goes like any session that has stopped being heard from.
    private func cursorSeen(_ body: [String: Any], _ id: String, saysWhenItStops: Bool) {
        var session = touch(id, agent: "cursor", cwd: body["cwd"] as? String, initial: "idle")
        // "unknown" is what the editor writes when it has no model to name.
        if let model = body["model"] as? String, !model.isEmpty, model != "unknown" { session.model = model }
        if saysWhenItStops { session.keepsQuiet = true }
        sessions[id] = session
    }

    /// A shell command about to run, which Cursor sends for every one of them and before its
    /// own rules. One that does not look destructive is answered at once with nothing, which
    /// is no answer and leaves it to Cursor; one that does is held for the panel.
    ///
    /// Deny refuses the command. Approve does not run it: Cursor acts on a refusal and on a
    /// request to ask, and treats "allow" as no answer (read in the editor, 3.30.14), so its
    /// own allowlist and run mode still decide, and it may ask again at the keyboard. The
    /// request is marked advisory for that reason.
    private func cursorPermission(_ body: [String: Any], _ id: String, _ connection: HTTPConnection, _ respond: @escaping HTTPServer.Respond) {
        guard let command = body["command"] as? String, looksRiskyHere(command) else {
            changed()
            return respond(.empty(200))
        }
        let input: [String: Any] = ["command": command]
        let described = Bus.describe(tool: "Shell", input: input)
        // The script waits a little under five minutes; the bus lets go before it does.
        hold(agent: "cursor", sessionID: id, event: body, agentID: body["agent_id"] as? String, tool: "Shell", input: input,
             summary: described.summary, detail: described.detail, truncated: described.truncated, seconds: min(config.mainHoldSeconds, 285),
             connection: connection, respond: respond, advisory: true) { behavior in
            guard behavior == "deny" else { return ["permission": "allow"] }
            return ["permission": "deny", "user_message": "Denied on the Wingmirror panel.", "agent_message": "The owner denied this command on the Wingmirror panel."]
        }
    }

    // MARK: any other agent

    static func isAgentName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 32 && name.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" }
    }

    private static let sessionStates: Set<String> = ["running", "waiting_permission", "needs_input", "idle", "completed"]

    /// One endpoint for agents without an adapter of their own: report a session, update it, or end it.
    /// Returns a description of what is wrong with the body, or nil.
    private func agentEvent(_ agent: String, _ body: [String: Any], _ id: String) -> String? {
        if body["ended"] as? Bool == true {
            sessionEnd(id)
            return nil
        }
        if let state = body["state"] {
            guard let state = state as? String, Bus.sessionStates.contains(state) else { return "unknown_state" }
        }
        if let pct = body["context_pct"], !(pct is NSNull) {
            guard let number = pct as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return "context_pct_must_be_a_number" }
        }
        var session = touch(id, agent: agent, cwd: body["cwd"] as? String)
        if let model = body["model"] as? String { session.model = model }
        if let pct = (body["context_pct"] as? NSNumber)?.doubleValue { session.contextPct = pct }
        // An agent that says when its sessions end is kept through its silences, as Codex is.
        if let ends = body["reports_end"] as? Bool { session.keepsQuiet = ends }
        // What it is doing this moment, in its own words; it stands until the next is sent.
        if let activity = body["activity"] as? String {
            let line = String(activity.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(120))
            session.running = line.isEmpty ? [] : [(nil, line, line, config.now())]
        }
        if let state = body["state"] as? String {
            if !Bus.waitingStates.contains(state) {
                // The agent has moved on by itself, so a request that already lapsed is settled.
                for action in pending.values.filter({ $0.sessionID == id && !$0.live }) { clear(action, outcome: "answered_elsewhere") }
            }
            // A request that can still be tapped outranks a report of being idle or done.
            let holding = pending.values.contains { $0.sessionID == id }
            if !(holding && !Bus.waitingStates.contains(state)) { session.state = state }
            // Nothing is in hand once it stops.
            if state != "running" { session.running = [] }
        }
        sessions[id] = session
        changed()
        return nil
    }

    /// Ask-and-wait for agents without an adapter: held like a Claude Code permission request,
    /// answered with `{"behavior": "allow" | "deny"}` or an empty body when nobody decided.
    private func agentPermission(_ agent: String, _ body: [String: Any], _ id: String, _ connection: HTTPConnection, _ respond: @escaping HTTPServer.Respond) {
        let tool = (body["tool"] as? String) ?? "unknown"
        let text = (body["summary"] as? String) ?? tool
        let requested = (body["hold_seconds"] as? NSNumber)?.doubleValue ?? config.mainHoldSeconds
        // The one text is both what the card shows and what is read before approving.
        let cut = text.count > Bus.detailLimit
        hold(agent: agent, sessionID: id, event: body, agentID: nil, tool: tool, input: ["summary": text],
             summary: String(text.prefix(Bus.summaryLimit)), detail: cut ? String(text.prefix(Bus.detailLimit)) : text, truncated: cut, seconds: min(max(requested, 1), config.mainHoldSeconds),
             connection: connection, respond: respond, advisory: true) { behavior in ["behavior": behavior] }
    }

    // MARK: cards and questions from an agent

    /// One line of an agent's text: trimmed, on one line unless it may run to several, and cut.
    private static func text(_ value: Any?, limit: Int, lines: Bool = false) -> String? {
        guard var text = value as? String else { return nil }
        if !lines { text = text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(limit))
    }

    /// Puts a note on the panel, changes one the agent put there before, or takes it away.
    /// `{id?, title, text?, progress?, ttl_seconds?, session_id?}`, or `{id, remove: true}`.
    private func agentCard(_ agent: String, _ body: [String: Any]) -> HTTPResponse {
        let now = config.now()
        let given = (body["id"] as? String).flatMap { id in id.count <= 64 && !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) } ? id : nil }
        if body["id"] != nil, given == nil { return .error(400, "id_must_be_letters_digits_dots_dashes") }
        if body["remove"] as? Bool == true {
            guard let given else { return .error(400, "remove_needs_an_id") }
            if cards.removeValue(forKey: "\(agent)/\(given)") != nil { changed() }
            return .json(200, ["id": given, "removed": true])
        }
        guard let title = Bus.text(body["title"], limit: 80) else { return .error(400, "card_needs_a_title") }
        // A card need not come from a session, but it does come from the agent.
        heard(agent)
        var progress: Double?
        if let raw = body["progress"], !(raw is NSNull) {
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), (0...100).contains(number.doubleValue) else { return .error(400, "progress_is_0_to_100") }
            progress = number.doubleValue
        }
        // No more than one a second on average, and no more than twenty on show, from any one agent.
        let recent = (cardPosts[agent] ?? []).filter { now.timeIntervalSince($0) < 60 }
        guard recent.count < 60 else { return .error(429, "too_many_cards") }
        cardPosts[agent] = recent + [now]
        let id = given ?? String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        let key = "\(agent)/\(id)"
        let life = min(max((body["ttl_seconds"] as? NSNumber)?.doubleValue ?? 900, 5), 86_400)
        var card = cards[key] ?? Card(key: key, agent: agent, sessionID: nil, title: title, text: "", progress: nil, createdAt: now, updatedAt: now, expiresAt: now)
        card.title = title
        card.text = Bus.text(body["text"], limit: 400, lines: true) ?? ""
        card.progress = progress
        card.sessionID = (body["session_id"] as? String).map { Bus.genericID(agent, $0) }
        card.updatedAt = now
        card.expiresAt = now.addingTimeInterval(life)
        cards[key] = card
        let theirs = cards.values.filter { $0.agent == agent }.sorted { $0.updatedAt < $1.updatedAt }
        for old in theirs.dropLast(20) { cards[old.key] = nil }
        changed()
        return .json(200, ["id": id])
    }

    /// Asks the owner a question with two to four answers and waits for a tap, like a permission
    /// request. Answers `{"choice": "<the answer>", "index": n}`, or an empty body when nobody
    /// chose. The answers are words on buttons: an agent cannot say what a button does.
    private func agentAsk(_ agent: String, _ body: [String: Any], _ connection: HTTPConnection, _ respond: @escaping HTTPServer.Respond) {
        guard let question = Bus.text(body["question"], limit: 300, lines: true) else { return respond(.error(400, "ask_needs_a_question")) }
        let choices = ((body["choices"] as? [Any]) ?? []).compactMap { Bus.text($0, limit: 40) }
        guard (2...4).contains(choices.count), choices.count == (body["choices"] as? [Any])?.count, Set(choices).count == choices.count else {
            return respond(.error(400, "ask_needs_two_to_four_different_choices"))
        }
        let session = Bus.genericID(agent, (body["session_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? agent)
        // One question at a time from a session: a second would hide behind the first.
        guard !pending.values.contains(where: { $0.live && $0.sessionID == session && !$0.choices.isEmpty }) else { return respond(.error(409, "already_asking")) }
        let requested = (body["hold_seconds"] as? NSNumber)?.doubleValue ?? 300
        hold(agent: agent, sessionID: session, event: body, agentID: nil, tool: "Question", input: nil,
             summary: question, detail: question, truncated: false, seconds: min(max(requested, 1), config.mainHoldSeconds),
             connection: connection, respond: respond, choices: choices) { _ in [:] }
    }

    // MARK: actions

    private func action(_ id: String, _ request: HTTPRequest, _ respond: HTTPServer.Respond) {
        let body = object(request) ?? [:]
        if id == "dismiss_card" {
            guard let key = body["id"] as? String, cards.removeValue(forKey: key) != nil else { return respond(.error(404, "unknown_card")) }
            changed()
            return respond(.json(200, ["ok": true]))
        }
        if id == "run_action" {
            guard let run = config.runOwnerAction, let name = body["id"] as? String, !name.isEmpty else { return respond(.error(404, "unknown_action")) }
            if let problem = run(name) { return respond(.error(400, problem)) }
            return respond(.json(200, ["ok": true]))
        }
        if id == "choose_logo" || id == "remove_logo" {
            // The settings area asking the app for what only the Mac can do. The file is chosen
            // there, by the owner; nothing in the request says which file or where.
            guard let work = id == "choose_logo" ? config.chooseLogo : config.removeLogo else { return respond(.error(400, "no_logo_in_this_run")) }
            if let problem = work() { return respond(.error(400, problem)) }
            // A logo taken away is gone from the bar at once, not at the next look round.
            if noteLogo() { changed() }
            return respond(.json(200, ["ok": true]))
        }
        if id == "show_hidden" {
            // Brings back cards the owner put away: the one named, or every one of them.
            let named = body["session_id"] as? String
            if let named, sessions[named] == nil { return respond(.error(404, "unknown_session")) }
            var shown = 0
            for (key, session) in sessions where isPutAway(session) && (named == nil || key == named) {
                var back = session
                back.putAwayIn = nil
                sessions[key] = back
                shown += 1
            }
            if shown > 0 { changed() }
            return respond(.json(200, ["ok": true, "shown": shown]))
        }
        if id == "hide_session" || id == "end_session" {
            guard let sessionID = body["session_id"] as? String, var session = sessions[sessionID] else { return respond(.error(404, "unknown_session")) }
            // A request that can still be answered is answered first: hiding it would leave the
            // agent waiting on a card nobody can see.
            guard !pending.values.contains(where: { $0.live && $0.sessionID == sessionID }) else { return respond(.error(409, "has_request")) }
            if id == "end_session" {
                // Only where the session's own process can be found for certain.
                guard session.claudeCode, let end = config.endSession else { return respond(.error(400, "cannot_end")) }
                // One of the desktop app's sessions has no terminal, and between turns no
                // program either; one that is running is younger than its card, since it is
                // started afresh for each turn. Looking for it by its folder could only ever
                // find some other session working there, so it is not looked for at all.
                guard !desktopKeeps(session) else { return respond(.error(409, "in_desktop_app")) }
                guard end(session.cwd, session.terminal, session.startedAt) else { return respond(.error(409, "not_found")) }
                config.log("ended session \(sessionID) from the panel")
            }
            for action in pending.values.filter({ $0.sessionID == sessionID }) { clear(action, outcome: "answered_elsewhere") }
            session.putAwayIn = session.state
            sessions[sessionID] = session
            changed()
            return respond(.json(200, ["ok": true]))
        }
        if id == "open_terminal" {
            guard let sessionID = body["session_id"] as? String, let session = sessions[sessionID] else { return respond(.error(404, "unknown_session")) }
            if let open = config.openSessionTerminal { open(sessionID, session.agent, session.cwd, session.terminal) } else { config.openTerminal(sessionID, session.agent, session.cwd) }
            return respond(.json(200, ["ok": true]))
        }
        guard let held = pending[id], held.live else {
            if let outcome = resolved[id] { return respond(.json(409, ["error": "already_resolved", "outcome": outcome])) }
            return respond(.error(404, "unknown_action"))
        }
        if !held.choices.isEmpty {
            // A question: the answer is one of the choices it was asked with, by its place.
            guard let number = body["choice"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), held.choices.indices.contains(number.intValue) else {
                return respond(.error(400, "choice_must_be_one_of_the_choices"))
            }
            let chosen = held.choices[number.intValue]
            clear(held, body: ["choice": chosen, "index": number.intValue], outcome: "answered")
            noteDecision(held, outcome: "answered", answer: chosen)
            resume(held.sessionID)
            changed()
            return respond(.json(200, ["ok": true, "id": id, "choice": chosen]))
        }
        guard let behavior = body["behavior"] as? String, behavior == "allow" || behavior == "deny" else {
            return respond(.error(400, "behavior_must_be_allow_or_deny"))
        }
        if behavior == "allow", !held.canApprove {
            // Leave the request live so it can still be denied here or settled by its caller.
            return respond(.error(409, "request_too_long_to_approve"))
        }
        clear(held, body: held.decision(behavior), outcome: behavior)
        noteDecision(held, outcome: behavior == "allow" ? "approved" : "denied")
        resume(held.sessionID)
        changed()
        respond(.json(200, ["ok": true, "id": id, "behavior": behavior]))
    }

    // MARK: layout

    private func putLayout(_ request: HTTPRequest, _ respond: HTTPServer.Respond) {
        guard let body = object(request), body["pages"] is [Any] else { return respond(.error(400, "layout_needs_pages")) }
        if let problem = Bus.layoutProblem(body) { return respond(.error(400, problem)) }
        do { try SettingsStore.save(body, to: config.layoutURL) }
        catch { return respond(SettingsStore.failure("layout", "Your existing layout is unchanged.")) }
        layout = body
        noteWanted()
        changed()
        respond(.json(200, layout))
    }

    // MARK: the owner's widgets

    private func widgetJSON(_ widget: WidgetInfo) -> [String: Any] {
        var out = widget.json
        if !widget.builtIn {
            // A grant counts only while the widget is byte for byte what it was when granted.
            out["revision"] = widgetSignatures[widget.id]
            out["granted"] = grants.allowed(widget.id, revision: widgetSignatures[widget.id])
        }
        return out
    }

    private static func revisions(_ widgets: [WidgetInfo]) -> [String: String] {
        var result: [String: String] = [:]
        for widget in widgets { result[widget.id] = widget.verified?.revision }
        return result
    }

    private func widgetsSeen(_ widgets: [WidgetInfo]) {
        let seen = Self.revisions(widgets)
        guard !stopped, seen != widgetSignatures else { return }
        files.custom = widgets
        widgetSignatures = seen
        noteWanted()
        // A widget that changed, or went away, loses whatever it had been granted.
        grants.revokeChanged(seen)
        if grants.needsRetry { config.log("widget permissions withdrawn, could not save, will retry") }
        widgetsVersion += 1
        changed()
    }

    /// Grants one of the owner's widgets some of the guarded actions. Only the app can do this:
    /// the request must carry the token the app was started with, which the panel's page never sees.
    private func putGrants(_ id: String, _ request: HTTPRequest, _ respond: HTTPServer.Respond) {
        guard let token = config.adminToken, !token.isEmpty, request.header("X-Wingmirror-Admin") == token else {
            config.log("refused PUT \(request.path): not from the app")
            return respond(.error(403, "only_the_app_can_grant"))
        }
        guard let widget = files.widgets.first(where: { $0.id == id }), !widget.builtIn else { return respond(.error(404, "unknown_widget")) }
        guard let actions = object(request)?["actions"] as? [String], actions.allSatisfy({ Bus.guardedActions.contains($0) }) else {
            return respond(.error(400, "actions_must_be_guarded_actions"))
        }
        // An action the widget does not ask for in its manifest is not granted either.
        let asked = (widget.manifest["actions"] as? [String]) ?? []
        let given = actions.filter { asked.contains($0) }
        guard let signature = widget.verified?.revision else { return respond(.error(409, "widget_changed")) }
        if let revision = object(request)?["revision"] as? String, revision != signature {
            return respond(.json(409, ["error": "widget_changed", "reason": "The widget changed. Reopen the menu and review this version."]))
        }
        let saved = grants.set(id, revision: signature, actions: given)
        widgetsVersion += 1
        changed()
        guard saved else {
            let reason = grants.needsRetry ? "Permission withdrawn. Wingmirror will retry saving the change." : "No new permissions were granted."
            return respond(SettingsStore.failure("widget_grants", reason))
        }
        respond(.json(200, ["id": id, "granted": given]))
    }

    /// What is wrong with a layout's shape, or nil. Whether a widget exists or a size is one its
    /// manifest allows is the panel's business: an unknown widget is simply not drawn.
    public static func layoutProblem(_ layout: [String: Any]) -> String? {
        guard let pages = layout["pages"] as? [[String: Any]] else { return "pages_must_be_objects" }
        guard pages.count <= 12 else { return "too_many_pages" }
        /// What is wrong with the widgets placed on one page, or nil.
        func placed(_ widgets: [[String: Any]]) -> String? {
            guard widgets.count <= 48 else { return "too_many_widgets" }
            for slot in widgets {
                guard let id = slot["widget"] as? String, !id.isEmpty else { return "widget_needs_an_id" }
                for key in ["col", "row", "cols", "rows"] {
                    guard let value = integer(slot[key]), (0...24).contains(value) else { return "widget_\(key)_must_be_a_whole_number" }
                }
                if let settings = slot["settings"], !(settings is [String: Any]) { return "widget_settings_must_be_an_object" }
            }
            return nil
        }
        for page in pages {
            guard let widgets = page["widgets"] as? [[String: Any]] else { return "page_needs_widgets" }
            if let name = page["name"], !(name is String) { return "page_name_must_be_text" }
            if let problem = placed(widgets) { return problem }
        }
        // The ambient page, where a layout has arranged one: widgets placed by the same rules as on
        // a page. One saved before there was such a thing has no `ambient`, and is sound without.
        if let ambient = layout["ambient"] {
            guard let widgets = (ambient as? [String: Any])?["widgets"] as? [[String: Any]] else { return "ambient_needs_widgets" }
            if let problem = placed(widgets) { return problem }
        }
        return nil
    }

    // MARK: display

    /// Runs one call against the panel off the bus queue, stores what it returns, then answers.
    private func callDisplay(_ respond: HTTPServer.Respond? = nil, then: (@Sendable (Bus, Bool) -> Void)? = nil,
                             _ work: @escaping @Sendable (DisplayControlling) throws -> DisplayState) {
        displayQueue.async { [weak self] in
            guard let self else { return }
            // Only the fixed driver reference is used off the bus queue. The result is a value.
            let result = Result { try work(self.display) }
            self.queue.async {
                guard !self.stopped else { return }
                let before = self.displayState
                switch result {
                case .success(let state):
                    self.displayState = state
                    respond?(.json(200, state.json))
                case .failure(let error as BadRequest):
                    respond?(.error(400, error.reason))
                case .failure(DisplayError.recoveryUnavailable):
                    // The panel is still reachable. Keep the existing state and wake controls.
                    let reason = "Could not save the brightness for waking the panel. Check that Application Support is writable and try again."
                    respond?(.json(500, ["error": "display_recovery_not_saved", "reason": reason]))
                    if respond == nil { self.config.log("display: " + reason) }
                case .failure(let error):
                    self.displayState = nil
                    var reason = "\(error)"
                    if case DisplayError.unavailable(let why) = error { reason = why }
                    respond?(.json(503, ["error": "display_unavailable", "reason": reason]))
                }
                if case .success = result { then?(self, true) } else { then?(self, false) }
                if before != self.displayState { self.changed() }
            }
        }
    }

    private func refreshDisplay() {
        callDisplay { try $0.read() }
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double == double.rounded() ? Int(double) : nil
    }

    private func putDisplay(_ request: HTTPRequest, _ respond: @escaping HTTPServer.Respond) {
        guard let body = object(request) else { return respond(.error(400, "invalid_json")) }
        // Input source and colour gain are never writable; anything outside this list is refused.
        let allowed: Set<String> = ["brightness", "contrast", "power", "preset", "sharpness"]
        if let extra = body.keys.sorted().first(where: { !allowed.contains($0) }) { return respond(.error(400, "unsupported_field_\(extra)")) }
        // Shape first, so a bad request is a 400 whether or not the panel is there.
        var changes = DisplayChanges()
        for key in ["brightness", "contrast", "sharpness", "preset"] {
            guard let raw = body[key] else { continue }
            guard let value = Bus.integer(raw) else { return respond(.error(400, "\(key)_must_be_an_integer")) }
            switch key {
            case "brightness": changes.brightness = value
            case "contrast": changes.contrast = value
            case "sharpness": changes.sharpness = value
            default: changes.preset = value
            }
        }
        if let raw = body["power"] {
            guard let value = raw as? String, ["on", "blank", "standby"].contains(value) else { return respond(.error(400, "power_must_be_on_blank_or_standby")) }
            changes.power = value
        }
        let wanted = changes
        // The limits come from a fresh read, then everything is clamped to what the panel reported.
        callDisplay(respond, then: { bus, success in
            guard success else { return }
            // A person moved it: the rules leave it alone for a while.
            bus.manualUntil = bus.config.now().addingTimeInterval(bus.config.manualOverrideSeconds)
            if wanted.power != nil { bus.rulesBlanked = false }
        }) { display in
            let limits = try display.read()
            var clamped = wanted
            if let value = clamped.brightness { clamped.brightness = min(max(value, 0), limits.maxBrightness) }
            if let value = clamped.contrast { clamped.contrast = min(max(value, 0), limits.maxContrast) }
            if let value = clamped.sharpness { clamped.sharpness = min(max(value, 0), limits.maxSharpness) }
            if let preset = clamped.preset, !limits.presets.contains(preset) { throw BadRequest(reason: "unknown_preset") }
            return clamped.isEmpty ? limits : try display.apply(clamped)
        }
    }

    private struct BadRequest: Error { let reason: String }

    // MARK: display rules

    /// What is wrong with one rule's value, or nil.
    static func ruleProblem(_ key: String, _ value: Any) -> String? {
        if value is NSNull { return ["wake_on_attention", "blank_mode"].contains(key) ? "\(key)_cannot_be_null" : nil }
        switch key {
        case "calm_brightness", "attention_brightness":
            guard let level = integer(value), (0...100).contains(level) else { return "\(key)_must_be_0_to_100_or_null" }
        case "blank_after_idle_minutes":
            guard let minutes = (value as? NSNumber)?.doubleValue, CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(), minutes > 0 else { return "blank_after_idle_minutes_must_be_positive_or_null" }
        case "wake_on_attention":
            guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { return "wake_on_attention_must_be_true_or_false" }
        case "blank_mode":
            guard let mode = value as? String, mode == "standby" || mode == "blank" else { return "blank_mode_must_be_standby_or_blank" }
        case "schedule":
            guard let window = value as? [String: Any], minutes(window["from"]) != nil, minutes(window["to"]) != nil else { return "schedule_needs_from_and_to_as_HH:MM_or_null" }
        default:
            return "unsupported_field_\(key)"
        }
        return nil
    }

    /// "HH:MM" as minutes past midnight.
    private static func minutes(_ value: Any?) -> Int? {
        guard let text = value as? String else { return nil }
        let parts = text.split(separator: ":")
        guard parts.count == 2, let hours = Int(parts[0]), let mins = Int(parts[1]), (0..<24).contains(hours), (0..<60).contains(mins) else { return nil }
        return hours * 60 + mins
    }

    private func scheduleActive(_ now: Date) -> Bool {
        guard let window = rules["schedule"] as? [String: Any], let from = Bus.minutes(window["from"]), let to = Bus.minutes(window["to"]), from != to else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        // A window that runs past midnight (23:00 to 07:00) is the two ends of the day.
        return from < to ? (from..<to).contains(minute) : minute >= from || minute < to
    }

    /// Drives the panel from what the agents are doing and from the clock.
    ///
    /// An agent needing you wakes the panel whatever blanked it, if `wake_on_attention` is on. A
    /// schedule or idle time blanks it. Brightness follows calm or attention. A manual change
    /// holds all of this off for a while, except the wake. Nothing is written unless it differs
    /// from what the panel already shows.
    private func evaluateRules() {
        guard !ruleInFlight, let state = displayState else { return }
        let now = config.now()
        // The setup window's test question is not an agent needing anyone, nor one at work.
        let agents = sessions.values.filter { !Bus.isSetupTest($0.agent) }
        let attention = agents.contains { Bus.waitingStates.contains($0.state) }
        if attention || agents.contains(where: { $0.state == "running" }) { lastBusy = now }
        let wake = attention && rules["wake_on_attention"] as? Bool == true
        let suspended = manualUntil.map { now < $0 } ?? false
        let idleLimit = (rules["blank_after_idle_minutes"] as? NSNumber)?.doubleValue
        let wantBlank = scheduleActive(now) || (idleLimit.map { now.timeIntervalSince(lastBusy) >= $0 * 60 } ?? false)

        var changes = DisplayChanges()
        var blankedByRules = rulesBlanked
        if state.power != "on" {
            if wake || (rulesBlanked && !wantBlank && !suspended) {
                changes.power = "on"
                blankedByRules = false
            }
        } else if wantBlank, !wake, !suspended {
            if let nextBlankAttempt, now < nextBlankAttempt { return }
            changes.power = rules["blank_mode"] as? String == "blank" ? "blank" : "standby"
            blankedByRules = true
        }
        if (changes.power ?? state.power) == "on", !suspended,
           let level = Bus.integer(rules[attention ? "attention_brightness" : "calm_brightness"]) {
            let target = min(max(level, 0), state.maxBrightness)
            if target != state.brightness { changes.brightness = target }
        }
        guard !changes.isEmpty else { return }
        ruleInFlight = true
        callDisplay(nil, then: { [blankedByRules] bus, success in
            bus.ruleInFlight = false
            if success {
                bus.rulesBlanked = blankedByRules
                bus.nextBlankAttempt = nil
            } else if blankedByRules {
                // A full disk should not trigger a write on every agent event.
                bus.nextBlankAttempt = bus.config.now().addingTimeInterval(60)
            }
        }) { [changes] in try $0.apply(changes) }
    }

    private func putRules(_ request: HTTPRequest, _ respond: HTTPServer.Respond) {
        guard let body = object(request) else { return respond(.error(400, "invalid_json")) }
        for key in body.keys.sorted() {
            if let problem = Bus.ruleProblem(key, body[key]!) { return respond(.error(400, problem)) }
        }
        let proposed = rules.merging(body) { _, new in new }
        do { try SettingsStore.save(proposed, to: config.rulesURL) }
        catch { return respond(SettingsStore.failure("display_rules", "Your existing display rules are unchanged.")) }
        rules = proposed
        respond(.json(200, rules))
        evaluateRules()
    }
}
