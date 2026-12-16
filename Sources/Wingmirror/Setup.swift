import AppKit
import SwiftUI
import WingmirrorBus

/// What the setup window shows. The app fills it in and refreshes it once a second while the
/// window is open, so a permission allowed in System Settings shows up without a click.
final class SetupModel: ObservableObject {
    enum Step { case done, toDo, note }

    /// The Edge's size when it is plugged in, nil when there is none.
    @Published var edge: String?
    /// Where the panel is. Nil is the Edge when there is one and otherwise a window, as Automatic has it.
    @Published var place: PanelRow.Place?
    /// Whether the Edge's own controls, its brightness and blanking, are answering. Nil until
    /// the bus has been asked.
    @Published var displayAnswering: Bool?
    /// A file on disk is evidence of installation. An event arriving is a separate signal.
    @Published var latestEvents: [String: Date] = [:]
    @Published var claudeConnected = false
    @Published var claudeDetail = ""
    @Published var codexPresent = false
    @Published var codexConnected = false
    @Published var copilotPresent = false
    @Published var copilotConnected = false
    /// Ask on the Panel Before Risky Commands is ticked for Copilot in the menu.
    @Published var copilotAsks = false
    @Published var cursorPresent = false
    @Published var cursorConnected = false
    /// The same, for Cursor.
    @Published var cursorAsks = false
    @Published var grokPresent = false
    @Published var grokConnected = false
    /// Input Monitoring has been allowed for this app.
    @Published var touchAllowed = false
    /// The touch controller is actually in the app's hands.
    @Published var touchWorking = false
    @Published var touchPause: TouchRow.Pause?
    @Published var loginAvailable = false
    @Published var loginOn = false
    /// The most height the steps may take before they scroll, from the screen the window is on.
    @Published var stepsLimit = CGFloat.infinity
    /// The last thing that went wrong, shown under the steps until the next action.
    @Published var problem: String?
    /// How the test question stands.
    @Published var trial = SetupTrial.State.notTried

    var connectClaude: () -> Void = {}
    var connectCodex: () -> Void = {}
    var connectCopilot: () -> Void = {}
    var connectCursor: () -> Void = {}
    var connectGrok: () -> Void = {}
    var allowTouch: () -> Void = {}
    var showDemo: () -> Void = {}
    var tryIt: () -> Void = {}
    var reopen: () -> Void = {}
    var toggleLogin: () -> Void = {}
    var finish: () -> Void = {}
}

enum SetupAgentRow {
    static let grokChanges = "Adds a status hook file and a helper to ~/.grok/hooks. The terminal reports session ID, workspace and progress to this Mac. Approvals stay in Grok Build."
    static let grokRestart = "Start a new Grok Build terminal session and check /hooks."
    static let codexChanges = "Adds hooks to ~/.codex/hooks.json and updates notify in ~/.codex/config.toml if present. Existing files are backed up first."
    static let codexTrust = "Review and trust the hooks in Codex under Settings → Hooks or run /hooks in the terminal."

    static func status(installed: Bool, lastEvent: Date?, instructions: String, waiting: String = "", detail: String = "") -> (step: SetupModel.Step, text: String) {
        guard installed else { return (.toDo, instructions) }
        let extra = detail.isEmpty ? "" : " " + detail
        guard let lastEvent else {
            return (.note, "Installed. Waiting for the first event since launch." + (waiting.isEmpty ? "" : " " + waiting) + extra)
        }
        return (.done, "Installed. Last event \(lastEvent.formatted(date: .abbreviated, time: .shortened))." + extra)
    }
}

/// What the setup window's first row says: where the panel is, whether the Edge's own controls
/// are answering, and where the panel is arranged from.
enum PanelRow {
    /// Where the panel is, when that is not simply the Edge if there is one and a window if not.
    enum Place: Equatable {
        case edge
        /// In a window: because the owner chose one under Panel On, or only as things stand.
        case window(chosen: Bool)
        /// Over the whole of a display that is not the Edge, by name.
        case display(String)
    }

    static let needsEdge = "Touch, brightness, blanking and sleep need a Xeneon Edge."
    private static let arrange = "To arrange the panel, click Edit at the end of its bar."

