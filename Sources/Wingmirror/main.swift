import AppKit
import os
import WingmirrorBus
import WingmirrorDiagnostics
import WingmirrorDisplay
import WingmirrorHooks
import WingmirrorPanel
import WingmirrorShopify

// Wingmirror                      menubar app: starts the bus and shows the panel
// Wingmirror --ambient            show the ambient page once after startup, if no decision is waiting
// Wingmirror --window             same, but in an ordinary window even when the Edge is attached
// Wingmirror --headless           the bus only
// Wingmirror --snapshot out.png   render the panel off screen, print checks, write a picture, quit
//                                 (add --tap-approve to press the first Approve button first, or
//                                 --view-size 1920x1080 to draw it as a view of that size holds it,
//                                 or --settle 12 to wait that many seconds before the picture;
//                                 --page, --eval, --inject-tap, --inject-drag, --inject-lost and
//                                 --gate-check go with it too, as the README's table has them)
// Wingmirror --setup-snapshot out.png     draw the setup window as it would look here, and quit
// Wingmirror --shopify-snapshot out.png   draw the window that connects a store, and quit
// Wingmirror hooks install | uninstall | status          Claude Code
// Wingmirror hooks install codex | uninstall codex        Codex
// Wingmirror hooks install copilot | uninstall copilot    GitHub Copilot
// Wingmirror hooks install cursor | uninstall cursor      Cursor
// Wingmirror hooks install | uninstall | status grok      Grok Build terminal
// Wingmirror widget new <id> [name]      start a widget in your widgets folder
// Wingmirror widget validate <folder>    check a widget folder
// Wingmirror widget pack <folder>        zip a valid widget as <id>.wmwidget
// Wingmirror mcp                         the MCP server, on standard input and output
// Wingmirror --version                   print the bundle or source version and quit
// Wingmirror diagnostics report <log>    print the diagnostics report made from a log file

let environment = ProcessInfo.processInfo.environment
let arguments = Array(CommandLine.arguments.dropFirst())
let configuredPort: UInt16?
do { configuredPort = try RunMode.configuredPort(environment["WINGMIRROR_PORT"]) }
catch { fail("\(error)") }
let commandPort = configuredPort ?? RunMode.livePort

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// The installed Claude Code version, recorded so a later schema change can be traced to it.
func claudeVersion() -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["claude", "--version"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return text.split(separator: " ").first.map(String.init)
}

if arguments.first == "hooks", arguments.count == 3, arguments[2] == "codex" {
    var codex = CodexInstaller.standard()
    if let file = environment["WINGMIRROR_CODEX_CONFIG"] { codex.configURL = URL(fileURLWithPath: file) }
    if let folder = environment["WINGMIRROR_SUPPORT_DIR"] { codex.supportDirectory = URL(fileURLWithPath: folder, isDirectory: true) }
    // The hooks are the connection proper; the notify setting is what earlier versions used.
    var codexHooks = CodexHooksInstaller.standard()
    if let file = environment["WINGMIRROR_CODEX_HOOKS"] { codexHooks.hooksURL = URL(fileURLWithPath: file) }
    if let folder = environment["WINGMIRROR_SUPPORT_DIR"] { codexHooks.supportDirectory = URL(fileURLWithPath: folder, isDirectory: true) }
    do {
        switch arguments[1] {
        case "install":
            let backup = try codexHooks.install()
            print("hooks added to \(codexHooks.hooksURL.path)\(backup.map { "\nbackup: \($0.path)" } ?? "")")
            print("Codex runs them once you have reviewed and trusted them: Settings → Hooks, or /hooks in the terminal.")
            if codex.codexPresent {
                if let backup = try codex.install() { print("added to \(codex.configURL.path)\nbackup: \(backup.path)") } else { print("already installed") }
            }
        case "uninstall":
            if let backup = try codexHooks.uninstall() { print("hooks removed from \(codexHooks.hooksURL.path)\nbackup: \(backup.path)") }
            if let backup = try codex.uninstall() { print("removed from \(codex.configURL.path)\nbackup: \(backup.path)") } else { print("not installed") }
        default:
            fail("usage: Wingmirror hooks install codex | uninstall codex")
        }
    } catch {
        fail("\(error)")
    }
    exit(0)
}

