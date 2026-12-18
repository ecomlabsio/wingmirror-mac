import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import WingmirrorBus
import WingmirrorDiagnostics
import WingmirrorHooks
import WingmirrorPanel
import WingmirrorShopify
import WingmirrorTouch

struct AppOptions {
    var port: UInt16
    /// A test panel must never point the owner's hooks at its temporary port.
    var canManageConnections: Bool { port == RunMode.livePort && !demo && snapshot == nil && setupSnapshot == nil && shopifySnapshot == nil }
    /// Show the panel in an ordinary window even when the Edge is attached.
    var preferWindow = false
    /// A one-time request, independent of the saved automatic idle delay.
    var startAmbient = false
    /// Render the panel off screen, write a PNG here, report checks and quit.
    var snapshot: URL?
    /// Use the same isolated panel for demonstration snapshots as the menu's Show Demo.
    var demo = false
    /// In snapshot mode, press the first Approve button before the picture is taken.
    var tapApprove = false
    /// In snapshot mode, have every widget try a guarded action and an unlisted topic.
    var gateCheck = false
    /// In snapshot mode, which page of the layout to show.
    var page = 0
    /// Lets the app, and only the app, grant a widget the guarded actions.
    var adminToken: String?
    /// The secret the panel's page sends with anything that answers a request or changes a setting.
    var panelToken: String?
    /// Where the owner's logo is kept, when this run has one.
    var logoFolder: URL?
    /// Where the owner's own pictures for agents are kept, when this run has any.
    var agentIconsFolder: URL?
    /// In snapshot mode, JavaScript to run in the panel's own page before the picture is taken.
    var evaluate: String?
    /// In snapshot mode, points (from the panel's top left) to tap, in order, the way a touch would be delivered.
    /// The owner's list of words that make a command one to ask about, for the menu to open.
    var riskyFile: URL?
    var injectTaps: [CGPoint] = []
    /// Fingers held still, then dragged from one point to another and lifted.
    var injectDrags: [(from: CGPoint, to: CGPoint)] = []
    /// In snapshot mode, the injected touches go down and are then lost, as when the controller
    /// is unplugged under a finger, instead of being lifted.
    var injectLost = false
    /// Draw the setup window to this file and quit, without showing anything.
    var setupSnapshot: URL?
    /// The same for the window that connects a Shopify store, as it opens.
    var shopifySnapshot: URL?
    /// Whether diagnostics are being recorded as the app opens.
    var diagnostics = false
    /// In snapshot mode, the size of the view the panel is drawn into, when it is not the panel's own.
    var viewSize: CGSize?
    /// A run on a spare port behaves as a Mac with no Edge does: its controls do not answer.
    var noEdge = false
    /// In snapshot mode, how long the page is given before the picture, when four seconds is
    /// not enough: figures that are fetched over the network take longer to arrive.
    var settle: TimeInterval?
}

/// How many sessions are waiting for their owner, worked out from the state the bus sends.
/// How long a request from a helper (a subagent of a Claude Code session) stays on the panel
/// before it is let go. Claude Code does not show the prompt of a helper working in the
/// background in the terminal until then, so the choice is a trade: longer keeps the panel in
/// charge for longer, and keeps the prompt from whoever is at the keyboard for as long. Half a
/// minute is the shortest choice. The default is five minutes.
enum HelperHold {
    static let key = "helperHoldSeconds"
    static let choices: [(title: String, seconds: TimeInterval)] = [("30 Seconds", 30), ("2 Minutes", 120), ("5 Minutes", 300), ("15 Minutes", 900), ("1 Hour", 3600)]
    /// What it does out of the box: long enough to answer from the panel without hurry.
    static let usual: TimeInterval = 300

    /// What a stored figure means: one of the choices, and five minutes for anything else.
    static func seconds(_ stored: Double) -> TimeInterval {
        choices.first { $0.seconds == stored }?.seconds ?? usual
    }
}

/// A session counts when it is waiting for a decision or for an answer, which is the bus's own
/// test for brightening and waking the panel; one the owner took off the panel is not in the
/// state, so it is not counted.
enum Waiting {
    static let states: Set<String> = ["waiting_permission", "needs_input"]

    static func count(in state: [String: Any]?) -> Int {
        // The setup window's own test question is not somebody waiting.
        ((state?["sessions"] as? [[String: Any]]) ?? []).filter { states.contains($0["state"] as? String ?? "") && $0["agent"] as? String != SetupTrial.agent }.count
    }

    /// The menu's line for it, which is also what the icon says when the pointer rests on it.
    static func line(_ count: Int) -> String {
        count == 1 ? "1 session is waiting for you on the panel" : "\(count) sessions are waiting for you on the panel"
    }
}

/// How the app asks its own bus, and GitHub for the latest release. Nothing that comes back is
/// kept: the shared session writes every answer it may cache to a file in the Caches folder,
/// and the bus's answers include what the agents are asking to run. The icon's count alone is
/// asked for every five seconds, which was the whole state on disk again each time.
enum OwnRequests {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    /// What the shared session keeps in an app's folder under Caches: its index, and a folder
    /// of the larger answers, one file each. WebKit's own folder there is not among them.
    static let keptNames = ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData"]