    static func detail(edge: String?, displayAnswering: Bool?, place: Place? = nil) -> String {
        switch place ?? (edge == nil ? .window(chosen: false) : .edge) {
        case .display(let name):
            return "The panel is full screen on \(name), worked with the mouse. \(needsEdge)"
                + (edge == nil ? "" : " A Xeneon Edge is connected too: Automatic under Panel ▸ Panel On in the menu puts the panel on it.") + " \(arrange)"
        case .window(chosen: true):
            return "The panel is in a window, as chosen under Panel ▸ Panel On in the menu. It can be dragged to any display and resized, and is worked with the mouse. \(needsEdge) \(arrange)"
        case .window(chosen: false):
            if edge != nil {
                return "A Xeneon Edge is connected, but this copy of Wingmirror was started to keep the panel in a window, where it is worked with the mouse. \(arrange)"
            }
            return "No Xeneon Edge is plugged in, so the panel is in a window for now, worked with the mouse. It moves to the Edge by itself when you connect one over USB-C, and Panel ▸ Panel On in the menu puts it full screen on any display. \(needsEdge) To arrange it, click Edit at the end of its bar."
        case .edge:
            break
        }
        guard let edge else { return "No Xeneon Edge is plugged in. \(arrange)" }
        let found: String
        switch displayAnswering {
        case true?: found = "Xeneon Edge found (\(edge)), and its brightness and blanking are answering."
        case false?: found = "Xeneon Edge found (\(edge)), but its brightness and blanking are not answering; the panel works without them."
        case nil: found = "Xeneon Edge found (\(edge)). The panel is on it now."
        }
        return found + " To arrange the panel, tap Edit at the end of its bar."
    }
}

/// What the setup window's Touch row says, and whether it is something to do. Touch is the
/// Edge's: with no Edge there is nothing to allow, and the row says so and asks for nothing.
enum TouchRow {
    enum Button: Equatable { case allow, reopen }

    enum Pause: String {
        case otherDisplay = "Touch works when the panel is on the Edge. Choose Panel ▸ Panel On ▸ Automatic to move it there."
        case windowOnly = "This copy is running in a window. Open Wingmirror normally to use touch on the Edge."
        case hidden = "Touch is paused while the panel is hidden. Choose Panel ▸ Show Panel to bring it back."
        case disabled = "Touch is turned off. Choose Panel ▸ Turn Touch On to use the Edge touchscreen."
        case waiting = "Waiting for the Edge’s touch controller. Check the USB connection."
    }

    static func pause(place: PanelRow.Place?, windowOnly: Bool, visible: Bool, enabled: Bool, waiting: Bool) -> Pause? {
        if windowOnly { return .windowOnly }
        if place != .edge { return .otherDisplay }
        if !visible { return .hidden }
        if !enabled { return .disabled }
        return waiting ? .waiting : nil
    }

    static func row(working: Bool, allowed: Bool, edgeAttached: Bool, pause: Pause? = nil) -> (step: SetupModel.Step, detail: String, button: Button?) {
        if working { return (.done, "On. A tap on the Edge goes to the panel and nowhere else.", nil) }
        if !edgeAttached {
            return (.note, "Touch needs a Xeneon Edge. Without one the panel is worked with the mouse, and there is nothing to allow." + (allowed ? " Input Monitoring is already allowed, for when one is connected." : ""), nil)
        }
        if let pause, pause != .waiting || allowed { return (.note, pause.rawValue, nil) }
        if allowed { return (.toDo, "Input Monitoring is allowed. Reopen Wingmirror to apply a new permission. If touch still doesn’t work, check the USB connection.", .reopen) }
        return (.toDo, "macOS asks for Input Monitoring before an app may read a touchscreen. Without it the Edge moves the Mac's pointer instead. Allow Wingmirror in the list that opens, then come back here.", .allow)
    }
}

/// Where Copilot's and Cursor's requests are answered. As connected they are answered in the
/// agent itself; with Ask on the Panel Before Risky Commands ticked in the menu, a command that
/// looks destructive comes to the panel first. The setup window and the questions the menu asks
/// before connecting say it in these words, so they cannot disagree.
enum RiskyAsking {
    static let menuLine = "Ask on the Panel Before Risky Commands"