if arguments.first == "hooks", arguments.count == 3, arguments[2] == "copilot" {
    var copilot = CopilotInstaller.standard()
    if let file = environment["WINGMIRROR_COPILOT_HOOKS"] { copilot.hooksURL = URL(fileURLWithPath: file) }
    if let folder = environment["WINGMIRROR_SUPPORT_DIR"] { copilot.supportDirectory = URL(fileURLWithPath: folder, isDirectory: true) }
    do {
        switch arguments[1] {
        case "install":
            let backup = try copilot.install()
            print("hooks written to \(copilot.hooksURL.path)\(backup.map { "\nbackup: \($0.path)" } ?? "")")
        case "uninstall":
            print(try copilot.uninstall() ? "removed \(copilot.hooksURL.path)" : "not installed")
        default:
            fail("usage: Wingmirror hooks install copilot | uninstall copilot")
        }
    } catch {
        fail("\(error)")
    }
    exit(0)
}

if arguments.first == "hooks", arguments.count == 3, arguments[2] == "cursor" {
    // WINGMIRROR_CURSOR_HOOKS, read by `standard`, names another file to work on.
    var cursor = CursorInstaller.standard(environment: environment)
    if let folder = environment["WINGMIRROR_SUPPORT_DIR"] { cursor.supportDirectory = URL(fileURLWithPath: folder, isDirectory: true) }
    cursor.asksBeforeRisky = UserDefaults.standard.bool(forKey: "cursorAsksBeforeRisky")
    do {
        switch arguments[1] {
        case "install":
            let backup = try cursor.install()
            print("hooks added to \(cursor.hooksURL.path)\(backup.map { "\nbackup: \($0.path)" } ?? "")")
        case "uninstall":
            if let backup = try cursor.uninstall() { print("hooks removed from \(cursor.hooksURL.path)\nbackup: \(backup.path)") } else { print("not installed") }
        default:
            fail("usage: Wingmirror hooks install cursor | uninstall cursor")
        }
    } catch {
        fail("\(error)")
    }
    exit(0)
}

if arguments.first == "hooks", arguments.count == 3, arguments[2] == "grok" {
    guard commandPort == RunMode.livePort else { fail("Manage Grok Build hooks from the live app.") }
    let grok = GrokInstaller.standard()
    do {
        switch arguments[1] {
        case "install":
            print(try grok.install() ? "Wrote \(grok.hooksURL.path). Restart Grok Build to load the status hooks." : "Already installed.")
        case "uninstall":
            print(try grok.uninstall() ? "Removed \(grok.hooksURL.path). Restart Grok Build." : "No Wingmirror registration found.")
        case "status":
            let status = grok.status()
            print(status.current ? "Grok Build status hooks installed." : status.installed ? "Check the Grok Build helper." : "Grok Build status hooks not installed.")
        default:
            fail("usage: Wingmirror hooks install grok | uninstall grok | status grok")
        }
    } catch { fail("\(error)") }
    exit(0)
}

if arguments == ["--version"] {
    print(AppDelegate.version)
    exit(0)
}

if arguments.first == "mcp" { MCPServer.run(port: commandPort) }