    /// This app's folder under Caches, or nil when it is not running as an app.
    static var cacheFolder: URL? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent(id, isDirectory: true)
    }

    /// Takes away what earlier versions left there through the shared session. The files are
    /// removed, not emptied: an index that is only emptied keeps what it held until it is
    /// next written over.
    static func forgetWhatWasKept(in folder: URL? = cacheFolder) {
        guard let folder else { return }
        for name in keptNames { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}

/// What is asked before the menu does something that one click cannot take back: what will
/// happen, what is kept, and the word on the button that goes ahead.
struct Confirmation: Equatable {
    var title: String
    var detail: String
    var proceed: String

    /// Asks, and does the work only on a yes. Says whether it went ahead.
    @discardableResult
    func run(ask: (Confirmation) -> Bool, then work: () -> Void) -> Bool {
        guard ask(self) else { return false }
        work()
        return true
    }

    private static let backupBeside = "kept beside it, with .wingmirror-backup and the date and time added to its name"

    static func disconnectClaude(settings: String) -> Confirmation {
        Confirmation(title: "Disconnect Claude Code?",
                     detail: "Wingmirror's status line and hooks are taken out of \(settings). The status line you had before is put back, and your own hooks and everything else in the file stay. A backup of the file as it is now is \(backupBeside). Sessions then stop appearing on the panel, and ask for approval in the terminal as they did before.",
                     proceed: "Disconnect")
    }

    /// Codex is connected through its hooks file, through the notify setting, or through both.
    static func disconnectCodex(hooks: String?, config: String?) -> Confirmation {
        var parts: [String] = []
        if let hooks { parts.append("Wingmirror's hooks are taken out of \(hooks), and everything else in it stays.") }
        if let config { parts.append("The notify setting in \(config) goes back to exactly what it was.") }
        if hooks != nil, config != nil {
            parts.append("A backup of each file as it is now is \(backupBeside).")
        } else if hooks != nil || config != nil {
            parts.append("A backup of the file as it is now is \(backupBeside).")
        } else {
            parts.append("Nothing of Wingmirror's was found in Codex's files, so only its own scripts are cleared away.")
        }
        parts.append("Codex sessions then stop appearing on the panel, and Codex asks for approval in its own way.")
        return Confirmation(title: "Disconnect Codex?", detail: parts.joined(separator: " "), proceed: "Disconnect")
    }

    static func disconnectCopilot(file: String) -> Confirmation {
        Confirmation(title: "Disconnect GitHub Copilot?",
                     detail: "\(file) is deleted. It is a file Wingmirror wrote and holds nothing of yours, so no copy is kept; Connect writes it again. Nothing else of Copilot's is changed. Copilot sessions then stop appearing on the panel.",
                     proceed: "Disconnect")
    }

    static func disconnectCursor(file: String, kept: String) -> Confirmation {
        Confirmation(title: "Disconnect Cursor?",
                     detail: "Wingmirror's entries are taken out of \(file), and every other entry stays. A copy of the file as it is now is kept in Wingmirror's own folder, \(kept). Cursor chats then stop appearing on the panel.",
                     proceed: "Disconnect")
    }

    static let removeLogo = Confirmation(title: "Remove your logo?",
                                         detail: "Wingmirror's copy of the logo is deleted, and the bar goes back to showing “wingmirror”. The file you chose it from is not touched, so it can be chosen again.",
                                         proceed: "Remove Logo")

    /// `previous` is where the layout being replaced is kept, when this run keeps one.
    static func importLayout(from name: String, previous: String?) -> Confirmation {
        Confirmation(title: "Replace the panel's layout?",
                     detail: "The pages, widgets and look on the panel now are replaced by the ones in “\(name)”, and the panel reloads. "
                        + (previous.map { "The layout being replaced is kept as \($0), and Import Layout… can put it back. An earlier copy kept there is written over." }
                            ?? "This copy of Wingmirror saves no layout, so the one being replaced is not kept."),
                     proceed: "Replace")
    }

    /// Asked before the panel is put over the display the owner works on.
    static func coverMainDisplay(name: String) -> Confirmation {
        Confirmation(title: "Put the panel over the whole of \(name)?",
                     detail: "\(name) is your main display. The panel will cover its desktop, below the menu bar and clear of the Dock, and is worked with the mouse. It is an ordinary window in every other way: other windows can be brought in front of it, and it stays on the Space it opens on. To get back, click Wingmirror's icon in the menu bar, which stays where it is, and choose Panel ▸ Panel On ▸ Automatic or In a Window, or Hide Panel. Touch, brightness, blanking and sleep need a Xeneon Edge and are not offered on this display.",
                     proceed: "Use This Display")
    }

    static let resetPicture = Confirmation(title: "Reset the panel's picture?",
                                           detail: "Brightness, contrast, colour preset and sharpness go back to fixed values, and the panel is lit if it was blanked. What they are set to now is not kept. The two rules under Display, and the layout, stay as they are.",
                                           proceed: "Reset")
}

/// What the menu says about where the panel is and what needs the Edge. A line here states how
/// things stand; none of them is a fault unless it says so.
enum PanelWords {
    /// The menu's first line. `edge` is the Edge's size when one is attached, and `display`
    /// the name of the display the panel covers when that is not the Edge.
    static func place(_ placement: PanelPlacement?, edge: String?, display: String?, choice: PanelChoice) -> String {
        switch placement {
        case .edge: return "Xeneon Edge: connected (\(edge ?? "size not known"))"
        case .display: return "Panel: full screen on \(display ?? "another display")"
        case .window:
            if edge != nil { return "Panel: in a window (the Xeneon Edge is connected)" }
            return choice == .window ? "Panel: in a window" : "Xeneon Edge: not connected, showing in a window"
        case nil: return "Panel: no display to show it on"
        }
    }

    /// Said when the display chosen under Panel On is not there to be used.
    static func missing(_ name: String) -> String { "“\(name)” is not attached, so the panel is placed as Automatic" }

    static let automatic = "Automatic (the Edge when attached, otherwise a window)"
    static func fullScreen(on title: String) -> String { "Full Screen on \(title)" }
    static let window = "In a Window"
    /// In place of the choices, in a copy that was started to stay in a window.
    static let keptInWindow = "In a window: this copy was started to stay in one"

    /// The Touch line while touch is switched on but has nothing to work with.
    static func touchOff(edgeAttached: Bool) -> String {
        edgeAttached ? "Touch: off (the panel is not on the Edge)" : "Touch: needs a Xeneon Edge"
    }

    /// The Display menu's one line when brightness, blanking and sleep cannot be offered.
    static func controlsUnavailable(edgeAttached: Bool) -> String {
        edgeAttached ? "Not available: the Edge is not answering" : "Brightness, blanking and sleep need a Xeneon Edge"
    }

    /// Said above the Edge's controls while the panel is on some other display.
    static let controlsActOnEdge = "These act on the Edge, not on the display the panel is on"
}

/// A borderless window that can still take key and mouse input.
final class PanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// A minimised Mac window needs the same Show command as a hidden panel.
    static func isShown(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    static func bringForward(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFrontRegardless()
    }
}

/// All initial loads and retries use the same choice of page. Demo has its own
/// WebKit storage and never receives the secret for answering live requests.
struct PanelPage {
    let port: UInt16
    let demo: Bool

    var url: URL { URL(string: "http://127.0.0.1:\(port)/" + (demo ? "?demo=1" : ""))! }

    // A demo can frame only widgets that shipped with the app.
    private static let builtInPages: Set<String> = {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: PanelResources.widgetsRoot.path)) ?? []
        return Set(folders.map { "/widgets/\($0)/index.html" })
    }()

    func allows(_ target: URL, mainFrame: Bool) -> Bool {
        guard target.scheme == "http", target.host == "127.0.0.1", target.port == Int(port) else { return false }
        if mainFrame { return target == url }
        return !demo || Self.builtInPages.contains(target.path)
    }

    @MainActor func configuration(token: String?, edge: Bool, snapshot: Bool, locked: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.suppressesIncrementalRendering = true
        func inject(_ source: String) {
            configuration.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if demo {
            configuration.websiteDataStore = .nonPersistent()
            inject("window.wingmirrorDemoMode = true;")
        } else if let token {
            inject("window.wingmirrorToken = \"\(token)\";")
        }
        if demo || snapshot { inject("window.wingmirrorQuiet = true;") }
        inject("window.wingmirrorEdge = \(!demo && edge);")
        if locked { inject("window.wingmirrorLocked = true;") }
        return configuration
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, NSMenuDelegate {
    private let options: AppOptions
    private let bus: Bus
    private let installer: HooksInstaller
    private let codex = CodexInstaller.standard()
    private let codexHooks = CodexHooksInstaller.standard()
    private let grok = GrokInstaller.standard()
    private var copilot: CopilotInstaller = {
        var installer = CopilotInstaller.standard()
        installer.asksBeforeRisky = UserDefaults.standard.bool(forKey: "copilotAsksBeforeRisky")
        return installer
    }()
    private var cursor: CursorInstaller = {
        var installer = CursorInstaller.standard()
        installer.asksBeforeRisky = UserDefaults.standard.bool(forKey: "cursorAsksBeforeRisky")
        return installer
    }()
    private var window: NSWindow?
    private var webView: WKWebView?
    private var isDemo: Bool
    private var requestedAmbient = false
    private var hiddenBeforeDemo = false
    private var ignoreUntilLift = false
    private var panelPage: PanelPage { PanelPage(port: options.port, demo: isDemo) }
    private var statusItem: NSStatusItem?
    private var widgetFrames: [WKFrameInfo] = []
    private var placement: PanelPlacement?
    /// What the owner chose under Panel On. Kept, and read back, by the live app only.
    private var panelChoice = PanelChoice.automatic
    /// The chosen display's name while it is not attached, for the menu to say so.
    private var missingDisplay: String?
    private let touch = TouchDevice()
    private var tracker = TouchTracker(size: PanelPlacement.nativeSize)
    private var eventNumber = 0
    /// The panel's picture state and the rules, as last fetched from the bus, for the menu.
    private var displayInfo: [String: Any]?
    /// The bus has been asked about the panel's picture at least once, so no answer means it is not answering.
    private var displayAsked = false
    private var rulesInfo: [String: Any] = [:]
    /// The owner's own widgets, for the permissions menu.
    private var userWidgets: [[String: Any]] = []
    private var menuOpen = false
    /// How many sessions were waiting for the owner when the bus was last asked, for the icon.
    private var waiting = 0
    private var waitingTimer: Timer?
    private var fetchesRunning = 0
    private var fetchChanged = false
    /// The owner hid the panel from the menu; a screen change must not bring it back.
    private var panelHidden = false
    private var setupWindow: NSWindow?
    private var setupModel: SetupModel?
    private var setupTimer: Timer?
    private var shopifyWindow: NSWindow?
    private var assistantWindow: NSWindow?
    private var shopifyModel: ShopifyConnectModel?
    /// The setup window's test question while it is on the panel, and which asking it is.
    private var trialTask: URLSessionDataTask?
    private var trialAttempt = 0
    private var screenChange: DispatchWorkItem?
    private weak var retryingView: WKWebView?
    private var testTouchEnabled = true
    private var touchEnabled: Bool {
        get { options.canManageConnections ? (UserDefaults.standard.object(forKey: "touchEnabled") as? Bool ?? true) : testTouchEnabled }
        set {
            if options.canManageConnections { UserDefaults.standard.set(newValue, forKey: "touchEnabled") }
            else { testTouchEnabled = newValue }
        }
    }

    /// Whether diagnostics are being recorded. Off, a touch is followed by nothing but the panel.
    private var diagnostics = false
    private var touchLog = TouchDiagnostics()
    private var healthTimer: Timer?
    /// Why the app is letting go of the touch controller, for a touch that was under way.
    private var touchStopReason: String?
    /// The controller's report counts at the last health line.
    private var reportsThen = (all: 0, unread: 0)

    init(options: AppOptions, bus: Bus) {
        self.options = options
        self.isDemo = options.demo
        self.bus = bus
        self.diagnostics = options.diagnostics
        self.installer = HooksInstaller.standard(port: options.port)
        if options.port == 7317, options.snapshot == nil { self.panelChoice = PanelChoice(defaults: .standard) }
    }

    private var url: URL { URL(string: "http://127.0.0.1:\(options.port)/")! }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let output = options.setupSnapshot { return drawSetup(to: output) }
        if let output = options.shopifySnapshot { return draw(NSHostingView(rootView: ShopifyConnectView(model: ShopifyConnectModel())), named: "connect window", to: output) }
        if options.snapshot == nil {
            if options.canManageConnections {
                ownerActions.setAssistantShortcuts(AssistantShortcut.selected(for: options))
            }
            buildMenu()
            if !isDemo, Bundle.main.bundleURL.pathExtension == "app", options.port == 7317 {
                // Earlier versions asked the bus through the shared session, which kept its answers on disk.
                OwnRequests.forgetWhatWasKept()
                // The first time the app is opened it introduces itself.
                if !UserDefaults.standard.bool(forKey: "setupShown") { DispatchQueue.main.async { self.showSetup() } }
                checkForUpdates(byRequest: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    guard !self.isDemo else { return }
                    self.offerReconnect()
                    self.offerCodexUpdate()
                }
                // A Mac connected by an earlier version gets this version's status line script.
                _ = try? installer.refreshScripts()
                codexHooks.refreshScript()
                copilot.refreshScript()
                cursor.refreshScript()
            }
            NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
            // A touch is handed straight to the web view, so the lock screen does not stop it by
            // itself: while the Mac is locked the panel takes no taps.
            let center = DistributedNotificationCenter.default()
            center.addObserver(self, selector: #selector(screenLocked), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
            center.addObserver(self, selector: #selector(screenUnlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
            // Opened at login, the app can start behind the lock screen.
            if let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["CGSSessionScreenIsLocked"] as? Bool == true { locked = true }
            // The menu draws what was last fetched and asks again each time it opens.
            fetchDisplay()
        }
        showPanel()
        touch.onSample = { [weak self] sample, time in
            guard let self else { return }
            if self.ignoreUntilLift {
                self.ignoreUntilLift = sample.pressed
                return
            }
            guard let event = self.tracker.feed(sample, at: time) else {
                // A contact the tracker takes for bounce never reaches the panel; said, when recording.
                if self.diagnostics, !self.isDemo, self.tracker.suppressing || !sample.pressed,
                   let summary = self.touchLog.unreported(pressed: sample.pressed, at: self.pixels(self.tracker.point(sample)), time: time) {
                    self.bus.note("touch", summary.text)
                }
                return
            }
            self.deliver(event)
        }
        touch.onLost = { [weak self] in
            self?.ignoreUntilLift = false
            if let event = self?.tracker.cancel() { self?.deliver(event) }
        }
        touch.onStatus = { [weak self] status in
            guard let self, self.diagnostics, !self.isDemo else { return }
            self.bus.note("device", "touch controller \(AppDelegate.words(for: status))")
        }
        updateTouch()
        if diagnostics && !isDemo { startDiagnostics(switchedOn: false) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Hands the touch controller back to macOS, and lights the panel if it was blanked.
        touch.stop()
        shutdownWingmirror()
    }

    // MARK: touch

    private var locked = false
    @objc private func screenLocked() { setLocked(true) }
    @objc private func screenUnlocked() { setLocked(false) }

    /// A locked Mac shows nothing on the panel and takes nothing from it: what the agents are
    /// doing, and the buttons that answer them, are for whoever unlocked it.
    private func setLocked(_ now: Bool) {
        locked = now
        webView?.evaluateJavaScript("window.wingmirrorLocked = \(now); window.wingmirror && wingmirror.setLocked(\(now))", completionHandler: nil)
    }

    /// Touch belongs to the instance whose panel is on the Edge. A window elsewhere, a snapshot or
    /// a switched-off setting leaves the controller with macOS.
    private func updateTouch() {
        var onEdge = false
        if case .edge = placement { onEdge = true }
        if options.snapshot == nil, touchEnabled, onEdge, window?.isVisible == true {
            tracker.size = window?.contentView?.bounds.size ?? PanelPlacement.nativeSize
            touch.start()
        } else {
            touchStopReason = !touchEnabled ? "touch off" : onEdge ? "panel hidden" : "panel not on the Edge"
            touch.stop()
            touchStopReason = nil
        }
    }

    /// A place in the view as a place on the panel, in its own pixels from the top left.
    private func pixels(_ point: CGPoint) -> CGPoint {
        let size = window?.contentView?.bounds.size ?? PanelPlacement.nativeSize
        guard size.width > 0, size.height > 0 else { return point }
        return CGPoint(x: (point.x * PanelPlacement.nativeSize.width / size.width).rounded(),
                       y: ((size.height - point.y) * PanelPlacement.nativeSize.height / size.height).rounded())
    }

    /// Follows a touch for the diagnostics and writes its one line when it ends. The page is told
    /// the touch's short name before the press reaches it, so what the panel says about the tap
    /// can be put beside what is said here.
    private func follow(_ event: TouchEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        let dropped = locked ? "Mac locked" : window == nil || webView == nil ? "panel hidden" : nil
        var ended: TouchDiagnostics.Summary?
        switch event {
        case .down(let at):
            let id = touchLog.began(at: pixels(at), time: now, dropped: dropped)
            if dropped == nil { webView?.evaluateJavaScript("window.wingmirror&&wingmirror.touch&&wingmirror.touch('\(id)')", completionHandler: nil) }
        case .move(let at):
            touchLog.moved(to: pixels(at))
        case .up(let at):
            ended = touchLog.ended(.lifted, at: pixels(at), time: now, dropped: dropped)
        case .cancel:
            ended = touchLog.ended(touchStopReason == nil ? .lost : .cancelled, time: now, dropped: dropped ?? touchStopReason.map { "cut short: \($0)" })
        }
        if let ended { bus.note("touch", ended.text) }
    }

    /// Hands a touch to the panel's own web view as a mouse event. Nothing is posted to the system,
    /// so the pointer does not move and a touch can never land on another display or another app.
    private func deliver(_ event: TouchEvent) {
        if diagnostics && !isDemo { follow(event) }
        guard let window, !locked else { return }
        let type: NSEvent.EventType
        let point: CGPoint
        switch event {
        case .down(let at): (type, point) = (.leftMouseDown, at)
        case .move(let at): (type, point) = (.leftMouseDragged, at)
        case .up(let at): (type, point) = (.leftMouseUp, at)
        // The press has to be released, but far outside the view, so it is never a click on
        // whatever the finger was resting on.
        case .cancel: (type, point) = (.leftMouseUp, CGPoint(x: -10_000, y: -10_000))
        }
        eventNumber += 1
        guard let mouse = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1,
                                             pressure: type == .leftMouseUp ? 0 : 1) else { return }
        // Given to the web view itself. Going through the window's event dispatch is not enough:
        // the panel's window is never the key window, and the web view then ignores the event.
        guard let webView else { return }
        switch type {
        case .leftMouseDown: webView.mouseDown(with: mouse)
        case .leftMouseDragged: webView.mouseDragged(with: mouse)
        default: webView.mouseUp(with: mouse)
        }
    }

    // MARK: screens and window

    private func screens() -> [ScreenInfo] {
        NSScreen.screens.map { ScreenInfo(name: $0.localizedName, frame: $0.frame, visibleFrame: $0.visibleFrame, isMain: $0 == NSScreen.screens.first, id: AppDelegate.identity(of: $0)) }
    }

    /// What macOS knows a display by across replugs and restarts: made from its maker, model and
    /// serial number, and kept nowhere but this Mac's own preferences.
    private static func identity(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    private func decision() -> PanelDecision {
        PanelPlacement.decide(screens: screens(), choice: panelChoice, preferWindow: options.preferWindow)
    }

    /// Whether an Edge is attached, which is what its touch and its controls need. A picture
    /// drawn off screen is of the panel as it is on one, unless told otherwise.
    private var edgeAttached: Bool {
        if options.noEdge { return false }
        if options.snapshot != nil { return true }
        return NSScreen.screens.contains { PanelPlacement.isEdge($0.localizedName) }
    }

    /// The window the panel is in when it covers no display: titled, resizable in the panel's
    /// own shape and no smaller than can be read, and free to be dragged to any display. With a
    /// name, where it was last left is kept and put back.
    static func ordinaryWindow(frame: NSRect, autosave: String?) -> NSWindow {
        let ordinary = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        ordinary.title = "Wingmirror"
        ordinary.backgroundColor = .black
        ordinary.isReleasedWhenClosed = false
        ordinary.contentAspectRatio = PanelPlacement.nativeSize
        // A display too small for the least size still gets a window that fits it.
        let least = PanelPlacement.minimumWindowSize
        ordinary.contentMinSize = frame.width < least.width ? frame.size : least
        if let autosave {
            ordinary.setFrameUsingName(autosave)
            // The place kept may be from before there was a least size, or from a larger display.
            if ordinary.contentLayoutRect.width < ordinary.contentMinSize.width { ordinary.setContentSize(ordinary.contentMinSize) }
            ordinary.setFrameAutosaveName(autosave)
        }
        return ordinary
    }

    @objc private func screensChanged() {
        // One replug sends a burst of these while the arrangement settles; act once it has.
        screenChange?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.screensSettled() }
        screenChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func screensSettled() {
        fitSetupToScreen()
        // The Edge was plugged in, unplugged or rearranged: put the panel where it now belongs.
        let decided = decision()
        let next = decided.placement
        missingDisplay = decided.missing
        // A window stays the window it is, wherever its owner has dragged it and whatever size
        // they made it: macOS itself brings it back onto a display that is still there.
        if case .window = next, case .window = placement, window != nil { placement = next }
        if panelHidden {
            // Stays hidden. A window made for the old arrangement is dropped, so Show Panel
            // builds one in the right place.
            if next != placement {
                window?.orderOut(nil)
                window = nil
            }
        } else if next != placement || (window == nil && next != nil) {
            // Also when there is no window: with no screen at all there was nowhere to put one.
            showPanel()
        }
        // The page says of the Edge's controls whether there is an Edge for them to reach.
        if !isDemo { webView?.evaluateJavaScript("window.wingmirrorEdge = \(edgeAttached)", completionHandler: nil) }
        updateTouch()
        probePanel()
    }

    /// Keep the window itself, including its size and position in a recording.
    /// Replace the entire page so the old frames and message handlers go with it.
    private func makePanelView() -> WKWebView {
        // A finger that went down on one page must lift before the other takes taps.
        let suppressed = tracker.suppressing
        if tracker.cancel() != nil || suppressed { ignoreUntilLift = true }
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        let configuration = panelPage.configuration(token: options.panelToken, edge: edgeAttached,
                                                    snapshot: options.snapshot != nil, locked: locked)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = false
        webView = view
        widgetFrames = []
        return view
    }

    private func showPanel() {
        // The outgoing window lets go of the name its place is kept under, or the next window
        // could not take it and nothing would be kept from then on.
        window?.setFrameAutosaveName("")
        window?.orderOut(nil)
        window = nil

        let view = makePanelView()

        if options.snapshot != nil {
            // Off screen at native size, so the picture and the size checks are at 1:1, unless
            // the picture is of the panel in a view of some other size.
            let size = options.viewSize ?? PanelPlacement.nativeSize
            let frame = NSRect(x: -20000, y: -20000, width: size.width, height: size.height)
            let hidden = PanelWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            hidden.contentView = view
            hidden.orderFrontRegardless()
            window = hidden
        } else {
            let decided = decision()
            placement = decided.placement
            missingDisplay = decided.missing
            guard let placement else { return }
            switch placement {
            case .edge(_, let frame):
                let panel = PanelWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
                // Above the menu bar, the Dock and their reveal-on-hover on that screen, on every Space,
                // and out of the window cycle. Still below the screen saver and system alerts.
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
                panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
                panel.isMovable = false
                panel.hidesOnDeactivate = false
                panel.backgroundColor = .black
                panel.contentView = view
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()
                window = panel
            case .display(_, let frame):
                // Over a display that is not the Edge: the size of the display inside its menu
                // bar and Dock, and otherwise an ordinary window. It is at the ordinary level, on
                // one Space, and other windows can be brought in front of it, so the desktop
                // under it is never out of reach.
                let panel = PanelWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
                panel.isMovable = false
                panel.hidesOnDeactivate = false
                panel.backgroundColor = .black
                panel.contentView = view
                panel.setFrame(frame, display: true)
                panel.makeKeyAndOrderFront(nil)
                window = panel
            case .window(_, let frame):
                // Only the live app keeps where its window was left; a run on a spare port
                // must not move the live one's.
                let ordinary = AppDelegate.ordinaryWindow(frame: frame, autosave: options.port == 7317 ? "WingmirrorPanel" : nil)
                ordinary.contentView = view
                ordinary.makeKeyAndOrderFront(nil)
                window = ordinary
            }
        }
        view.load(URLRequest(url: panelPage.url))
    }

    // MARK: menu

    private func buildMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        refreshStatusItem()
        // The icon says when a session is waiting. The bus has no way to tell the app so, so it
        // is asked, at the pace of its own tick and no faster.
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.askWaiting() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        waitingTimer = timer
        askWaiting()
    }

    private func askWaiting() {
        guard !isDemo else { return }
        // The setup window says whether the Edge's controls are answering, which can change under it.
        if setupWindow?.isVisible == true { fetchDisplay() }
        bus.waitingCount { [weak self] count in
            DispatchQueue.main.async { [weak self] in self?.setWaiting(count) }
        }
    }

    private func setWaiting(_ count: Int) {
        guard !isDemo, count != waiting else { return }
        waiting = count
        refreshStatusItem()
        if menuOpen, let menu = statusItem?.menu { menuNeedsUpdate(menu) }
    }

    /// The indicator sits outside the panel so it doesn't appear in a panel capture.
    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        let showWaiting = !isDemo && waiting > 0
        button.image = showWaiting ? AppDelegate.menuBarMarkWaiting : AppDelegate.menuBarMark
        button.title = isDemo ? " Demo" : ""
        button.imagePosition = isDemo ? .imageLeading : .imageOnly
        button.toolTip = isDemo ? "Wingmirror Demo • Sample data" : showWaiting ? Waiting.line(waiting) : nil
    }

    /// The app's mark, drawn rather than shipped as a file: the first letter of the logotype, a
    /// "w" of dots five across and five down, and the cursor block after it. A template image,
    /// so macOS tints it for a light or a dark menu bar.
    static let menuBarMark = drawMenuBarMark(waiting: false)

    /// The same mark with a dot beside it, shown while a session is waiting.
    static let menuBarMarkWaiting = drawMenuBarMark(waiting: true)

    /// Where the mark's parts are, in points from the image's top left corner. The letter's dots
    /// are two points square at a pitch of two and a half, so that on a Retina menu bar each is
    /// four pixels with one between; the block is as tall as the letter.
    enum MenuBarMark {
        static let side: CGFloat = 18
        static let top: CGFloat = 3
        static let pitch: CGFloat = 2.5
        static let dot: CGFloat = 2
        static let letter: [[Int]] = [[0, 4], [0, 4], [0, 2, 4], [0, 2, 4], [1, 3]]
        static let block = NSRect(x: 15, y: top, width: 5, height: 12)
        static let width: CGFloat = 20
        /// The dot that says a session is waiting: level with the middle of the mark, clear of the block.
        static let waitingCentre = NSPoint(x: 25.5, y: top + 6)
        static let waitingRadius: CGFloat = 2.5
        static let widthWaiting: CGFloat = 28
    }

    private static func drawMenuBarMark(waiting: Bool) -> NSImage {
        // Flipped, so y grows downward. The dot has room of its own to the right, so the mark
        // is whole with it and without.
        let size = NSSize(width: waiting ? MenuBarMark.widthWaiting : MenuBarMark.width, height: MenuBarMark.side)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setFill()
            for (row, columns) in MenuBarMark.letter.enumerated() {
                for column in columns {
                    NSRect(x: CGFloat(column) * MenuBarMark.pitch, y: MenuBarMark.top + CGFloat(row) * MenuBarMark.pitch,
                           width: MenuBarMark.dot, height: MenuBarMark.dot).fill()
                }
            }
            MenuBarMark.block.fill()
            if waiting {
                // A template image has one colour, which macOS makes dark on a light menu bar and
                // light on a dark one, so the dot is told from the mark by standing apart from it.
                let radius = MenuBarMark.waitingRadius, centre = MenuBarMark.waitingCentre
                NSBezierPath(ovalIn: NSRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = waiting ? "Wingmirror, a session is waiting" : "Wingmirror"
        return image
    }

    /// Rebuilt each time it opens, so every line is the state right now.
    ///
    /// The top level is short: what the panel is on, the brightness, one line for each agent,
    /// then Panel, Display, Widgets, Shopify and Diagnostics, each opening what belongs to it,
    /// and last the app's own lines. A line that says how
    /// something stands has no action and is shown greyed; one that does something is a verb.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func line(_ title: String, _ action: Selector? = nil, in target: NSMenu = menu, checked: Bool? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = action == nil ? nil : self
            if let checked { item.state = checked ? .on : .off }
            target.addItem(item)
            return item
        }
        /// A line that opens a menu of its own.
        func group(_ title: String, in target: NSMenu = menu) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let inner = NSMenu()
            item.submenu = inner
            target.addItem(item)
            return inner
        }
        // Never include real agent, widget or store details in the menu during a recording.
        if isDemo {
            line("Demo • Sample data only")
            line(PanelWindow.isShown(window) ? "Hide Demo Panel" : "Show Demo Panel", #selector(togglePanel))
            line("Shuffle Demo", #selector(shuffleDemo))
            menu.addItem(.separator())
            line("Exit Demo", #selector(toggleDemo))
            line("Quit Wingmirror", #selector(quit))
            return
        }
        let bundled = Bundle.main.bundleURL.pathExtension == "app"

        // ---- where the panel is, and anything that needs seeing to
        let edge = NSScreen.screens.first { PanelPlacement.isEdge($0.localizedName) }
        let attached = screens()
        let titles = PanelPlacement.titles(screens: attached)
        var covered: String?
        if case .display(let index, _) = placement, titles.indices.contains(index) { covered = titles[index] }
        line(PanelWords.place(placement, edge: edge.map { "\(Int($0.frame.width)) × \(Int($0.frame.height))" }, display: covered, choice: panelChoice))
        if let missingDisplay { line(PanelWords.missing(missingDisplay)) }
        if waiting > 0 { line(Waiting.line(waiting)) }
        if case .denied = touch.status {
            // Touch that was refused is the one thing here that stops the panel being used.
            line("Touch Needs Permission: Open Input Monitoring Settings…", #selector(openInputMonitoring))
        }

        // ---- brightness, the one control reached for daily
        let power = displayInfo?["power"] as? String ?? "on"
        let blanked = power != "on"
        if let info = displayInfo, let brightness = info["brightness"] as? Int {
            let maximum = (info["max"] as? [String: Any])?["brightness"] as? Int ?? 100
            menu.addItem(.separator())
            line("Brightness: \(power == "standby" ? "asleep" : blanked ? "blanked" : "\(Int((Double(brightness) / Double(max(maximum, 1)) * 100).rounded()))%")")
            let slider = NSSlider(value: Double(brightness), minValue: 0, maxValue: Double(maximum), target: self, action: #selector(brightnessMoved(_:)))
            slider.isContinuous = true
            slider.frame = NSRect(x: 20, y: 4, width: 220, height: 24)
            let holder = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 32))
            holder.addSubview(slider)
            let item = NSMenuItem()
            item.view = holder
            menu.addItem(item)
        }

        // Hook installers and these menu preferences belong to the owner's account.
        if options.canManageConnections {
            // ---- the agents, one line each
            menu.addItem(.separator())
            let status = try? installer.status()
            if let status, status.statusLineInstalled, status.missingEvents.isEmpty {
                let claude = group("Claude Code: Connected")
                // How long a helper's request waits on the panel before its prompt is let through
                // to the terminal.
                let helper = group("Hold a Helper's Request for", in: claude)
                let chosen = HelperHold.seconds(UserDefaults.standard.double(forKey: HelperHold.key))
                for choice in HelperHold.choices {
                    line(choice.title, #selector(chooseHelperHold(_:)), in: helper, checked: choice.seconds == chosen).representedObject = choice.seconds
                }
                helper.addItem(.separator())
                line("A background helper's prompt is not in the terminal until then", in: helper)
                line("Disconnect Claude Code", #selector(disconnectClaude), in: claude)
                // An MCP client is given this app's own program to run; a build run from the command line has no settled place.
                if bundled, Bundle.main.executableURL != nil {
                    claude.addItem(.separator())
                    line("Copy MCP Setup Command", #selector(copyMCPSetup), in: claude)
                }
            } else if let status, status.statusLineInstalled || !status.hookEvents.isEmpty {
                let claude = group("Claude Code: Partly Connected")
                line("Repair Claude Code Connection", #selector(connectClaude), in: claude)
                line("Disconnect Claude Code", #selector(disconnectClaude), in: claude)
            } else {
                let claude = group("Claude Code: Not Connected")
                line("Connect Claude Code…", #selector(connectClaude), in: claude)
            }

            if codexHooks.codexPresent {
                let hooks = try? codexHooks.status()
                if let hooks, hooks.installed, hooks.missingEvents.isEmpty {
                    line("Disconnect Codex", #selector(disconnectCodex), in: group("Codex: Connected"))
                } else if hooks?.installed == true {
                    let codexMenu = group("Codex: Partly Connected")
                    line("Repair Codex Connection", #selector(connectCodex), in: codexMenu)
                    line("Disconnect Codex", #selector(disconnectCodex), in: codexMenu)
                } else if codex.isInstalled {
                    // Connected by a version that knew only the notify setting.
                    let codexMenu = group("Codex: Connected the Old Way")
                    line("Shows a session only when a turn ends", in: codexMenu)
                    line("Update Codex Connection…", #selector(connectCodex), in: codexMenu)
                    line("Disconnect Codex", #selector(disconnectCodex), in: codexMenu)
                } else {
                    line("Connect Codex…", #selector(connectCodex), in: group("Codex: Not Connected"))
                }
            }

            if copilot.copilotPresent {
                let hooks = copilot.status()
                let copilotMenu: NSMenu
                if hooks.installed, hooks.current {
                    copilotMenu = group("GitHub Copilot: Connected")
                    line("Disconnect GitHub Copilot", #selector(disconnectCopilot), in: copilotMenu)
                } else if hooks.installed {
                    // The file is there but is not what this version writes.
                    copilotMenu = group("GitHub Copilot: Connection Out of Date")
                    line("Update GitHub Copilot Connection…", #selector(connectCopilot), in: copilotMenu)
                    line("Disconnect GitHub Copilot", #selector(disconnectCopilot), in: copilotMenu)
                } else {
                    copilotMenu = group("GitHub Copilot: Not Connected")
                    line("Connect GitHub Copilot…", #selector(connectCopilot), in: copilotMenu)
                }
                copilotMenu.addItem(.separator())
                line(RiskyAsking.menuLine, #selector(toggleCopilotAsks), in: copilotMenu, checked: copilot.asksBeforeRisky)
                if options.riskyFile != nil { line("Edit Your Risky Commands…", #selector(editRiskyCommands), in: copilotMenu) }
            }

            if cursor.cursorPresent {
                let hooks = cursor.status()
                let cursorMenu: NSMenu
                if hooks.installed, hooks.current {
                    cursorMenu = group("Cursor: Connected")
                    line("Disconnect Cursor", #selector(disconnectCursor), in: cursorMenu)
                } else if hooks.installed {
                    // Entries of ours are there but are not what this version writes.
                    cursorMenu = group("Cursor: Connection Out of Date")
                    line("Update Cursor Connection…", #selector(connectCursor), in: cursorMenu)
                    line("Disconnect Cursor", #selector(disconnectCursor), in: cursorMenu)
                } else {
                    cursorMenu = group("Cursor: Not Connected")
                    line("Connect Cursor…", #selector(connectCursor), in: cursorMenu)
                }
                cursorMenu.addItem(.separator())
                line(RiskyAsking.menuLine, #selector(toggleCursorAsks), in: cursorMenu, checked: cursor.asksBeforeRisky)
                if options.riskyFile != nil { line("Edit Your Risky Commands…", #selector(editRiskyCommands), in: cursorMenu) }
            }
            if grok.grokPresent {
                let status = grok.status()
                let state = status.current ? "Connected" : status.installed ? "Check Helper" : "Not Connected"
                let grokMenu = group("Grok Build (preview): \(state)")
                if !status.current { line("Connect Grok Build…", #selector(connectGrok), in: grokMenu) }
                if status.installed { line("Disconnect Grok Build…", #selector(disconnectGrok), in: grokMenu) }
            }
            line("Assistant Updates…", #selector(showAssistantUpdates))
        } else {
            menu.addItem(.separator())
            line("Test panel • Agent setup is available in the live app")
        }

        // ---- the panel itself
        menu.addItem(.separator())
        let panel = group("Panel")
        line(PanelWindow.isShown(window) ? "Hide Panel" : "Show Panel", #selector(togglePanel), in: panel)
        line("Reload Panel", #selector(reloadPanel), in: panel)
        // Where the panel goes: the Edge or a window as things stand, the whole of one display, or a window.
        let panelOn = group("Panel On", in: panel)
        if options.preferWindow {
            line(PanelWords.keptInWindow, in: panelOn)
        } else {
            line(PanelWords.automatic, #selector(choosePanelOn(_:)), in: panelOn, checked: panelChoice == .automatic).representedObject = ["kind": "automatic"]
            panelOn.addItem(.separator())
            for (index, screen) in attached.enumerated() {
                guard let id = screen.id else { continue }
                var chosen = false
                if case .display(id, _) = panelChoice { chosen = true }
                line(PanelWords.fullScreen(on: titles[index]), #selector(choosePanelOn(_:)), in: panelOn, checked: chosen).representedObject = ["kind": "display", "id": id, "name": screen.name]
            }
            // The chosen display stays in the list while it is away, ticked, and says what happens meanwhile.
            if let missingDisplay { line(PanelWords.fullScreen(on: "\(missingDisplay) (not attached, so Automatic is used)"), in: panelOn, checked: true) }
            line(PanelWords.window, #selector(choosePanelOn(_:)), in: panelOn, checked: panelChoice == .window).representedObject = ["kind": "window"]
        }
        panel.addItem(.separator())
        switch touch.status {
        case .active:
            line("Touch: on", in: panel)
            line("Turn Touch Off", #selector(toggleTouch), in: panel)
        case .waitingForDevice:
            line("Touch: waiting for the Edge's touch controller", in: panel)
            line("Turn Touch Off", #selector(toggleTouch), in: panel)
        case .denied(let reason):
            line("Touch: \(reason)", in: panel)
            line("Open Input Monitoring Settings…", #selector(openInputMonitoring), in: panel)
            line("Retry Touch", #selector(retryTouch), in: panel)
        case .off:
            if case .edge = placement, window?.isVisible != true {
                line("Touch: paused while the panel is hidden", in: panel)
            } else if !touchEnabled {
                line("Touch: off", in: panel)
                line("Turn Touch On", #selector(toggleTouch), in: panel)
            } else {
                line(PanelWords.touchOff(edgeAttached: edge != nil), in: panel)
            }
        }
        panel.addItem(.separator())
        line("Export Layout…", #selector(exportLayout), in: panel)
        line("Import Layout…", #selector(importLayout), in: panel)
        if let folder = options.logoFolder {
            panel.addItem(.separator())
            line("Choose Logo…", #selector(chooseLogo), in: panel)
            if AppDelegate.logoFiles(in: folder).isEmpty == false { line("Remove Logo", #selector(removeLogo), in: panel) }
        }

        let display = group("Display")
        if displayInfo?["brightness"] is Int {
            if case .display = placement {
                line(PanelWords.controlsActOnEdge, in: display)
                display.addItem(.separator())
            }
            if blanked {
                line("Wake Panel", #selector(toggleBlank), in: display)
            } else {
                line("Blank Panel (tap to wake)", #selector(toggleBlank), in: display)
                line("Sleep Panel (fully dark)", #selector(sleepPanel), in: display)
            }
            display.addItem(.separator())
            line("Dim When Calm, Brighten When Needed", #selector(toggleDimming), in: display, checked: rulesInfo["calm_brightness"] is NSNumber)
            line("Wake When an Agent Needs You", #selector(toggleWake), in: display, checked: rulesInfo["wake_on_attention"] as? Bool == true)
            display.addItem(.separator())
            line("Reset Picture", #selector(resetPicture), in: display)
        } else {
            // Neither the display cable nor the USB cable answered. With an Edge attached that is
            // a fault: a cable, or a macOS update that has changed the interface the controls go
            // through. With none it is only how things are.
            line(PanelWords.controlsUnavailable(edgeAttached: edge != nil), in: display)
        }

        let widgets = group("Widgets")
        // What each of the owner's widgets asks for beyond the panel, and whether it has been allowed.
        let asking = userWidgets.filter { !(($0["actions"] as? [String]) ?? []).filter(WidgetKit.guardedActions.contains).isEmpty }
        if !asking.isEmpty {
            let list = group("Widget Permissions", in: widgets)
            for widget in asking {
                let id = widget["id"] as? String ?? ""
                let granted = (widget["granted"] as? [String]) ?? []
                let header = NSMenuItem(title: (widget["name"] as? String) ?? id, action: nil, keyEquivalent: "")
                header.isEnabled = false
                list.addItem(header)
                for action in ((widget["actions"] as? [String]) ?? []).filter(WidgetKit.guardedActions.contains) {
                    let item = line("  " + AppDelegate.actionNames[action, default: action], #selector(toggleGrant(_:)), in: list, checked: granted.contains(action))
                    item.representedObject = ["id": id, "action": action, "name": (widget["name"] as? String) ?? id, "granted": granted, "revision": widget["revision"] as? String ?? ""]
                }
            }
            widgets.addItem(.separator())
        }
        if let file = ownerActions.file {
            line("Edit Actions…", #selector(editActions), in: widgets)
            if FileManager.default.fileExists(atPath: file.path) { line("Reveal Actions File", #selector(revealActions), in: widgets) }
            widgets.addItem(.separator())
        }
        if options.agentIconsFolder != nil { line("Reveal Agent Icons Folder", #selector(revealAgentIcons), in: widgets) }
        if options.canManageConnections {
            line("Show Pull Requests in the Git Widget (asks GitHub)", #selector(togglePullRequests), in: widgets, checked: UserDefaults.standard.bool(forKey: "lookUpPullRequests"))
        } else if widgets.items.isEmpty { line("No widget settings for this test panel", in: widgets) }

        // ---- the stores whose figures the Shopify widget shows
        let stores = group(ShopifyWords.group)
        let connected = shopify.stores.all, standing = shopify.provider.problems()
        if connected.isEmpty { line(ShopifyWords.none, in: stores) }
        for store in connected { line(ShopifyWords.line(name: store.name, problem: standing[store.domain] ?? nil), in: stores) }
        if let note = shopify.note { line(note, in: stores) }
        stores.addItem(.separator())
        line(ShopifyWords.connect, #selector(showShopifyConnect), in: stores)
        if !connected.isEmpty {
            line(ShopifyWords.checkNow, #selector(checkShopifyNow), in: stores)
            stores.addItem(.separator())
            for store in connected {
                line(ShopifyWords.disconnect(store.name), #selector(disconnectShopify(_:)), in: stores).representedObject = ["domain": store.domain, "name": store.name]
            }
        }

        // What the app can record about itself, for working out afterwards why a tap did nothing.
        let record = group("Diagnostics")
        line("Record Diagnostics", #selector(toggleDiagnostics), in: record, checked: diagnostics)
        line("Copy Diagnostics Report", #selector(copyDiagnosticsReport), in: record)
        if logFile != nil { line("Reveal Log in Finder", #selector(revealLog), in: record) } else { line("No log file: this run writes to the terminal", in: record) }

        // ---- the app
        menu.addItem(.separator())
        // Launch at login needs a real app bundle; a build run from the command line has none.
        if bundled, options.canManageConnections { line("Open at Login", #selector(toggleLogin), checked: SMAppService.mainApp.status == .enabled) }
        line("Show Demo", #selector(toggleDemo)).toolTip = "Use sample data for photos and videos. Live requests can still time out."
        if options.canManageConnections { line("Setup…", #selector(showSetup)) }
        line("Wingmirror v\(AppDelegate.version) Release Notes", #selector(openReleaseNotes)).toolTip = "See known issues and planned upgrades on wingmirror.app."
        if options.canManageConnections { line("Check for Updates…", #selector(checkForUpdatesFromMenu)) }
        menu.addItem(.separator())
        line("Bus on 127.0.0.1:\(options.port)")
        line("Quit Wingmirror", #selector(quit))
    }

    /// How long a helper's request is held on the panel. Kept across launches; the bus asks
    /// for it with each request, so it counts from the next one.
    @objc private func chooseHelperHold(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        UserDefaults.standard.set(HelperHold.seconds(seconds), forKey: HelperHold.key)
    }

    /// Whether Copilot's permission requests come to the panel when the command looks
    /// destructive. Kept across launches, and written into the hooks file at once if connected.
    @objc private func toggleCopilotAsks() {
        copilot.asksBeforeRisky.toggle()
        UserDefaults.standard.set(copilot.asksBeforeRisky, forKey: "copilotAsksBeforeRisky")
        guard copilot.status().installed else { return }
        do { _ = try copilot.install() } catch { warn("GitHub Copilot's hooks file was not updated", "\(error)") }
    }

    /// Whether Cursor's shell commands come to the panel first when one looks destructive.
    /// Kept across launches, and written into the hooks file at once if connected.
    @objc private func toggleCursorAsks() {
        cursor.asksBeforeRisky.toggle()
        UserDefaults.standard.set(cursor.asksBeforeRisky, forKey: "cursorAsksBeforeRisky")
        guard cursor.status().installed else { return }
        do { _ = try cursor.install() } catch { warn("Cursor's hooks file was not updated", "\(error)") }
    }

    /// Panel On: moves the panel to what was chosen, there and then, and keeps the choice. Asks
    /// first when that would cover the display the owner works on.
    @objc private func choosePanelOn(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String] else { return }
        let next: PanelChoice
        switch info["kind"] {
        case "display":
            guard let id = info["id"] else { return }
            next = .display(id: id, name: info["name"] ?? "the chosen display")
        case "window": next = .window
        default: next = .automatic
        }
        guard next != panelChoice else { return }
        let move = {
            self.panelChoice = next
            if self.options.port == 7317 { next.save(to: .standard) }
            self.panelHidden = false
            self.showPanel()
            self.updateTouch()
            probePanel()
        }
        if PanelPlacement.coversMain(next, screens: screens()) {
            Confirmation.coverMainDisplay(name: info["name"] ?? "this display").run(ask: confirmed, then: move)
        } else {
            move()
        }
    }

    /// Opening the app from Finder again should recover the existing panel,
    /// including a minimised window. Keep whichever page is active, even in Demo.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !locked, options.snapshot == nil, options.setupSnapshot == nil, options.shopifySnapshot == nil else { return false }
        revealPanel()
        return false
    }

    private func revealPanel() {
        panelHidden = false
        if let window { PanelWindow.bringForward(window) } else { showPanel() }
        updateTouch()
    }

    @objc private func togglePanel() {
        if let window, PanelWindow.isShown(window) {
            window.orderOut(nil)
            panelHidden = true
            updateTouch()
        } else {
            revealPanel()
        }
    }

    @objc private func toggleDemo() {
        if isDemo {
            // Never reveal the live panel just because a demo window was closed or hidden.
            panelHidden = hiddenBeforeDemo || !PanelWindow.isShown(window)
            isDemo = false
            replacePanelPage()
            askWaiting()
            return
        }
        guard let view = webView else { return enterDemo() }
        // Replacing the page would also discard unsaved changes in the layout editor.
        view.evaluateJavaScript("Boolean(window.wingmirrorEditor?.isOpen())") { [weak self, weak view] editing, _ in
            guard let self, let view, self.webView === view, !self.isDemo else { return }
            if editing as? Bool == true {
                self.warn("Finish editing before starting Demo", "Choose Done on the panel to save your layout, then choose Show Demo again.")
                return
            }
            self.enterDemo()
        }
    }

    private func enterDemo() {
        hiddenBeforeDemo = panelHidden || !PanelWindow.isShown(window)
        if setupWindow?.isVisible == true { setupWindow?.close() }
        shopifyWindow?.orderOut(nil)
        assistantWindow?.close()
        isDemo = true
        waiting = 0
        shuffleDemo()
        if let menu = statusItem?.menu { menuNeedsUpdate(menu) }
    }

    @objc private func shuffleDemo() {
        guard isDemo else { return }
        panelHidden = false
        replacePanelPage()
    }

    private func replacePanelPage() {
        if let window {
            if panelHidden { window.orderOut(nil) }
            let view = makePanelView()
            window.contentView = view
            view.load(URLRequest(url: panelPage.url))
            if !panelHidden {
                PanelWindow.bringForward(window)
            }
        } else if !panelHidden {
            showPanel()
        }
        refreshStatusItem()
        updateTouch()
    }

    /// Lets go of the controller and seizes it again, for when the first try was refused.
    @objc private func retryTouch() {
        touch.stop()
        updateTouch()
    }

    @objc private func toggleTouch() {
        touchEnabled.toggle()
        updateTouch()
    }

    @objc private func openInputMonitoring() {
        _ = TouchDevice.requestAccess()
        if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") { NSWorkspace.shared.open(pane) }
    }

    @objc private func reloadPanel() {
        if !isDemo { webView?.reload() }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not change Open at Login"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // MARK: panel controls

    /// Asks the app's own bus for something. The status is nil when the bus did not answer at all;
    /// the object is whatever JSON came back, which for a refusal is the reason.
    private func send(_ method: String, _ path: String, _ body: [String: Any]? = nil,
                      then: @escaping @MainActor @Sendable (Int?, [String: Any]?) -> Void) {
        var request = URLRequest(url: url.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 5
        if let body { request.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        if let token = options.adminToken { request.setValue(token, forHTTPHeaderField: "X-Wingmirror-Admin") }
        OwnRequests.session.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode
            // Only the immutable response bytes cross to the UI.
            DispatchQueue.main.async {
                let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                then(status, object)
            }
        }.resume()
    }

    /// The same, for callers that only want the answer when the bus said yes.
    private func api(_ method: String, _ path: String, _ body: [String: Any]? = nil,
                     then: (@MainActor @Sendable ([String: Any]?) -> Void)? = nil) {
        send(method, path, body) { [weak self] status, object in
            if method != "GET", status != 200 {
                self?.warn("Wingmirror could not apply the change", object?["reason"] as? String ?? object?["error"] as? String ?? "The app did not answer. Try again.")
            }
            then?(status == 200 ? object : nil)
        }
    }

    private func fetchDisplay() {
        guard !isDemo else { return }
        fetchesRunning += 3
        api("GET", "api/display") { [weak self] in
            guard let self else { return }
            if ($0 as NSDictionary?) != (self.displayInfo as NSDictionary?) { self.fetchChanged = true }
            self.displayInfo = $0
            self.displayAsked = true
            self.fetched()
        }
        api("GET", "api/display/rules") { [weak self] in
            guard let self else { return }
            if let rules = $0 {
                if (rules as NSDictionary) != (self.rulesInfo as NSDictionary) { self.fetchChanged = true }
                self.rulesInfo = rules
            }
            self.fetched()
        }
        api("GET", "api/widgets") { [weak self] in
            guard let self else { return }
            let widgets = (($0?["widgets"] as? [[String: Any]]) ?? []).filter { $0["built_in"] as? Bool == false }
            if (widgets as NSArray) != (self.userWidgets as NSArray) { self.fetchChanged = true }
            self.userWidgets = widgets
            self.fetched()
        }
    }

    /// One of the three answers is in. When all are, an open menu is redrawn, but only if
    /// something it shows is different, so a slider being dragged is not replaced for nothing.
    private func fetched() {
        fetchesRunning -= 1
        guard fetchesRunning == 0, fetchChanged else { return }
        fetchChanged = false
        if menuOpen, let menu = statusItem?.menu { menuNeedsUpdate(menu) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu == statusItem?.menu else { return }
        menuOpen = true
        guard !isDemo else { return }
        fetchDisplay()
        askWaiting()
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu == statusItem?.menu else { return }
        menuOpen = false
    }

    @objc private func brightnessMoved(_ sender: NSSlider) {
        let level = Int(sender.doubleValue.rounded())
        displayInfo?["brightness"] = level
        api("PUT", "api/display", ["brightness": level, "power": "on"])
    }

    @objc private func toggleBlank() {
        let blanked = (displayInfo?["power"] as? String ?? "on") != "on"
        api("PUT", "api/display", ["power": blanked ? "on" : "blank"]) { [weak self] in if let state = $0 { self?.displayInfo = state } }
    }

    nonisolated static let actionNames = ["resolve_pending": "Approve and deny agent requests", "open_terminal": "Bring a terminal to the front", "set_display": "Change the panel's brightness and blank it", "answer_pending": "Answer agents' questions", "run_action": "Run your actions from the action grid", "hide_session": "Hide a session's card", "end_session": "End a session"]

    @objc private func toggleGrant(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any], let id = info["id"] as? String, let action = info["action"] as? String else { return }
        var granted = (info["granted"] as? [String]) ?? []
        if granted.contains(action) {
            granted.removeAll { $0 == action }
        } else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Let “\(info["name"] as? String ?? id)” \(AppDelegate.actionNames[action, default: action].lowercased())?"
            alert.informativeText = action == "resolve_pending"
                ? "This widget will be able to approve commands your agents ask to run, on your behalf. Only allow it for a widget you wrote or have read. The permission is withdrawn automatically if any of the widget's files change."
                : "Only allow this for a widget you wrote or have read. The permission is withdrawn automatically if any of the widget's files change."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Allow")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            granted.append(action)
        }
        api("PUT", "api/widgets/\(id)/grants", ["actions": granted, "revision": info["revision"] as? String ?? ""]) { [weak self] _ in self?.fetchDisplay() }
    }

    @objc private func sleepPanel() {
        api("PUT", "api/display", ["power": "standby"]) { [weak self] in if let state = $0 { self?.displayInfo = state } }
    }

    @objc private func toggleDimming() {
        // On: dim to 30% while nothing needs you, come back to the current level when something does.
        let on = rulesInfo["calm_brightness"] is NSNumber
        let current = displayInfo?["brightness"] as? Int ?? 95
        let body: [String: Any] = on ? ["calm_brightness": NSNull(), "attention_brightness": NSNull()]
                                     : ["calm_brightness": 30, "attention_brightness": max(current, 60)]
        api("PUT", "api/display/rules", body) { [weak self] in if let rules = $0 { self?.rulesInfo = rules } }
    }

    /// The git widget can show each folder's pull request and its checks by asking the owner's
    /// own GitHub tool, which talks to GitHub. Off until the owner says so.
    @objc private func togglePullRequests() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: "lookUpPullRequests"), forKey: "lookUpPullRequests")
    }

    // MARK: diagnostics

    private static func words(for status: TouchDevice.Status) -> String {
        switch status {
        case .off: return "off"
        case .waitingForDevice: return "waiting for the Edge"
        case .active: return "active"
        case .denied(let reason): return "refused: \(reason)"
        }
    }

    /// Recording begins: said in the log, and from now on a line a minute says how things stand.
    private func startDiagnostics(switchedOn: Bool) {
        if options.canManageConnections, switchedOn || Diagnostics.since() == nil { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Diagnostics.sinceKey) }
        bus.note("on", "\(Diagnostics.appLine), \(Diagnostics.systemLine), \(switchedOn ? "switched on" : "on as the app opened")")
        reportsThen = (touch.reports, touch.unread)
        healthTimer?.invalidate()
        healthTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.writeHealth() }
        }
        // And one straight away, to have where things stood when recording began.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.writeHealth() }
    }

    @objc private func toggleDiagnostics() {
        if diagnostics {
            bus.note("off", "switched off")
            healthTimer?.invalidate()
            healthTimer = nil
            diagnostics = false
            bus.setDiagnostics(false)
        } else {
            diagnostics = true
            touchLog = TouchDiagnostics()
            bus.setDiagnostics(true)
            startDiagnostics(switchedOn: true)
        }
        if options.canManageConnections { UserDefaults.standard.set(diagnostics, forKey: Diagnostics.key) }
    }

    /// One line on how things stand: the touch controller, the bus, the page and its widgets,
    /// the memory in use, and whether the panel can be seen and pressed.
    private func writeHealth() {
        guard diagnostics, !isDemo else { return }
        bus.diagnosticsHealth { [weak self] busText in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.diagnostics, !self.isDemo else { return }
                let finish = { (page: String, blanked: Bool) in
                    guard !self.isDemo else { return }
                    let reports = (self.touch.reports - self.reportsThen.all, self.touch.unread - self.reportsThen.unread)
                    self.reportsThen = (self.touch.reports, self.touch.unread)
                    var memory = [String]()
                    if let view = self.webView, let pid = Diagnostics.contentProcess(of: view), let size = Diagnostics.megabytes(of: pid) { memory.append("web \(size) MB") }
                    if let size = Diagnostics.megabytes(of: getpid()) { memory.append("app \(size) MB") }
                    var place = "in a window"
                    if case .edge = self.placement { place = "on the Edge" }
                    if case .display = self.placement { place = "full screen on another display" }
                    if self.options.snapshot != nil { place = "off screen" } else if self.window?.isVisible != true { place = "hidden" }
                    self.bus.note("health", ["touch \(AppDelegate.words(for: self.touch.status)), \(max(0, reports.0)) reports, \(max(0, reports.1)) unread", "bus \(busText)", "page \(page)",
                                             memory.isEmpty ? "memory not known" : memory.joined(separator: ", "),
                                             "\(self.locked ? "locked" : "unlocked"), \(blanked ? "blanked" : "lit"), \(place)"].joined(separator: "; "))
                }
                guard let view = self.webView else { return finish("none", false) }
                view.evaluateJavaScript("window.wingmirror&&wingmirror.health?wingmirror.health():''") { result, _ in
                    let said = (result as? String) ?? ""
                    finish(said.isEmpty ? "not answering" : said.replacingOccurrences(of: " [blanked]", with: ""), said.hasSuffix(" [blanked]"))
                }
            }
        }
    }

    /// The report as plain text, from the log and what the app knows of itself.
    func diagnosticsReport(look: [String: Any]?) -> String {
        let edge = NSScreen.screens.first { PanelPlacement.isEdge($0.localizedName) }
        var display = edge.map { "Xeneon Edge \(Int($0.frame.width)) × \(Int($0.frame.height))" } ?? "the Edge is not connected"
        if case .window = placement { display += ", panel in a window" }
        if case .display = placement { display += ", panel full screen on another display" }
        display += ", touch \(AppDelegate.words(for: touch.status))"
        let themes = ["classic": "Classic", "midnight": "Midnight", "guildhall": "Guildhall"]
        let theme = themes[look?["theme"] as? String ?? "classic"] ?? "Classic"
        let sizes = ["large": "large", "standard": "standard", "fine": "fine"]
        let text = sizes[look?["density"] as? String ?? "large"] ?? "large"
        var agents: [String] = []
        if options.canManageConnections {
            let claude = try? installer.status()
            agents.append("Claude Code " + (claude.map { $0.statusLineInstalled && $0.missingEvents.isEmpty ? "connected" : $0.statusLineInstalled || !$0.hookEvents.isEmpty ? "partly connected" : "not connected" } ?? "not known"))
            if codexHooks.codexPresent { agents.append("Codex " + (codexHooksComplete ? "connected" : codex.isInstalled ? "connected the old way" : "not connected")) }
            if copilot.copilotPresent { agents.append("GitHub Copilot " + (copilot.status().current ? "connected" : "not connected")) }
            if cursor.cursorPresent { agents.append("Cursor " + (cursor.status().current ? "connected" : "not connected")) }
            if grok.grokPresent { agents.append("Grok Build " + (grok.status().current ? "connected" : "not connected")) }
        } else {
            agents.append("Test panel")
        }
        let facts = DiagnosticsReport.Facts(app: Diagnostics.appLine, system: Diagnostics.systemLine, signed: Diagnostics.signing, display: display,
                                            look: "\(theme) theme, \(text) text", agents: agents.joined(separator: ", "), since: diagnostics && options.canManageConnections ? Diagnostics.since() : nil)
        return DiagnosticsReport.text(log: logFile.map(Diagnostics.log) ?? "", facts: facts, now: Date())
    }

    @objc private func copyDiagnosticsReport() {
        send("GET", "api/layout") { [weak self] _, layout in
            guard let self, !self.isDemo else { return }
            let text = self.diagnosticsReport(look: layout?["look"] as? [String: Any])
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let alert = NSAlert()
            alert.messageText = "Diagnostics report copied"
            alert.informativeText = self.diagnostics
                ? "Paste it wherever it is wanted. It has no commands, paths or project names in it; read it through before sending it on."
                : "Record Diagnostics is off, so the report has only what was recorded while it was on. Paste it wherever it is wanted."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func revealLog() {
        guard let logFile else { return }
        if FileManager.default.fileExists(atPath: logFile.path) { NSWorkspace.shared.activateFileViewerSelecting([logFile]) }
        else { NSWorkspace.shared.open(logFile.deletingLastPathComponent()) }
    }

    @objc private func toggleWake() {
        let on = rulesInfo["wake_on_attention"] as? Bool == true
        api("PUT", "api/display/rules", ["wake_on_attention": !on]) { [weak self] in if let rules = $0 { self?.rulesInfo = rules } }
    }

    @objc private func resetPicture() {
        Confirmation.resetPicture.run(ask: confirmed) {
            api("POST", "api/display/reset") { [weak self] in if let state = $0 { self?.displayInfo = state } }
        }
    }

    // MARK: layout file

    // MARK: the owner's logo

    private static let logoEndings = ["png", "jpg", "jpeg", "svg", "webp"]

    private static func logoFiles(in folder: URL) -> [URL] {
        logoEndings.map { folder.appendingPathComponent("logo.\($0)") }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Takes the logo away and nothing else, for the settings area on the panel. The name on
    /// the bar is left to the settings area, which has the switch for it beside the logo and
    /// work of the owner's that is not saved yet.
    static func removeLogoFiles(in folder: URL) -> String? {
        do {
            for old in logoFiles(in: folder) { try FileManager.default.removeItem(at: old) }
            return nil
        } catch {
            return "could_not_remove"
        }
    }

    /// The same chooser as the menu's, opened because the settings area on the panel asked.
    func chooseLogoFromPanel() {
        // A run that only draws a picture has nobody at the Mac to choose.
        guard !isDemo, options.snapshot == nil else { return }
        pickLogo(askAboutName: false)
    }

    /// The chooser is on show: a second request for it, from a second tap on the panel, is not
    /// another chooser waiting behind the first.
    private var choosingLogo = false

    @objc private func chooseLogo() { pickLogo(askAboutName: true) }

    /// Copies a picture in as the logo the bar and the ambient page show in place of the mark.
    /// The bus notices it within a few seconds and the bar redraws.
    private func pickLogo(askAboutName: Bool) {
        guard let folder = options.logoFolder, !choosingLogo else { return }
        choosingLogo = true
        defer { choosingLogo = false }
        let panel = NSOpenPanel()
        panel.message = "Choose a logo: a PNG, JPEG, WebP or SVG, ideally wide and on a transparent background."
        panel.allowedContentTypes = [.png, .jpeg, .svg, .webP]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        let ending = chosen.pathExtension.lowercased()
        guard AppDelegate.logoEndings.contains(ending) else { return warn("That file cannot be used", "A logo is a PNG, JPEG, WebP or SVG picture.") }
        let size = ((try? FileManager.default.attributesOfItem(atPath: chosen.path))?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= 4 * 1024 * 1024 else { return warn("That file cannot be used", "A logo can be up to 4 MB.") }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in AppDelegate.logoFiles(in: folder) { try FileManager.default.removeItem(at: old) }
            try FileManager.default.copyItem(at: chosen, to: folder.appendingPathComponent("logo.\(ending)"))
        } catch {
            return warn("The logo was not changed", error.localizedDescription)
        }
        // Asked for from the settings area, the name is left to the switch beside the logo there:
        // changing the saved look from here would reload the panel and lose what is being edited.
        guard askAboutName else { return }
        // A logo usually carries a name of its own, so the app's beside it is offered for hiding
        // there and then. It is the "wingmirror" name choice under Look in the settings area.
        let alert = NSAlert()
        alert.messageText = "Hide “wingmirror” beside your logo?"
        alert.informativeText = "The bar shows the name next to the logo. You can change this later in the settings area on the panel, under Look."
        alert.addButton(withTitle: "Hide the Name")
        alert.addButton(withTitle: "Keep It")
        NSApp.activate(ignoringOtherApps: true)
        setWordmark(shown: alert.runModal() != .alertFirstButtonReturn)
    }

    /// Changes whether the bar shows the app's name, in the saved look, and has the panel read it.
    private func setWordmark(shown: Bool) {
        send("GET", "api/layout") { [weak self] status, reply in
            guard let self, !self.isDemo, status == 200, var layout = reply else { return }
            var look = (layout["look"] as? [String: Any]) ?? [:]
            guard (look["wordmark"] as? Bool ?? true) != shown else { return }
            look["wordmark"] = shown
            layout["look"] = look
            if !(layout["pages"] is [Any]) { layout["pages"] = [Any]() }
            self.api("PUT", "api/layout", layout) { [weak self] saved in
                if saved != nil { self?.reloadPanel() }
            }
        }
    }

    @objc private func removeLogo() {
        guard let folder = options.logoFolder else { return }
        Confirmation.removeLogo.run(ask: confirmed) {
            for old in AppDelegate.logoFiles(in: folder) { try? FileManager.default.removeItem(at: old) }
            // With the logo gone the bar would be left with the mark and no name.
            setWordmark(shown: true)
        }
    }

    /// Opens the file that defines the action grid's buttons, with a few examples in it the first time.
    /// It is edited here on the Mac and nowhere else; the panel picks a change up within a few seconds.
    @objc private func editActions() {
        do {
            guard let file = try ownerActions.makeFileIfMissing() else { return }
            // Whatever the owner edits JSON with, or TextEdit when nothing has claimed it.
            if !NSWorkspace.shared.open(file) {
                NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
            }
        } catch {
            warn("The actions file could not be made", error.localizedDescription)
        }
    }

    /// Opens the owner's own list of what makes a command one to ask about, making it first,
    /// with a few lines saying how it is written.
    @objc private func editRiskyCommands() {
        guard let file = options.riskyFile else { return }
        if !FileManager.default.fileExists(atPath: file.path) {
            let start = """
            # Commands with any of these words or phrases in them are asked about on the panel,
            # beside the ones Wingmirror already asks about (rm, sudo, git push, a deploy, and so on).
            # One to a line, in any case. A line starting with # is left out.
            #
            # prisma migrate
            # heroku

            """
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try start.write(to: file, atomically: true, encoding: .utf8)
            } catch {
                return warn("The list could not be made", error.localizedDescription)
            }
        }
        if !NSWorkspace.shared.open(file) {
            NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Opens the folder the owner's own pictures for agents go in, making it first if need be.
    /// It starts empty and the app never puts anything in it.
    @objc private func revealAgentIcons() {
        guard let folder = options.agentIconsFolder else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return warn("The folder could not be made", error.localizedDescription)
        }
        NSWorkspace.shared.open(folder)
    }

    @objc private func revealActions() {
        guard let file = ownerActions.file else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    /// Puts on the clipboard the line that adds this app to Claude Code as an MCP server.
    @objc private func copyMCPSetup() {
        guard let path = Bundle.main.executableURL?.path else { return }
        // Inside double quotes a shell still reads these four.
        let quoted = path.reduce(into: "") { text, character in text += "\\\"$`".contains(character) ? "\\\(character)" : String(character) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("claude mcp add --scope user wingmirror -- \"\(quoted)\" mcp", forType: .string)
        let alert = NSAlert()
        alert.messageText = "Setup command copied"
        alert.informativeText = "Paste it into a terminal to add Wingmirror to Claude Code. Any other MCP client can run the same program with the argument mcp:\n\n\(path) mcp"
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// Asks before going ahead. Cancel comes first, so it is the button Return presses. Every
    /// action that asks goes through `Confirmation.run` with this as the asking, and so does
    /// nothing unless this says yes.
    private func confirmed(_ question: Confirmation) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = question.title
        alert.informativeText = question.detail
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: question.proceed).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// A path as it is shown to the owner: under ~ when it is in the home folder.
    private static func shown(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }

    private func warn(_ message: String, _ detail: String) {
        guard !isDemo else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // The layout file holds the pages, their widgets with their settings, and the look; nothing private.
    @objc private func exportLayout() {
        send("GET", "api/layout") { [weak self] status, layout in
            guard let self, !self.isDemo else { return }
            guard status == 200, let layout, let data = try? JSONSerialization.data(withJSONObject: Self.forExport(layout), options: [.prettyPrinted, .sortedKeys]) else {
                return self.warn("The layout was not exported", "Wingmirror's bus did not hand the layout over.")
            }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "Wingmirror Layout.json"
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let file = panel.url else { return }
            do { try data.write(to: file, options: .atomic) } catch { self.warn("The layout was not exported", error.localizedDescription) }
        }
    }

    /// What a widget remembered, such as the order its cards were left in, names the owner's
    /// projects, so it stays on this Mac. That holds for a widget on the ambient page as for
    /// one on a numbered page.
    nonisolated static func forExport(_ layout: [String: Any]) -> [String: Any] {
        func forgetting(_ page: [String: Any]) -> [String: Any] {
            var page = page
            page["widgets"] = (page["widgets"] as? [[String: Any]])?.map { slot -> [String: Any] in
                var slot = slot
                if var settings = slot["settings"] as? [String: Any] {
                    settings["remembered"] = nil
                    slot["settings"] = settings
                }
                return slot
            }
            return page
        }
        var out = layout
        out["pages"] = (layout["pages"] as? [[String: Any]])?.map(forgetting)
        if let ambient = layout["ambient"] as? [String: Any] { out["ambient"] = forgetting(ambient) }
        return out
    }

    @objc private func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard let data = try? Data(contentsOf: file), let layout = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], layout["pages"] is [Any] else {
            return warn("The layout was not imported", "“\(file.lastPathComponent)” is not a Wingmirror layout: it has to be a JSON object with a list of pages.")
        }
        if let problem = Bus.layoutProblem(layout) { return warn("The layout was not imported", problem) }
        let previous = AppDelegate.previousLayoutFile(port: options.port, snapshot: options.snapshot != nil)
        Confirmation.importLayout(from: file.lastPathComponent, previous: previous.map(AppDelegate.shown)).run(ask: confirmed) {
            send("GET", "api/layout") { [weak self] status, current in
                guard let self, !self.isDemo else { return }
                guard status == 200, let current else {
                    return self.warn("The layout was not imported", "The current layout could not be read. Nothing was replaced.")
                }
                if let previous, let problem = AppDelegate.keep(current, at: previous) {
                    return self.warn("The layout was not imported", "Could not back up the current layout. " + problem)
                }
                self.send("PUT", "api/layout", layout) { [weak self] status, reply in
                    guard let self else { return }
                    guard status == 200 else {
                        let reason = reply?["reason"] as? String ?? reply?["error"] as? String ?? status.map { "The bus answered \($0)." } ?? "Wingmirror's bus did not answer."
                        return self.warn("The layout was not imported", reason)
                    }
                    // The page reads the layout when it loads.
                    self.reloadPanel()
                }
            }
        }
    }

    /// Where the layout an import replaces is kept: beside the saved layout, which only the
    /// live app has. A run on a spare port, or one that only draws a picture, saves no layout.
    nonisolated static func previousLayoutFile(port: UInt16, snapshot: Bool, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        guard port == 7317, !snapshot else { return nil }
        return home.appendingPathComponent("Library/Application Support/Wingmirror/layout.previous.json")
    }

    /// Writes a layout out in the form the bus saves its own, so it can be imported again.
    /// Returns what went wrong, or nil.
    nonisolated static func keep(_ layout: [String: Any], at file: URL) -> String? {
        do {
            let data = try JSONSerialization.data(withJSONObject: layout, options: [.prettyPrinted, .sortedKeys])
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func connectClaude() {
        let alert = NSAlert()
        alert.messageText = "Connect Claude Code?"
        alert.informativeText = "This adds Wingmirror's status line and hooks to ~/.claude/settings.json. The file is backed up first, your own hooks and status line keep working, and Disconnect puts everything back."
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        report { try self.installer.install(claudeVersion: claudeVersion()) }
    }

    /// Codex runs a hook only once its owner has approved it, so every connect ends with this.
    private static let codexTrustReminder = "Codex runs hooks only once you have approved them. Review and trust Wingmirror's in Codex: Settings → Hooks in the app, or /hooks in the terminal."

    private var codexHooksComplete: Bool {
        (try? codexHooks.status()).map { $0.installed && $0.missingEvents.isEmpty } ?? false
    }

    /// Codex has two connections, each in its own file: the hooks, and the older notify setting
    /// where there is a config to put it in. One can be refused where the other goes in, so each
    /// is tried and each problem is reported by itself.
    private func installCodex() -> (backups: [URL], problems: [String]) {
        var backups: [URL] = []
        var problems: [String] = []
        do { if let backup = try codexHooks.install() { backups.append(backup) } } catch { problems.append("The hooks were not added: \(error)") }
        if codex.codexPresent {
            do { if let backup = try codex.install() { backups.append(backup) } } catch { problems.append("The notify setting was not changed: \(error)") }
        }
        return (backups, problems)
    }

    @objc private func connectCodex() {
        let alert = NSAlert()
        alert.messageText = "Connect Codex?"
        alert.informativeText = "This adds Wingmirror's hooks to ~/.codex/hooks.json, beside any already there, and puts Wingmirror first in the notify setting of ~/.codex/config.toml. Both files are backed up first, what was there keeps working, and Disconnect takes it all out again. Codex will ask you to review and trust the hooks before it runs them: Settings → Hooks in the app, or /hooks in the terminal."
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let result = installCodex()
        codexReport(result.backups, result.problems, reminder: codexHooksComplete ? AppDelegate.codexTrustReminder : nil)
    }

    @objc private func disconnectCodex() {
        let hooks = (try? codexHooks.status())?.installed == true ? AppDelegate.shown(codexHooks.hooksURL) : nil
        Confirmation.disconnectCodex(hooks: hooks, config: codex.isInstalled ? AppDelegate.shown(codex.configURL) : nil).run(ask: confirmed) {
            var backups: [URL] = []
            var problems: [String] = []
            do { if let backup = try codexHooks.uninstall() { backups.append(backup) } } catch { problems.append("The hooks were not removed: \(error)") }
            do { if let backup = try codex.uninstall() { backups.append(backup) } } catch { problems.append("The notify setting was not put back: \(error)") }
            codexReport(backups, problems, reminder: nil)
        }
    }

    private func codexReport(_ backups: [URL], _ problems: [String], reminder: String?) {
        let alert = NSAlert()
        if problems.isEmpty {
            alert.messageText = "Done"
        } else {
            alert.alertStyle = .warning
            alert.messageText = backups.isEmpty && reminder == nil ? "Nothing was changed" : "Not everything was changed"
        }
        let lines = problems + backups.map { "Backup: \($0.path)" } + (reminder.map { [$0] } ?? [])
        alert.informativeText = lines.isEmpty ? "Nothing needed changing." : lines.joined(separator: "\n")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: GitHub Copilot

    /// The file as it is shown to the owner: under ~ when it is in the home folder.
    private var copilotFile: String { AppDelegate.shown(copilot.hooksURL) }

    @objc private func connectCopilot() {
        let outdated = copilot.status().installed
        let alert = NSAlert()
        alert.messageText = outdated ? "Update the GitHub Copilot connection?" : "Connect GitHub Copilot?"
        alert.informativeText = outdated
            ? "\(copilotFile) is not what this version of Wingmirror writes. It is written again, and a copy of the file as it is now is kept in Wingmirror's own folder. Nothing else of Copilot's is changed."
            : "This writes one file, \(copilotFile), and changes nothing else of Copilot's. Copilot sessions then appear on the panel as they work. \(RiskyAsking.copilot(asks: copilot.asksBeforeRisky)) Disconnect deletes the file."
        alert.addButton(withTitle: outdated ? "Update" : "Connect")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let backup = try copilot.install()
            codexReport(backup.map { [$0] } ?? [], [], reminder: "Sessions started from now on appear on the panel.")
        } catch {
            codexReport([], ["The hooks file was not written: \(error)"], reminder: nil)
        }
    }

    @objc private func disconnectCopilot() {
        Confirmation.disconnectCopilot(file: copilotFile).run(ask: confirmed) {
            do {
                let removed = try copilot.uninstall()
                codexReport([], [], reminder: removed ? "\(copilotFile) was deleted." : nil)
            } catch {
                codexReport([], ["The hooks file was not removed: \(error)"], reminder: nil)
            }
        }
    }

    // MARK: Cursor

    /// The file as it is shown to the owner: under ~ when it is in the home folder.
    private var cursorFile: String { AppDelegate.shown(cursor.hooksURL) }

    @objc private func connectCursor() {
        let outdated = cursor.status().installed
        let alert = NSAlert()
        alert.messageText = outdated ? "Update the Cursor connection?" : "Connect Cursor?"
        alert.informativeText = outdated
            ? "Wingmirror's entries in \(cursorFile) are not what this version writes. They are replaced, and a copy of the file as it is now is kept in Wingmirror's own folder. Every other entry in the file is left as it is."
            : "This adds Wingmirror's hooks to \(cursorFile), beside any already there. A copy of the file as it is now is kept in Wingmirror's own folder, what was there keeps working, and Disconnect takes Wingmirror's entries out again. Cursor sessions then appear on the panel as they work. \(RiskyAsking.cursor(asks: cursor.asksBeforeRisky))"
        alert.addButton(withTitle: outdated ? "Update" : "Connect")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let backup = try cursor.install()
            codexReport(backup.map { [$0] } ?? [], [], reminder: "Cursor reloads the file by itself. Chats started from now on appear on the panel.")
        } catch {
            codexReport([], ["The hooks were not added: \(error)"], reminder: nil)
        }
    }

    @objc private func disconnectCursor() {
        Confirmation.disconnectCursor(file: cursorFile, kept: AppDelegate.shown(cursor.supportDirectory)).run(ask: confirmed) {
            do {
                let backup = try cursor.uninstall()
                codexReport(backup.map { [$0] } ?? [], [], reminder: backup == nil ? nil : "Wingmirror's entries were taken out of \(cursorFile).")
            } catch {
                codexReport([], ["The hooks were not removed: \(error)"], reminder: nil)
            }
        }
    }

    // MARK: Grok Build terminal

    @objc private func connectGrok() {
        guard options.canManageConnections else { return }
        let alert = NSAlert()
        alert.messageText = "Connect Grok Build (preview)?"
        alert.informativeText = SetupAgentRow.grokChanges + " Grok Bot is separate."
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try grok.install()
            codexReport([], [], reminder: SetupAgentRow.grokRestart)
        } catch { warn("Grok Build could not connect", "\(error)") }
        refreshSetup()
    }

    @objc private func disconnectGrok() {
        guard options.canManageConnections else { return }
        Confirmation(title: "Disconnect Grok Build?",
                     detail: "Remove Wingmirror’s status hooks and helper from ~/.grok/hooks. Edited files are kept. Restart Grok Build afterwards.",
                     proceed: "Disconnect").run(ask: confirmed) {
            do { try grok.uninstall() }
            catch { warn("Grok Build could not disconnect", "\(error)") }
            refreshSetup()
        }
    }

    @objc private func disconnectClaude() {
        Confirmation.disconnectClaude(settings: AppDelegate.shown(installer.settingsURL)).run(ask: confirmed) {
            report { try self.installer.uninstall() }
        }
    }

    private func report(_ work: () throws -> HooksInstaller.Report) {
        let alert = NSAlert()
        do {
            let result = try work()
            alert.messageText = "Done"
            alert.informativeText = (result.changes + (result.backup.map { ["Backup: \($0.path)"] } ?? [])).joined(separator: "\n")
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "Nothing was changed"
            alert.informativeText = "\(error)"
        }
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: setup window

    nonisolated static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? BusConfig.defaultVersion }

    private func makeSetupModel() -> SetupModel {
        let model = SetupModel()
        // No questions asked here: the window itself says what each step changes.
        model.connectClaude = { [weak self, weak model] in
            guard let self else { return }
            do { _ = try self.installer.install(claudeVersion: claudeVersion()); model?.problem = nil }
            catch { model?.problem = "Claude Code was not connected, and nothing was changed: \(error)" }
            self.refreshSetup()
        }
        model.connectCodex = { [weak self, weak model] in
            guard let self else { return }
            let problems = self.installCodex().problems
            model?.problem = problems.isEmpty ? nil : "Codex was not fully connected. " + problems.joined(separator: " ")
            self.refreshSetup()
        }
        model.connectCopilot = { [weak self, weak model] in
            guard let self else { return }
            do { _ = try self.copilot.install(); model?.problem = nil }
            catch { model?.problem = "GitHub Copilot was not connected: \(error)" }
            self.refreshSetup()
        }
        model.connectCursor = { [weak self, weak model] in
            guard let self else { return }
            do { _ = try self.cursor.install(); model?.problem = nil }
            catch { model?.problem = "Cursor was not connected, and nothing was changed: \(error)" }
            self.refreshSetup()
        }
        model.connectGrok = { [weak self, weak model] in
            guard let self, self.options.canManageConnections else { return }
            do { try self.grok.install(); model?.problem = nil }
            catch { model?.problem = "Grok Build could not connect. \(error)" }
            self.refreshSetup()
        }
        model.allowTouch = { [weak self] in self?.openInputMonitoring() }
        model.showDemo = { [weak self] in self?.toggleDemo() }
        model.tryIt = { [weak self] in self?.startTrial() }
        model.reopen = {
            // The new copy starts a moment after this one has let go of the port.
            let again = Process()
            again.executableURL = URL(fileURLWithPath: "/bin/sh")
            again.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
            try? again.run()
            NSApp.terminate(nil)
        }
        model.toggleLogin = { [weak self] in self?.toggleLogin(); self?.refreshSetup() }
        model.finish = { [weak self] in self?.setupWindow?.close() }
        return model
    }

    /// Asks the test question the way any agent asks one, and waits for the tap. The request is
    /// held open by the bus until then, so it is the app's own to keep and to drop.
    private func startTrial() {
        guard let model = setupModel, trialTask == nil else { return }
        trialAttempt += 1
        let attempt = trialAttempt
        var request = URLRequest(url: url.appendingPathComponent("hooks/agent/\(SetupTrial.agent)/ask"))
        request.httpMethod = "POST"
        // Longer than the bus holds it, so it is the bus that says nobody answered.
        request.timeoutInterval = TimeInterval(SetupTrial.holdSeconds + 15)
        request.httpBody = try? JSONSerialization.data(withJSONObject: SetupTrial.ask)
        let task = OwnRequests.session.dataTask(with: request) { [weak self] data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode
            DispatchQueue.main.async { [weak self] in
                // An asking that was withdrawn has nothing to say about the one after it.
                guard let self, attempt == self.trialAttempt else { return }
                let reply = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                self.trialTask = nil
                self.setupModel?.trial = SetupTrial.outcome(status: status, reply: reply)
                self.endTrial()
            }
        }
        trialTask = task
        model.trial = .waiting
        task.resume()
    }

    /// Takes the test question off the panel unanswered, when the setup window closes under it.
    private func withdrawTrial() {
        guard let task = trialTask else { return }
        trialAttempt += 1
        trialTask = nil
        // Hanging up is enough for the bus to drop the question; ending the session says so outright.
        task.cancel()
        setupModel?.trial = .notTried
        endTrial()
    }

    /// The test's session is ended, so no card for it is left on the panel.
    private func endTrial() {
        send("POST", "hooks/agent/\(SetupTrial.agent)", SetupTrial.end) { _, _ in }
    }

    private func refreshSetup() {
        guard !isDemo, let model = setupModel else { return }
        bus.latestAgentEvents { [weak model] events in
            if model?.latestEvents != events { model?.latestEvents = events }
        }
        let edge = NSScreen.screens.first { PanelPlacement.isEdge($0.localizedName) }
        model.edge = edge.map { "\(Int($0.frame.width)) × \(Int($0.frame.height))" }
        switch placement {
        case .edge: model.place = .edge
        case .display(let index, _):
            let titles = PanelPlacement.titles(screens: screens())
            model.place = .display(titles.indices.contains(index) ? titles[index] : "another display")
        case .window: model.place = .window(chosen: panelChoice == .window && !options.preferWindow)
        case nil: model.place = nil
        }
        model.displayAnswering = displayAsked ? displayInfo?["brightness"] is Int : nil
        let status = try? installer.status()
        model.claudeConnected = status.map { $0.statusLineInstalled && $0.missingEvents.isEmpty } ?? false
        model.claudeDetail = status.map { $0.statusLineInstalled || !$0.hookEvents.isEmpty ? " It is partly connected now; Connect repairs it." : "" } ?? ""
        model.codexPresent = codexHooks.codexPresent
        model.codexConnected = codexHooksComplete
        model.copilotPresent = copilot.copilotPresent
        model.copilotConnected = copilot.status().current
        model.copilotAsks = copilot.asksBeforeRisky
        model.cursorPresent = cursor.cursorPresent
        model.cursorConnected = cursor.status().current
        model.cursorAsks = cursor.asksBeforeRisky
        model.grokPresent = grok.grokPresent
        model.grokConnected = grok.status().current
        model.touchAllowed = TouchDevice.accessGranted()
        model.touchWorking = touch.status == .active
        model.touchPause = TouchRow.pause(place: model.place, windowOnly: options.preferWindow,
                                          visible: window?.isVisible == true, enabled: touchEnabled,
                                          waiting: touch.status == .waitingForDevice)
        model.loginAvailable = Bundle.main.bundleURL.pathExtension == "app"
        model.loginOn = model.loginAvailable && SMAppService.mainApp.status == .enabled
    }

    /// Recalculate the scroll area when the window moves between displays, or a
    /// display changes resolution. Keep the title and Done button in reach.
    @objc private func fitSetupToScreen() {
        guard let model = setupModel, let screen = setupWindow?.screen ?? NSScreen.main else { return }
        let limit = Setup.stepsLimit(screenHeight: screen.visibleFrame.height)
        if model.stepsLimit != limit { model.stepsLimit = limit }
    }

    @objc private func showSetup() {
        guard options.canManageConnections, !isDemo else { return }
        if setupWindow == nil {
            let model = makeSetupModel()
            setupModel = model
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Setup.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Wingmirror Setup"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(red: 0x0B / 255, green: 0x0C / 255, blue: 0x0E / 255, alpha: 1)
            window.contentView = NSHostingView(rootView: SetupView(model: model))
            window.center()
            NotificationCenter.default.addObserver(self, selector: #selector(setupClosed), name: NSWindow.willCloseNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(fitSetupToScreen), name: NSWindow.didChangeScreenNotification, object: window)
            setupWindow = window
        }
        refreshSetup()
        fetchDisplay()
        // On a small screen the steps scroll and the window stays on it.
        fitSetupToScreen()
        setupTimer?.invalidate()
        setupTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshSetup() }
        }
        NSApp.activate(ignoringOtherApps: true)
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func setupClosed() {
        UserDefaults.standard.set(true, forKey: "setupShown")
        setupTimer?.invalidate()
        setupTimer = nil
        withdrawTrial()
    }

    /// The same example every time, without probing the owner's hooks or touch permissions.
    private func drawSetup(to output: URL) {
        let model = SetupModel()
        model.edge = "2560 × 720"
        model.displayAnswering = true
        model.codexPresent = true
        model.copilotPresent = true
        model.cursorPresent = true
        let view = NSHostingView(rootView: SetupView(model: model))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        draw(view, named: "setup window", to: output)
    }

    /// Draws one of the app's own windows into a picture without showing it, and quits.
    private func draw(_ view: NSView, named name: String, to output: URL) {
        if view.frame.isEmpty { view.frame = NSRect(origin: .zero, size: view.fittingSize) }
        view.appearance = NSAppearance(named: .darkAqua)
        let holder = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        holder.contentView = view
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fail("could not draw the \(name)") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fail("could not draw the \(name)") }
            do { try png.write(to: output) } catch { fail("could not write \(output.path): \(error)") }
            print("\(name) written to \(output.path)")
            shutdownWingmirror()
            exit(0)
        }
    }

    // MARK: Shopify

    private func makeShopifyModel() -> ShopifyConnectModel {
        let model = ShopifyConnectModel()
        if !(shopify.secrets is ShopifyKeychain) { model.keeping = "This run keeps it in memory only, until it quits, and it goes only to Shopify." }
        model.openDashboard = { NSWorkspace.shared.open(ShopifyWords.devDashboard) }
        model.cancel = { [weak self] in self?.shopifyWindow?.close() }
        model.check = { [weak model] in
            guard let model else { return }
            switch model.entry {
            case .failure(let problem):
                model.state = .failed(problem.words)
            case .success(let entry):
                model.state = .checking
                model.checkedWith = entry
                let transport = shopify.transport
                // Each request waits for its answer, so not here on the main thread.
                Task { @MainActor [weak model] in
                    let found = await Task.detached(priority: .userInitiated) {
                        ShopifyCheck.run(domain: entry.domain, credential: entry.credential, transport: transport)
                    }.value
                    // Only if nothing was changed while Shopify was being asked.
                    guard let model, model.state == .checking, let asked = model.checkedWith,
                          asked.domain == entry.domain, asked.credential == entry.credential else { return }
                    switch found {
                    case .success(let checked): model.state = .checked(checked)
                    case .failure(let problem): model.state = .failed(problem.reason)
                    }
                }
            }
        }
        model.connect = { [weak self, weak model] in
            guard let model, case .checked(let checked) = model.state, let entry = model.checkedWith else { return }
            guard shopify.connect(checked, as: entry.domain, with: entry.credential) else { model.state = .failed(ShopifyConnecting.notKept); return }
            self?.shopifyWindow?.close()
        }
        return model
    }

    @objc private func showAssistantUpdates() {
        guard options.canManageConnections, !isDemo else { return }
        assistantWindow?.close()
        let available = NSScreen.main?.visibleFrame.height ?? .infinity
        let size = CGSize(width: AssistantUpdatesView.width, height: AssistantUpdatesView.height(for: available))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Assistant Updates"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Setup.bg)
        let view = AssistantUpdatesView(skill: AssistantProgressSkill(), screenHeight: available, choices: AssistantShortcut.selected(for: options)) { choices in
            UserDefaults.standard.set(choices.map(\.rawValue).sorted(), forKey: AssistantShortcut.key)
            ownerActions.setAssistantShortcuts(choices)
        } done: { [weak window] in window?.close() }
        window.contentView = NSHostingView(rootView: view)
        window.center()
        assistantWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func showShopifyConnect() {
        // Opened afresh each time, so nothing typed before is still in it.
        shopifyWindow?.close()
        let model = makeShopifyModel()
        shopifyModel = model
        let available = NSScreen.main?.visibleFrame.height ?? .infinity
        let size = CGSize(width: ShopifyConnectView.width, height: ShopifyConnectView.height(for: available))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Connect a Shopify Store"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0x0B / 255, green: 0x0C / 255, blue: 0x0E / 255, alpha: 1)
        window.contentView = NSHostingView(rootView: ShopifyConnectView(model: model, screenHeight: available))
        window.center()
        shopifyWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func checkShopifyNow() { shopify.provider.checkNow() }

    @objc private func disconnectShopify(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String], let domain = info["domain"] else { return }
        Confirmation.disconnectShopify(name: info["name"] ?? domain, domain: domain).run(ask: confirmed) {
            if !shopify.disconnect(domain) {
                warn("The store is still connected", "Wingmirror could not remove the credential for \(domain) from Keychain. Check that your keychain is unlocked, then choose Disconnect again.")
            }
        }
    }

    // MARK: a connection made by an older version

    /// A newer version may listen for something the connection on this Mac does not send yet.
    /// Adding it changes ~/.claude/settings.json, so it is offered, once per launch, not done.
    private func offerReconnect() {
        guard setupWindow == nil, let status = try? installer.status(), status.statusLineInstalled, !status.missingEvents.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Update the Claude Code connection?"
        alert.informativeText = status.updateReason + " The file is backed up first and nothing of yours is changed. Sessions already open pick it up when they are restarted."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { _ = try installer.install(claudeVersion: claudeVersion()) } catch { warn("The connection was not updated", "\(error)") }
    }

    /// The same for Codex. A Mac connected when Codex could only say that a turn had ended has
    /// the notify setting and no hooks, and one connected by an earlier set may lack some.
    private func offerCodexUpdate() {
        guard setupWindow == nil, codexHooks.codexPresent, let status = try? codexHooks.status() else { return }
        guard status.installed ? !status.missingEvents.isEmpty : codex.isInstalled else { return }
        let alert = NSAlert()
        alert.messageText = "Update the Codex connection?"
        alert.informativeText = "This version of Wingmirror can show Codex sessions as they work, and lets you approve what they ask for from the panel. That needs hooks in ~/.codex/hooks.json: they are added beside any already there, the file is backed up first and nothing of yours is changed. Codex will then ask you to review and trust them before it runs them: Settings → Hooks in the app, or /hooks in the terminal."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let problems = installCodex().problems
        if !problems.isEmpty { warn("The connection was not updated", problems.joined(separator: "\n")) }
    }

    // MARK: updates

    @objc private func openReleaseNotes() {
        guard !isDemo else { return }
        NSWorkspace.shared.open(UpdateCheck.notes)
    }

    @objc private func checkForUpdatesFromMenu() { checkForUpdates(byRequest: true) }

    /// Asked for from the menu, it always answers. By itself it looks once a day and speaks up
    /// only when there is something newer.
    private func checkForUpdates(byRequest: Bool) {
        guard !isDemo else { return }
        let defaults = UserDefaults.standard
        if !byRequest {
            guard Date().timeIntervalSince1970 - defaults.double(forKey: "updateCheckedAt") > 86_400 else { return }
        }
        defaults.set(Date().timeIntervalSince1970, forKey: "updateCheckedAt")
        UpdateCheck.fetch { [weak self] release in
            guard let self, !self.isDemo else { return }
            let alert = NSAlert()
            if let release, UpdateCheck.isNewer(release.version, than: AppDelegate.version) {
                // Offered once by itself; after that it waits to be asked.
                if !byRequest, defaults.string(forKey: "updateOffered") == release.version { return }
                defaults.set(release.version, forKey: "updateOffered")
                alert.messageText = "Wingmirror \(release.version) is available"
                alert.informativeText = "You have \(AppDelegate.version). Review the changes and installation instructions on GitHub."
                alert.addButton(withTitle: "View Release on GitHub")
                alert.addButton(withTitle: "Later")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.page) }
                return
            }
            guard byRequest else { return }
            alert.messageText = release == nil ? "Could not check for updates" : "Wingmirror is up to date"
            alert.informativeText = release == nil
                ? "Wingmirror couldn’t verify the latest release on GitHub. Try again later."
                : "You have \(AppDelegate.version). There’s no newer stable release on GitHub."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // MARK: web view

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard webView === self.webView, let target = navigationAction.request.url,
              panelPage.allows(target, mainFrame: navigationAction.targetFrame?.isMainFrame != false) else {
            return decisionHandler(.cancel)
        }
        // Kept for the checks a snapshot runs; a long-lived panel has no use for the list.
        if options.snapshot != nil, let frame = navigationAction.targetFrame, !frame.isMainFrame { widgetFrames.append(frame) }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        // A page loaded while the Mac is locked starts covered.
        setLocked(locked)
        if options.startAmbient && !requestedAmbient {
            requestedAmbient = true
            if !locked && !isDemo {
                webView.evaluateJavaScript("window.wingmirrorStartAmbient = true", completionHandler: nil)
                // Report the launch result once to the command-line caller. No widget data.
                DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self, weak webView] in
                    guard let self, let webView, webView === self.webView else { return }
                    let display = if case .edge = self.placement { "Edge" } else { "other display" }
                    webView.evaluateJavaScript("window.wingmirror?.ambientVisible()") { visible, _ in
                        let shown = webView.window?.isVisible == true && visible as? Bool == true
                        let status = shown ? "visible" : "not showing"
                        FileHandle.standardOutput.write(Data("Wingmirror Ambient \(status) on \(display)\n".utf8))
                    }
                }
            }
        }
        guard options.snapshot != nil else { return }
        if options.page > 0 {
            // Give the host a moment to load its widgets list before switching page.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.widgetFrames = []
                webView.evaluateJavaScript("wingmirror.showPage(\(self.options.page))", completionHandler: nil)
            }
        }
        if let script = options.evaluate {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                webView.evaluateJavaScript(script) { result, error in
                    print("eval: \(error.map { "failed: \($0.localizedDescription)" } ?? String(describing: result ?? "done"))")
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (options.settle ?? 4)) { self.runChecks() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if options.snapshot != nil { fail("the panel did not load: \(error.localizedDescription)") }
        // The bus may not be up yet, or was restarted: try again shortly.
        loadAgain(webView, after: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if options.snapshot != nil { fail("the panel stopped loading: \(error.localizedDescription)") }
        loadAgain(webView, after: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if diagnostics && !isDemo { bus.note("error", "app: the panel's web content process ended; loading the page again") }
        if options.snapshot != nil { fail("the panel's web content process ended") }
        // The system can end the process that draws the page (memory pressure, a crash). Nothing
        // is drawn again until the page is loaded afresh.
        loadAgain(webView, after: nil)
    }

    /// Loads the panel's page again in a moment. A plain reload is not enough: there may be no
    /// page to reload.
    private func loadAgain(_ view: WKWebView, after error: Error?) {
        // A load that was dropped because a newer one took its place needs no help.
        if let error = error as NSError?, error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        guard view === webView, view !== retryingView else { return }
        retryingView = view
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak view] in
            guard let self, let view, self.webView === view else { return }
            self.retryingView = nil
            view.load(URLRequest(url: self.panelPage.url))
        }
    }

    // MARK: snapshot mode

    /// What every widget frame is asked about itself: does anything overflow, is every button big
    /// enough to hit, and did the fonts load.
    private static let frameCheck = """
    (() => {
      const buttons = Array.from(document.querySelectorAll('button')).map((b) => { const r = b.getBoundingClientRect(); return { text: (b.textContent || b.getAttribute('aria-label') || '').trim(), w: Math.round(r.width), h: Math.round(r.height) }; });
      return JSON.stringify({
        page: location.pathname,
        overflow: document.documentElement.scrollWidth > window.innerWidth || document.documentElement.scrollHeight > window.innerHeight,
        size: [window.innerWidth, window.innerHeight],
        small: buttons.filter((b) => (b.w > 0 || b.h > 0) && (b.w < 64 || b.h < 64)),
        buttons: buttons.length,
        fonts: ['600 26px "Barlow Semi Condensed"', '600 60px "Barlow"', '500 30px "JetBrains Mono"'].map((f) => document.fonts.check(f)),
        text: document.body.innerText.replace(/\\s+/g, ' ').trim().slice(0, 300)
      });
    })()
    """

    private func evaluateInFrames(_ script: String, _ done: @escaping ([String]) -> Void) {
        guard let webView else { return done([]) }
        var results: [String] = []
        let group = DispatchGroup()
        for frame in widgetFrames {
            group.enter()
            webView.evaluateJavaScript(script, in: frame, in: .page) { result in
                if case .success(let value) = result, let text = value as? String { results.append(text) }
                group.leave()
            }
        }
        group.notify(queue: .main) { done(results.sorted()) }
    }

    /// Asks every widget frame to do two things only some may do. The rail lists neither the
    /// `pending` topic nor `resolve_pending`, so it must be refused both.
    private static let gateCheck = """
    let leaked = false;
    wm.subscribe('pending', () => { leaked = true; });
    let outcome;
    try { await wm.action('resolve_pending', { id: 'act_000000000000', behavior: 'allow' }); outcome = 'accepted'; }
    catch (error) { outcome = error.message; }
    await new Promise((resolve) => setTimeout(resolve, 400));
    return location.pathname + ' resolve_pending: ' + outcome + ', pending topic delivered: ' + leaked;
    """

    private func runGate(_ done: @escaping () -> Void) {
        guard let webView else { return done() }
        let group = DispatchGroup()
        for frame in widgetFrames {
            group.enter()
            webView.callAsyncJavaScript(AppDelegate.gateCheck, arguments: [:], in: frame, in: .page) { result in
                if case .success(let value) = result { print("gate \(value)") } else { print("gate check failed to run") }
                group.leave()
            }
        }
        group.notify(queue: .main, execute: done)
    }

    private func runChecks() {
        guard let webView, let output = options.snapshot else { return }
        let press = "(() => { const b = document.querySelector('.wm-button.primary'); if (b) { b.click(); return 'pressed'; } return ''; })()"
        let finish: @MainActor @Sendable () -> Void = {
            self.evaluateInFrames(AppDelegate.frameCheck) { results in
                results.forEach { print($0) }
                let configuration = WKSnapshotConfiguration()
                configuration.snapshotWidth = NSNumber(value: Double((self.options.viewSize ?? PanelPlacement.nativeSize).width))
                webView.takeSnapshot(with: configuration) { image, error in
                    guard let image, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                          let png = bitmap.representation(using: .png, properties: [:]) else {
                        fail("snapshot failed: \(error?.localizedDescription ?? "no image")")
                    }
                    do { try png.write(to: output) } catch { fail("could not write \(output.path): \(error)") }
                    print("snapshot \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) written to \(output.path)")
                    shutdownWingmirror()
                    exit(0)
                }
            }
        }
        if !options.injectDrags.isEmpty {
            // A finger held still for longer than a card takes to pick up, moved in steps, lifted.
            func drag(_ index: Int) {
                guard index < options.injectDrags.count else { return finish() }
                let (from, to) = options.injectDrags[index]
                let flip = { (point: CGPoint) in CGPoint(x: point.x, y: (self.options.viewSize ?? PanelPlacement.nativeSize).height - point.y) }
                deliver(.down(flip(from)))
                let steps = 10
                for step in 1...steps {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7 + 0.04 * Double(step)) {
                        let part = CGFloat(step) / CGFloat(steps)
                        self.deliver(.move(flip(CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))))
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7 + 0.04 * Double(steps) + 0.15) {
                    self.deliver(self.options.injectLost ? .cancel : .up(flip(to)))
                    print("injected a drag from \(Int(from.x)),\(Int(from.y)) to \(Int(to.x)),\(Int(to.y))")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { drag(index + 1) }
                }
            }
            drag(0)
        } else if !options.injectTaps.isEmpty {
            // The same path a touch takes: a tracker event handed to the window. Each tap waits
            // for the one before it to have its effect.
            func tap(_ index: Int) {
                guard index < options.injectTaps.count else { return finish() }
                let point = options.injectTaps[index]
                // Given from the view's top left, which at the panel's own size is the panel's.
                let view = CGPoint(x: point.x, y: (self.options.viewSize ?? PanelPlacement.nativeSize).height - point.y)
                deliver(.down(view))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    self.deliver(self.options.injectLost ? .cancel : .up(view))
                    print("injected a \(self.options.injectLost ? "touch that was lost" : "tap") at \(Int(point.x)),\(Int(point.y))")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { tap(index + 1) }
                }
            }
            tap(0)
        } else if options.tapApprove {
            evaluateInFrames(press) { results in
                print("tap approve: \(results.contains("pressed") ? "pressed" : "no Approve button found")")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: finish)
            }
        } else if options.gateCheck {
            runGate(finish)
        } else {
            finish()
        }
    }
}

@MainActor func runApp(options: AppOptions, bus: Bus) -> Never {
    let app = NSApplication.shared
    let delegate = AppDelegate(options: options, bus: bus)
    app.delegate = delegate
    // A menubar app: no Dock icon, no main menu.
    app.setActivationPolicy(.accessory)
    app.run()
    exit(0)
}