    static func copilot(asks: Bool) -> String {
        asks ? "A command that looks risky waits for Approve or Deny on the panel; everything else is answered in Copilot. Untick \(menuLine) under GitHub Copilot in the menu to change that."
             : "What they ask for is answered in Copilot, unless you tick \(menuLine) under GitHub Copilot in the menu."
    }

    /// Cursor acts on a refusal and takes an approval as no answer, so Approve there is advice.
    static func cursor(asks: Bool) -> String {
        asks ? "A shell command that looks risky comes to the panel first, where Deny refuses it and Approve leaves it to Cursor's own settings; everything else is answered in Cursor. Untick \(menuLine) under Cursor in the menu to change that."
             : "What they ask for is answered in Cursor, unless you tick \(menuLine) under Cursor in the menu."
    }
}

/// The test the setup window can run: one made-up question sent to the panel the way any agent
/// sends one, which proves the panel shows a request and that a tap on it comes back. It is a
/// question and not a request to approve, so neither answer permits anything.
enum SetupTrial {
    enum State: Equatable {
        case notTried
        case waiting
        /// The answer that was tapped.
        case answered(String)
        /// Nobody tapped before its time was up.
        case lapsed
        /// It could not be asked, and why.
        case failed(String)
    }

    /// The name the question is asked under and the session it is asked for. Nothing else uses
    /// either, so whatever counts requests can tell the test from an agent's and leave it out.
    static let agent = Bus.setupAgent
    static let session = "wingmirror-setup-test"
    /// How long the question stays on the panel if nobody answers it.
    static let holdSeconds = 60
    static let question = "This is a test from Wingmirror's setup window. Can you see it on the panel?"
    static let choices = ["Yes", "No"]
    /// What the question's card is headed with. A card is named for the last part of the folder
    /// its session works in, and the test has no folder, so it gives one that is only a name:
    /// without it the card would be headed with the session's id, cut in the middle.
    static let name = "Setup test"

    /// What is posted to the bus to ask it.
    static var ask: [String: Any] { ["session_id": session, "cwd": "/" + name, "question": question, "choices": choices, "hold_seconds": holdSeconds] }
    /// What is posted afterwards, so the test leaves no card behind and takes its question with it.
    static var end: [String: Any] { ["session_id": session, "ended": true] }

    /// What the bus's answer to the question means. The status is nil when it did not answer at all.
    static func outcome(status: Int?, reply: [String: Any]?) -> State {
        switch status {
        case 200:
            // An empty answer is the bus saying that nobody decided.
            return (reply?["choice"] as? String).map { .answered($0) } ?? .lapsed
        case 409:
            return .failed("A test question is already on the panel. Answer it there, or wait a minute for it to go, then send another.")
        case nil:
            return .failed("The test question was not sent: Wingmirror's bus did not answer.")
        case let other?:
            return .failed("The test question was not sent: the bus answered \(other)\((reply?["error"] as? String).map { " (\($0))" } ?? "").")
        }
    }

    /// The row as it reads for each state: whether its circle is filled, what it says, and the
    /// word on its button, if it has one.
    static func row(_ state: State) -> (step: SetupModel.Step, detail: String, button: String?) {
        switch state {
        case .notTried:
            return (.toDo, "Sends one made-up question to the panel, marked as a test. Neither answer to it approves or changes anything.", "Send Test")
        case .waiting:
            return (.toDo, "Waiting for a tap on the panel… The test question is on the Agents widget, and goes after a minute or when this window closes.", nil)
        case .answered(let choice):
            return (.done, "Answered on the panel: “\(choice)”. The question got there and the tap came back.", "Send Again")
        case .lapsed:
            return (.note, "Nobody tapped within a minute, so the test question has gone. If it never showed, check that the Agents widget is on a page of the panel.", "Send Again")
        case .failed(let reason):
            return (.note, reason, "Send Again")
        }
    }
}