if arguments.first == "hooks" {
    var installer = HooksInstaller.standard(port: commandPort)
    if let settings = environment["WINGMIRROR_SETTINGS"] { installer.settingsURL = URL(fileURLWithPath: settings) }
    if let support = environment["WINGMIRROR_SUPPORT_DIR"] { installer.supportDirectory = URL(fileURLWithPath: support, isDirectory: true) }
    do {
        switch arguments.dropFirst().first {
        case "install":
            let report = try installer.install(claudeVersion: claudeVersion())
            print("installed into \(installer.settingsURL.path)")
            if let backup = report.backup { print("backup: \(backup.path)") }
            report.changes.forEach { print("  \($0)") }
            print("New sessions use the hooks straight away; a session that is already open may need restarting.")
        case "uninstall":
            let report = try installer.uninstall()
            print("removed from \(installer.settingsURL.path)")
            if let backup = report.backup { print("backup: \(backup.path)") }
            report.changes.forEach { print("  \($0)") }
        case "status":
            let status = try installer.status()
            print("status line: \(status.statusLineInstalled ? "installed" : "not installed")")
            print("hooks: \(status.hookEvents.isEmpty ? "none" : status.hookEvents.joined(separator: ", "))")
            let absent = status.missingEvents.filter { !status.outdatedEvents.contains($0) }
            if !absent.isEmpty, !status.hookEvents.isEmpty { print("missing: \(absent.joined(separator: ", "))") }
            if let wait = status.permissionTimeout {
                print("waits for an answer: \(wait) s\(status.outdatedEvents.isEmpty ? "" : " (out of date: this version waits \(HooksInstaller.permissionTimeout) s; run hooks install to update)")")
            }
            if let previous = status.previousStatusLineCommand { print("previous status line command: \(previous)") }
            if let version = status.installedForClaudeVersion { print("installed for Claude Code \(version)") }
        default:
            fail("usage: Wingmirror hooks install | uninstall | status")
        }
    } catch {
        fail("\(error)")
    }
    exit(0)
}

let supportFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wingmirror", isDirectory: true)