/// The same W and block as the menu bar, scaled to the setup heading.
struct WingMark: View {
    var body: some View {
        Canvas { context, size in
            typealias Mark = AppDelegate.MenuBarMark
            let scale = size.width / Mark.width
            context.translateBy(x: 0, y: (size.height - Mark.side * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            for (row, columns) in Mark.letter.enumerated() {
                for column in columns {
                    let dot = CGRect(x: CGFloat(column) * Mark.pitch, y: Mark.top + CGFloat(row) * Mark.pitch,
                                     width: Mark.dot, height: Mark.dot)
                    context.fill(Path(dot), with: .color(Setup.fg))
                }
            }
            context.fill(Path(Mark.block), with: .color(Setup.accent))
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The panel's own colours, so the window on the Mac looks like the panel it sets up.
enum Setup {
    static let bg = Color(red: 0x0B / 255, green: 0x0C / 255, blue: 0x0E / 255)
    static let surface = Color(red: 0x15 / 255, green: 0x17 / 255, blue: 0x1B / 255)
    static let line = Color(red: 0x26 / 255, green: 0x2A / 255, blue: 0x30 / 255)
    static let mark = Color(red: 0x4A / 255, green: 0x4F / 255, blue: 0x57 / 255)
    static let dim = Color(red: 0x90 / 255, green: 0x97 / 255, blue: 0xA2 / 255)
    static let muted = Color(red: 0xB6 / 255, green: 0xBB / 255, blue: 0xC4 / 255)
    static let fg = Color(red: 0xF4 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
    static let accent = Color(red: 0xFF / 255, green: 0xB0 / 255, blue: 0x20 / 255)
    /// The window's width, and the height it opens at before the steps have been measured;
    /// from then on it is as tall as the steps it shows.
    static let size = CGSize(width: 620, height: 520)
    /// The mark and the step circles share one column, so the title and the steps line up.
    static let lead: CGFloat = 36
    static let gap: CGFloat = 14
    /// Room in the right margin for the scroller, when the steps are too tall for the screen.
    static let scroller: CGFloat = 20
    /// What the window has besides its steps: the title, the line and button at the foot, a
    /// reason when a step failed, and the space round them.
    static let surround: CGFloat = 250

    /// How tall the steps may be on a screen with this much room.
    static func stepsLimit(screenHeight: CGFloat) -> CGFloat { max(240, screenHeight - surround) }
}

/// One hit area and interaction treatment for the two native setup windows.
struct SetupButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let outline = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let active = hovered && enabled
        let fill = primary ? Setup.accent : Setup.surface
        let border = active || contrast == .increased ? Setup.muted : Setup.mark
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(primary ? Setup.bg : Setup.fg)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 14)
            .frame(minWidth: 96, minHeight: 32)
            .background(fill, in: outline)
            .overlay(outline.fill(.white.opacity(active ? 0.09 : 0)))
            .overlay(outline.strokeBorder(primary ? .clear : border, lineWidth: 1))
            .overlay(outline.fill(.black.opacity(configuration.isPressed ? 0.18 : 0)))
            .contentShape(outline)
            .opacity(enabled ? 1 : 0.53)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: active)
            .onHover { hovered = $0 }
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    @State private var moreBelow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Setup.gap) {
                WingMark().frame(width: Setup.lead, height: Setup.lead).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Wingmirror").font(.system(size: 24, weight: .semibold)).tracking(-0.5).foregroundStyle(Setup.fg).accessibilityAddTraits(.isHeader)
                    Text("Choose what to connect to your panel.").font(.system(size: 13)).foregroundStyle(Setup.muted)
                }
                Spacer(minLength: Setup.gap)
                Button(action: model.showDemo) {
                    Label("Demo", systemImage: "play.fill")
                }
                .buttonStyle(SetupButtonStyle())
                .help("Show the panel with sample data for photos and videos. Choose Exit Demo in the menu bar to return.")
            }
            .padding(.bottom, 24)

            // The steps are as tall as they need to be, up to what the screen has room for;
            // past that they scroll, so Done is never off the bottom of a small screen. The
            // hidden copy gives the height, and the copy that shows is laid over it. The
            // scroller, when there is one, sits in the margin beside the buttons.
            steps.hidden().accessibilityHidden(true)
                .frame(maxHeight: model.stepsLimit, alignment: .top)
                .clipped()
                .overlay(alignment: .top) {
                    ScrollView(.vertical) {
                        steps.padding(.trailing, Setup.scroller)
                            .onGeometryChange(for: Bool.self) { [limit = model.stepsLimit] geometry in
                                geometry.frame(in: .scrollView).maxY > limit + 1
                            } action: { moreBelow = $0 }
                    }
                    .padding(.trailing, -Setup.scroller)
                }

            if let problem = model.problem {
                Text(problem).font(.system(size: 13)).foregroundStyle(Setup.accent).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Setup.lead + Setup.gap).padding(.top, 16)
            }
            HStack {
                if moreBelow {
                    Label("Scroll down for more steps", systemImage: "chevron.down")
                        .font(.system(size: 13)).foregroundStyle(Setup.muted)
                } else {
                    Text("Reopen Setup from the Wingmirror menu.").font(.system(size: 13)).foregroundStyle(Setup.dim)
                }
                Spacer(minLength: Setup.gap)
                Button("Done", action: model.finish)
                    .buttonStyle(SetupButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, 24)
        .padding(.top, 35)
        .padding(.bottom, 22)
        // As wide as ever and as tall as the steps on show, so there is no empty stretch
        // under them when few apply.
        .frame(width: Setup.size.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Setup.bg)
    }