if arguments.first == "widget" {
    let rest = Array(arguments.dropFirst())
    do {
        switch rest.first {
        case "new":
            guard rest.count >= 2 else { fail("usage: Wingmirror widget new <id> [name]") }
            let parent = environment["WINGMIRROR_WIDGETS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? supportFolder.appendingPathComponent("widgets", isDirectory: true)
            let name = rest.count >= 3 ? rest.dropFirst(2).joined(separator: " ") : rest[1].split(separator: "-").map { $0.capitalized }.joined(separator: " ")
            let folder = try WidgetKit.scaffold(id: rest[1], name: name, in: parent)
            print("created \(folder.path)")
            print("It appears under Widgets in the panel's settings area within a couple of seconds, and reloads when you save a file.")
        case "validate":
            guard rest.count == 2 else { fail("usage: Wingmirror widget validate <folder>") }
            let problems = WidgetKit.validate(URL(fileURLWithPath: rest[1], isDirectory: true))
            problems.forEach { print($0) }
            let errors = problems.filter { $0.level == .error }.count
            print(errors == 0 ? "valid\(problems.isEmpty ? "" : ", with \(problems.count) warning\(problems.count == 1 ? "" : "s")")" : "\(errors) error\(errors == 1 ? "" : "s")")
            exit(errors == 0 ? 0 : 1)
        case "pack":
            guard rest.count == 2 else { fail("usage: Wingmirror widget pack <folder>") }
            print("packed \(try WidgetKit.pack(URL(fileURLWithPath: rest[1], isDirectory: true)).path)")
        default:
            fail("usage: Wingmirror widget new <id> [name] | validate <folder> | pack <folder>")
        }
    } catch {
        fail("\(error)")
    }
    exit(0)
}

if arguments.first == "diagnostics" {
    // The report the menu copies, made from a log file named here, for reading one that was
    // sent in or written by a run on a spare port. What only the running app knows is left out.
    guard arguments.count == 3, arguments[1] == "report" else { fail("usage: Wingmirror diagnostics report <log file>") }
    let facts = DiagnosticsReport.Facts(app: Diagnostics.appLine, system: Diagnostics.systemLine, signed: Diagnostics.signing,
                                        display: "not looked at from the command line", look: "not looked at from the command line",
                                        agents: "not looked at from the command line", since: nil)
    print(DiagnosticsReport.text(log: Diagnostics.log(at: URL(fileURLWithPath: arguments[2])), facts: facts, now: Date()), terminator: "")
    exit(0)
}

var options = AppOptions(port: commandPort)
var headless = false
var remaining = arguments[...]
while let argument = remaining.popFirst() {
    switch argument {
    case "--headless": headless = true
    case "--window": options.preferWindow = true
    case "--ambient": options.startAmbient = true
    case "--demo": options.demo = true
    case "--tap-approve": options.tapApprove = true
    case "--gate-check": options.gateCheck = true
    case "--eval":
        guard let script = remaining.popFirst() else { fail("--eval needs a line of JavaScript to run in the panel's page") }
        options.evaluate = script
    case "--inject-tap":
        let parts = (remaining.popFirst() ?? "").split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { fail("--inject-tap needs x,y measured from the panel's top left") }
        options.injectTaps.append(CGPoint(x: parts[0], y: parts[1]))
    case "--inject-lost": options.injectLost = true
    case "--inject-drag":
        let parts = (remaining.popFirst() ?? "").split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { fail("--inject-drag needs x1,y1,x2,y2 measured from the panel's top left") }
        options.injectDrags.append((CGPoint(x: parts[0], y: parts[1]), CGPoint(x: parts[2], y: parts[3])))
    case "--setup-snapshot":
        guard let path = remaining.popFirst() else { fail("--setup-snapshot needs a file path") }
        options.setupSnapshot = URL(fileURLWithPath: path)
    case "--shopify-snapshot":
        guard let path = remaining.popFirst() else { fail("--shopify-snapshot needs a file path") }
        options.shopifySnapshot = URL(fileURLWithPath: path)
    case "--page":
        guard let index = remaining.popFirst().flatMap({ Int($0) }), index >= 0 else { fail("--page needs a page number, starting at 0") }
        options.page = index
    case "--view-size":
        let parts = (remaining.popFirst() ?? "").split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] >= 100, parts[1] >= 100 else { fail("--view-size needs a width and a height, as in 1920x1080") }
        options.viewSize = CGSize(width: parts[0], height: parts[1])
    case "--settle":
        guard let seconds = remaining.popFirst().flatMap({ Double($0) }), seconds >= 1, seconds <= 120 else { fail("--settle needs a number of seconds, from 1 to 120") }
        options.settle = seconds
    case "--snapshot":
        guard let path = remaining.popFirst() else { fail("--snapshot needs a file path") }
        options.snapshot = URL(fileURLWithPath: path)
    default:
        fail("usage: Wingmirror [--ambient] [--window | --headless | --snapshot <png> [--demo] [--page <n>] [--eval <javascript>] [--inject-tap <x>,<y>] [--inject-drag <x1>,<y1>,<x2>,<y2>] [--inject-lost] [--tap-approve] [--gate-check] [--view-size <w>x<h>] [--settle <seconds>] | --setup-snapshot <png> | --shopify-snapshot <png>]\n   or: Wingmirror hooks install | uninstall | status\n       Wingmirror hooks install | uninstall  codex | copilot | cursor\n       Wingmirror hooks install grok | uninstall grok | status grok\n       Wingmirror widget new <id> [name] | validate <folder> | pack <folder>\n       Wingmirror mcp\n       Wingmirror diagnostics report <log file>")
    }
}

let mode: RunMode
do {
    mode = try RunMode(options: options, headless: headless, configuredPort: configuredPort,
                       realDisplay: environment["WINGMIRROR_REAL_DISPLAY"] == "1")
} catch { fail("\(error)") }
let port = mode.port
options.port = port
if !mode.ownsPanel { options.preferWindow = true }

var config = BusConfig()
config.port = port
config.webRoot = PanelResources.webRoot
config.builtInWidgetRoots = [PanelResources.widgetsRoot]
let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wingmirror", isDirectory: true)
// Snapshots and headless runs on a spare port keep their layout to themselves.
if mode.isLive { config.layoutURL = support.appendingPathComponent("layout.json") }
// The daily tally of requests and sessions is kept beside the layout. A spare port keeps its own in memory.
if mode.isLive { config.tallyURL = support.appendingPathComponent("tally.json") }
// A spare port may be told where to keep one, so the Figures widget has something to show there.
else if port != 7317, let file = environment["WINGMIRROR_TALLY_FILE"] { config.tallyURL = URL(fileURLWithPath: file) }
// The sessions on the panel are kept beside the layout too, so that a restart does not empty it.
// A spare port keeps none unless told where.
if mode.isLive { config.sessionsURL = support.appendingPathComponent("sessions.json") }
else if port != 7317, let file = environment["WINGMIRROR_SESSIONS_FILE"] { config.sessionsURL = URL(fileURLWithPath: file) }
// The owner's own widgets. They are listed and drawn, but get no guarded action without a grant.
if let folder = environment["WINGMIRROR_WIDGETS_DIR"] {
    config.userWidgetRoots = [URL(fileURLWithPath: folder, isDirectory: true)]
} else if mode.isLive {
    let widgets = support.appendingPathComponent("widgets", isDirectory: true)
    try? FileManager.default.createDirectory(at: widgets, withIntermediateDirectories: true)
    config.userWidgetRoots = [widgets]
}
// Token totals come from Claude Code's transcripts. A spare port reads them only if told where.
if let transcripts = environment["WINGMIRROR_TRANSCRIPTS"] {
    config.claudeTranscripts = URL(fileURLWithPath: transcripts, isDirectory: true)
} else if mode.isLive {
    config.claudeTranscripts = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
}
// The owner's logo lives beside the layout; a spare port has one only if told where.
if let folder = environment["WINGMIRROR_LOGO_DIR"] {
    config.logoFolder = URL(fileURLWithPath: folder, isDirectory: true)
} else if mode.isLive {
    config.logoFolder = support
}
options.logoFolder = config.logoFolder
// The settings area on the panel can ask for the logo to be chosen or taken away; the choosing
// itself happens here on the Mac. A run with no logo folder refuses both.
if let folder = config.logoFolder, !mode.isAutomated {
    config.chooseLogo = {
        DispatchQueue.main.async { (NSApplication.shared.delegate as? AppDelegate)?.chooseLogoFromPanel() }
        return nil
    }
    config.removeLogo = { AppDelegate.removeLogoFiles(in: folder) }
}
// The owner's own pictures for agents live beside the layout too; a spare port has them only if told where.
if let folder = environment["WINGMIRROR_AGENT_ICONS_DIR"] {
    config.agentIconsFolder = URL(fileURLWithPath: folder, isDirectory: true)
} else if mode.isLive {
    config.agentIconsFolder = support.appendingPathComponent("agent-icons", isDirectory: true)
}
options.agentIconsFolder = config.agentIconsFolder
// The owner's own list of what makes a command worth asking about: one word or phrase to a line
// in risky-commands.txt beside the layout, lines starting with # left out. A spare port has one
// only if told where.
let riskyFile = environment["WINGMIRROR_RISKY_FILE"].map { URL(fileURLWithPath: $0) } ?? (mode.isLive ? support.appendingPathComponent("risky-commands.txt") : nil)
if let riskyFile {
    config.riskyPhrases = {
        guard let text = try? String(contentsOf: riskyFile, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }.prefix(200).map { String($0) }
    }
}
options.riskyFile = riskyFile
// The owner's actions for the action grid live beside the layout; a spare port has them only if told where.
let ownerActions = OwnerActions(folder: environment["WINGMIRROR_ACTIONS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? (mode.isLive ? support : nil))
if !mode.isAutomated { config.runOwnerAction = { ownerActions.run($0) } }
// A Claude Code session's own request is held for as long as the hook it comes by is given to
// wait, less a margin: the one figure is worked out from the other, so they cannot drift apart.
config.claudeHoldSeconds = BusConfig.hold(underHookTimeout: TimeInterval(HooksInstaller.permissionTimeout))
if let hold = environment["WINGMIRROR_HOLD_SECONDS"].flatMap({ TimeInterval($0) }) {
    config.mainHoldSeconds = hold
    config.claudeHoldSeconds = hold
}
// How long a helper's request is held is the owner's to choose, in the menu. A spare port
// takes it from the environment and knows nothing of the owner's choice.
if mode.isLive {
    config.subagentHold = { HelperHold.seconds(UserDefaults.standard.double(forKey: HelperHold.key)) }
} else if let hold = environment["WINGMIRROR_HELPER_HOLD_SECONDS"].flatMap({ TimeInterval($0) }) {
    config.subagentHoldSeconds = hold
}

if let directory = environment["WINGMIRROR_CAPTURE_DIR"] {
    // Saves every hook request, headers included, so real payloads can become fixtures.
    let folder = URL(fileURLWithPath: directory, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var counter = 0
    config.capture = { path, headers, body in
        counter += 1
        let name = String(format: "%05d", counter) + path.replacingOccurrences(of: "/", with: "_")
        let payload: Any = (try? JSONSerialization.jsonObject(with: body)) ?? String(decoding: body, as: UTF8.self)
        let record: [String: Any] = ["path": path, "headers": headers, "body": payload]
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? data.write(to: folder.appendingPathComponent(name + ".json"))
        }
    }
}
if mode.isLive {
    config.openSessionTerminal = { _, agent, cwd, terminal in
        DispatchQueue.main.async { _ = TerminalFinder.open(program: terminal["program"], tty: terminal["tty"], session: terminal["session"], agent: agent, cwd: cwd) }
    }
    config.sessionRunning = { cwd, terminal in TerminalFinder.running(tty: terminal["tty"], cwd: cwd) }
}
// Which agents have their hooks in place, for the panel to say so beside whether each has been
// heard from. An agent counts when everything this version installs for it is there, which is
// when the menu calls it connected. Claude Code's hooks name the port they post to, so they are
// looked for on this one; the other agents' scripts post to the live port, so a run on a spare
// port says nothing of them. A settings file that cannot be read leaves its agent not known.
if mode.isLive || (!mode.isSnapshot && environment["WINGMIRROR_SETTINGS"] != nil) {
    var claudeHooks = HooksInstaller.standard(port: port)
    if let settings = environment["WINGMIRROR_SETTINGS"] { claudeHooks.settingsURL = URL(fileURLWithPath: settings) }
    if let folder = environment["WINGMIRROR_SUPPORT_DIR"] { claudeHooks.supportDirectory = URL(fileURLWithPath: folder, isDirectory: true) }
    let live = port == 7317
    // A connection made by an earlier version gives Claude Code ten minutes to wait for an
    // answer, and no request can usefully be held past what is installed: the bus asks.
    config.claudeHookTimeout = { (try? claudeHooks.status())?.permissionTimeout.map { TimeInterval($0) } }
    config.agentsInstalled = {
        var found: [String: Bool] = [:]
        if let status = try? claudeHooks.status() { found["claude"] = status.statusLineInstalled && status.missingEvents.isEmpty }
        guard live else { return found }
        let codexHooks = (try? CodexHooksInstaller.standard().status()).map { $0.installed && $0.missingEvents.isEmpty } ?? false
        found["codex"] = codexHooks || CodexInstaller.standard().isInstalled
        var copilot = CopilotInstaller.standard()
        copilot.asksBeforeRisky = UserDefaults.standard.bool(forKey: "copilotAsksBeforeRisky")
        let copilotHooks = copilot.status()
        found["copilot"] = copilotHooks.installed && copilotHooks.current
        var cursor = CursorInstaller.standard()
        cursor.asksBeforeRisky = UserDefaults.standard.bool(forKey: "cursorAsksBeforeRisky")
        let cursorHooks = cursor.status()
        found["cursor"] = cursorHooks.installed && cursorHooks.current
        found["grok-build"] = GrokInstaller.standard().status().current
        return found
    }
}
// The Claude desktop app keeps a record of each Claude Code session it runs on this Mac. They
// are read, and only read, to tell such a session from one that has really finished: see
// `BusConfig.desktopSessions`. A spare port reads them only if told where, so a run with made-up
// sessions is never changed by what the owner happens to have open.
let desktopRecords = environment["WINGMIRROR_DESKTOP_SESSIONS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? (mode.isLive
        ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true) : nil)
if let desktopRecords {
    let reader = DesktopSessions(folder: desktopRecords)
    config.desktopSessions = { reader.read() }
}
// Claude Code keeps a small record of each running session, which says when a permission prompt
// is open and when it has gone. One is watched while a request of its session is held, so that
// an answer given at the keyboard takes the card off at once: see `BusConfig.watchPrompt`. They
// are only read. A spare port watches them only if told where, as with the desktop app's.
let sessionRecords = environment["WINGMIRROR_CLAUDE_SESSIONS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? (mode.isLive
        ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions", isDirectory: true) : nil)
if let sessionRecords {
    let records = ClaudeSessionRecords(folder: sessionRecords)
    config.watchPrompt = { session, heldAt, answered in records.watch(sessionID: session, heldAt: heldAt, answered: answered) }
    // The same records say whether a prompt is open in a session the panel holds nothing for,
    // so its card can say it is waiting at its own prompt: see `BusConfig.followPrompts`.
    config.followPrompts = { sessions, tell in records.follow(sessions, tell: tell) }
    config.lookAtPrompt = { records.look($0) }
}
if mode.isLive {
    config.endSession = { cwd, terminal, firstHeard in TerminalFinder.end(tty: terminal["tty"], cwd: cwd, firstHeard: firstHeard) }
    config.openTerminal = { _, agent, cwd in
        DispatchQueue.main.async { _ = TerminalFinder.activate(agent: agent, cwd: cwd) }
    }
}
// To the terminal when there is one, and to the system log, where an app opened from Finder
// can still be read back: log show --predicate 'subsystem == "app.wingmirror.Wingmirror"'.
let systemLog = Logger(subsystem: "app.wingmirror.Wingmirror", category: "bus")
// The live app also keeps the last of it in a file of its own beside the layout, which is the
// easiest place to read it back from: wingmirror.log, and wingmirror.log.1 before that.
// A run on a spare port writes one only if told where, and never to the live app's.
let logFile = mode.isLive ? support.appendingPathComponent("wingmirror.log")
    : port != 7317 ? environment["WINGMIRROR_LOG_FILE"].map { URL(fileURLWithPath: $0) } : nil
let logQueue = DispatchQueue(label: "app.wingmirror.log")
let logStamp: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    return formatter
}()
config.log = { line in
    FileHandle.standardError.write(Data((line + "\n").utf8))
    systemLog.notice("\(line, privacy: .public)")
    guard let logFile else { return }
    let entry = Data("\(logStamp.string(from: Date())) \(line)\n".utf8)
    logQueue.async {
        let manager = FileManager.default
        // Half a megabyte, then it starts again and the one before is kept.
        if let size = (try? manager.attributesOfItem(atPath: logFile.path))?[.size] as? Int, size > 512_000 {
            let older = logFile.appendingPathExtension("1")
            try? manager.removeItem(at: older)
            try? manager.moveItem(at: logFile, to: older)
        }
        if let handle = try? FileHandle(forWritingTo: logFile) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: entry)
        } else {
            try? manager.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? entry.write(to: logFile, options: .atomic)
        }
    }
}
if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String { config.version = version }
// Off unless the owner has switched it on in the menu, or this run is told to with WINGMIRROR_DIAGNOSTICS=1.
config.diagnostics = Diagnostics.wanted(environment)
options.diagnostics = config.diagnostics