    private func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.vertical, 15)
            .padding(.horizontal, 14)
            .background(Setup.surface.opacity(0.7), in: shape)
            .overlay(shape.strokeBorder(Setup.line, lineWidth: 1))
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            group {
                row((model.place ?? (model.edge == nil ? .window(chosen: false) : .edge)) == .edge ? .done : .note, "The panel",
                    PanelRow.detail(edge: model.edge, displayAnswering: model.displayAnswering, place: model.place))
            }
            group {
                agent("claude", "Claude Code", installed: model.claudeConnected, connect: model.connectClaude,
                      instructions: "Adds a status line and hooks to ~/.claude/settings.json. The file is backed up first, your own hooks keep working, and Disconnect in the menu puts everything back.\(model.claudeDetail)")
                if model.codexPresent {
                    divider
                    agent("codex", "Codex", installed: model.codexConnected, connect: model.connectCodex,
                          instructions: SetupAgentRow.codexChanges + " " + SetupAgentRow.codexTrust, waiting: SetupAgentRow.codexTrust)
                }
                if model.copilotPresent {
                    divider
                    agent("copilot", "GitHub Copilot", installed: model.copilotConnected, connect: model.connectCopilot,
                          instructions: "Writes one file of its own, ~/.copilot/hooks/wingmirror.json, and changes nothing else. Disconnect in the menu deletes it.",
                          detail: RiskyAsking.copilot(asks: model.copilotAsks))
                }
                if model.cursorPresent {
                    divider
                    agent("cursor", "Cursor", installed: model.cursorConnected, connect: model.connectCursor,
                          instructions: "Adds hooks to ~/.cursor/hooks.json beside any already there, with a copy of the file kept first. Disconnect in the menu takes them out again.",
                          detail: RiskyAsking.cursor(asks: model.cursorAsks))
                }
                if model.grokPresent {
                    divider
                    agent("grok-build", "Grok Build (preview)", installed: model.grokConnected, connect: model.connectGrok,
                          instructions: SetupAgentRow.grokChanges, waiting: SetupAgentRow.grokRestart,
                          detail: "Terminal sessions only. Approvals stay in Grok Build.")
                }
            }
            group {
                touchRow
                divider
                trialRow
                if model.loginAvailable {
                    divider
                    row(model.loginOn ? .done : .toDo, "Open at login",
                        model.loginOn ? "Wingmirror opens when you log in." : "So the panel is there whenever the Mac is.",
                        (model.loginOn ? "Turn Off" : "Turn On", model.toggleLogin))
                }
            }
        }
    }

    private func agent(_ name: String, _ title: String, installed: Bool, connect: @escaping () -> Void,
                       instructions: String, waiting: String = "", detail: String = "") -> some View {
        let state = SetupAgentRow.status(installed: installed, lastEvent: model.latestEvents[name],
                                         instructions: instructions, waiting: waiting, detail: detail)
        return row(state.step, title, state.text, installed ? nil : ("Connect", connect))
    }

    private var touchRow: some View {
        let shown = TouchRow.row(working: model.touchWorking, allowed: model.touchAllowed, edgeAttached: model.edge != nil, pause: model.touchPause)
        let button: (String, () -> Void)? = shown.button.map { $0 == .allow ? ("Allow…", model.allowTouch) : ("Reopen Wingmirror", model.reopen) }
        return row(shown.step, "Touch", shown.detail, button)
    }

    private var trialRow: some View {
        let shown = SetupTrial.row(model.trial)
        return row(shown.step, "Try it", shown.detail, shown.button.map { ($0, model.tryIt) })
    }

    private var divider: some View { Rectangle().fill(Setup.line).frame(height: 1).padding(.leading, Setup.lead + Setup.gap).padding(.vertical, 14) }

    private func row(_ step: SetupModel.Step, _ title: String, _ detail: String, _ action: (String, () -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: Setup.gap) {
            ZStack {
                switch step {
                case .done:
                    Circle().fill(Setup.accent)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Setup.bg)
                case .toDo:
                    Circle().strokeBorder(Setup.dim, lineWidth: 1.5)
                case .note:
                    Image(systemName: "info.circle").font(.system(size: 19, weight: .medium)).foregroundStyle(Setup.muted)
                }
            }
            .frame(width: 21, height: 21)
            .frame(width: Setup.lead)
            .accessibilityHidden(true)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: step)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Setup.fg)
                    .accessibilityValue(step == .done ? "Complete" : step == .toDo ? "Not set up" : "Information")
                Text(detail).font(.system(size: 13)).foregroundStyle(Setup.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            // One measure beside a button, however wide the button is.
            .frame(maxWidth: action == nil ? .infinity : 340, alignment: .leading)
            Spacer(minLength: Setup.gap)
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(SetupButtonStyle())
                    .accessibilityLabel("\(action.0) · \(title)")
            }
        }
    }
}