if mode.isLive { config.rulesURL = support.appendingPathComponent("display-rules.json") }
if !mode.isSnapshot {
    // Grants are given from the menubar only: the app proves itself with a token made at launch,
    // which the panel's page, and so every widget, never sees.
    config.adminToken = UUID().uuidString + UUID().uuidString
    options.adminToken = config.adminToken
    if mode.isLive {
        config.grantsURL = support.appendingPathComponent("widget-grants.json")
        config.grantDefaults = .standard
    }
}

// Whenever there is a page, only that page and the app may answer requests or change settings.
if !headless {
    config.panelToken = UUID().uuidString + UUID().uuidString
    // A spare-port run may be given a secret of the caller's choosing, so a script can set a
    // layout or press a button there. The live port never takes one from outside.
    if port != 7317, let chosen = environment["WINGMIRROR_PANEL_TOKEN"], !chosen.isEmpty { config.panelToken = chosen }
    options.panelToken = config.panelToken
}

// One instance owns the real panel: the live one, or a spare-port run that asks for it. Snapshots
// and every other run get an in-memory stand-in, so made-up sessions never drive the backlight.
// Made here because the bus is built around it, but it does not read or write the panel until
// it is started, below, once this run is known to be the one on the port.
let edge = mode.ownsPanel ? EdgeDisplay(savedState: support.appendingPathComponent("display-state.json")) : nil

// The stand-in answers as an Edge does, unless this run is to be a Mac with none.
let standIn = StubDisplay()
if edge == nil, environment["WINGMIRROR_NO_EDGE"] == "1" {
    standIn.unavailableReason = "the Xeneon Edge is not connected"
    options.noEdge = true
}
let bus = Bus(config: config, display: edge ?? standIn)
/// AppKit and a headless dispatch loop can handle termination on different
/// executors. Wait for any shutdown already in progress before allowing exit.
/// Stop the bus first so a pending display rule cannot blank the panel again.
let shutdownWingmirror: @Sendable () -> Void = { [bus, edge, once = OSAllocatedUnfairLock(initialState: false)] in
    once.withLock { done in
        guard !done else { return }
        done = true
        bus.stop()
        edge?.shutdown()
    }
}
/// Looks for the panel straight away. Runs when the screens change.
@MainActor func probePanel() { edge?.probe() }
var signalSources: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        shutdownWingmirror()
        exit(0)
    }
    source.resume()
    signalSources.append(source)
}

do {
    let listening = try bus.start()
    print("wingmirror bus listening on 127.0.0.1:\(listening)")
    fflush(stdout)
} catch {
    // Opened as an app or at login there is no terminal to read the reason in.
    if Bundle.main.bundleURL.pathExtension == "app", !mode.isAutomated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Wingmirror could not start"
        alert.informativeText = """
        Wingmirror couldn’t open its local connection on port \(port).

        If you see the dotted w in the menu bar, use that copy. To switch versions, quit it from its menu first, then open this one. Otherwise, check whether another app is using the port.
        """
        alert.addButton(withTitle: "Quit")
        app.activate(ignoringOtherApps: true)
        alert.runModal()
    }
    fail("could not start the bus: \(error)")
}
// Only now: a second copy that failed to take the port must leave the panel to the first.
edge?.start()
ownerActions.attach(to: bus)
// The live panel gets the Mac's real figures; a spare port gets made-up ones when asked.
MainActor.assumeIsolated {
    if mode.isLive { DataProviders.start(bus: bus, demo: false) }
    else if environment["WINGMIRROR_DEMO_DATA"] == "1" { DataProviders.start(bus: bus, demo: true) }
}
// The stores' figures come from Shopify, and only while a widget that shows them is on a page.
// Automated runs may use fixtures, never a real store supplied in the shell environment.
let storeEnvironment = mode.isAutomated ? environment.filter { $0.key == "WINGMIRROR_SHOPIFY_FIXTURES" } : environment
let shopify = ShopifyService.make(port: port, snapshot: mode.isSnapshot, environment: storeEnvironment, bus: bus, counting: config.diagnostics, log: config.log)
shopify.provider.start()
if headless { dispatchMain() }
MainActor.assumeIsolated { runApp(options: options, bus: bus) }