/// Asks GitHub for the latest public release without sending session data.
enum UpdateCheck {
    private static let repository = "ecomlabsio/wingmirror-mac"
    static let latest = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let notes = URL(string: "https://wingmirror.app/#release")!

    struct Release: Sendable { let version: String; let page: URL }

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let html_url: String
        let draft: Bool
        let prerelease: Bool
    }

    /// Only stable numeric tags, optionally prefixed with v. Never compare a beta as a final release.
    private static func parts(_ text: String) -> [Int]? {
        let digits = text.dropFirst(text.hasPrefix("v") || text.hasPrefix("V") ? 1 : 0)
        let fields = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count <= 3 else { return nil }
        var numbers: [Int] = []
        for field in fields {
            guard let value = Int(field), String(value) == field, value >= 0 else { return nil }
            numbers.append(value)
        }
        return numbers
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard var next = parts(candidate), var installed = parts(current) else { return false }
        while next.count < 3 { next.append(0) }
        while installed.count < 3 { installed.append(0) }
        return installed.lexicographicallyPrecedes(next)
    }

    /// Construct the only page the app may open, matching the exact repository and tag.
    static func release(from data: Data) -> Release? {
        guard let item = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              !item.draft, !item.prerelease, let numbers = parts(item.tag_name),
              let page = URL(string: "https://github.com/\(repository)/releases/tag/\(item.tag_name)"),
              page.absoluteString == item.html_url else { return nil }
        return Release(version: numbers.map(String.init).joined(separator: "."), page: page)
    }

    /// Calls back on the main queue with the latest release, or nil if it could not be read.
    static func fetch(_ done: @escaping @MainActor @Sendable (Release?) -> Void) {
        var request = URLRequest(url: latest)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        OwnRequests.session.dataTask(with: request) { data, response, error in
            let valid = error == nil && response?.url == latest && (response as? HTTPURLResponse)?.statusCode == 200
            let result = valid ? data.flatMap { release(from: $0) } : nil
            DispatchQueue.main.async { done(result) }
        }.resume()
    }
}
