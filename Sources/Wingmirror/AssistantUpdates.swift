import AppKit
import SwiftUI
import WingmirrorHooks

/// Only these identifiers are persisted. No script, command or URL comes from defaults.
enum AssistantShortcut: String, CaseIterable {
    case chatgpt, grokBot, duet
    static let key = "assistantGridShortcuts"

    static func selected(for options: AppOptions, defaults: UserDefaults = .standard) -> Set<Self> {
        guard options.canManageConnections else { return [] }
        return Set((defaults.stringArray(forKey: key) ?? []).compactMap(Self.init(rawValue:)))
    }

    var title: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .grokBot: return "Grok Bot"
        case .duet: return "Claude Duet"
        }
    }

    var guidance: String {
        switch self {
        case .chatgpt: return "In ChatGPT, open your dot’s profile → Computers. Review Allow access before connecting this Mac. Try this in a new local task."
        case .grokBot: return "Ask Grok Bot to run one command on this Mac. Review it before allowing it. Cloud tasks can’t reach this panel."
        case .duet: return "If Duet is available, ask it to pass this command to a local Claude Code session. Review the command in that session."
        }
    }

    var example: String {
        if self == .chatgpt { return "Use wingmirror-progress on my Mac to send a Dot update called check-42 at 50%." }
        let source = self == .duet ? "duet" : "grok-bot"
        return "/bin/sh \"$HOME/.agents/skills/wingmirror-progress/scripts/progress.sh\" \(source) check-42 working 50"
    }

    func destination(isApp: (String) -> Bool) -> String? {
        let paths = ["/Applications/\(title).app", "~/Applications/\(title).app"]
        if let local = paths.first(where: isApp) { return local }
        return self == .duet ? "https://claude.ai/duet" : nil
    }

    var action: OwnerActions.Action? {
        guard let target = destination(isApp: { Bundle(path: ($0 as NSString).expandingTildeInPath)?.executableURL != nil }) else { return nil }
        return .init(id: "wm-open-" + rawValue.lowercased(), label: title, icon: target.hasPrefix("https://") ? "globe" : "play",
                     accent: false, confirm: false, kind: .open, value: target, limit: OwnerActions.usualLimit)
    }
}

/// Test the same helper a local task would run, always from the app's own resources.
enum AssistantSample {
    static func send(port: UInt16) -> Bool {
        guard let bundled = AssistantProgressSkill().bundled else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [bundled.appendingPathComponent("scripts/progress.sh").path, "dot", "panel-test", "sample"]
        process.environment = ["WINGMIRROR_PORT": String(port), "PATH": "/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

struct AssistantUpdatesView: View {
    static let width: CGFloat = 624
    static func height(for available: CGFloat) -> CGFloat { min(654, max(320, available - 40)) }
    let skill: AssistantProgressSkill
    let screenHeight: CGFloat
    let save: (Set<AssistantShortcut>) -> Void
    let done: () -> Void
    @State private var selected: Set<AssistantShortcut>
    @State private var state: AssistantProgressSkill.State
    @State private var testing = false
    @State private var message = ""
    @State private var problem = ""
    @State private var example: AssistantShortcut = .chatgpt

    init(skill: AssistantProgressSkill, screenHeight: CGFloat, choices: Set<AssistantShortcut>,
         save: @escaping (Set<AssistantShortcut>) -> Void, done: @escaping () -> Void) {
        self.skill = skill
        self.screenHeight = screenHeight
        self.save = save
        self.done = done
        _selected = State(initialValue: choices)
        _state = State(initialValue: skill.state())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: Setup.gap) {
                Image(systemName: "text.bubble").font(.system(size: 29)).foregroundStyle(Setup.accent).accessibilityHidden(true)
                Text("Assistant updates").font(.system(size: 24, weight: .semibold)).tracking(-0.5).foregroundStyle(Setup.fg).accessibilityAddTraits(.isHeader)
                Text("PREVIEW").font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(Setup.accent)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(Setup.accent.opacity(0.1), in: Capsule())
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    section("Local progress updates") {
                        Text("Add Messages to your panel. ChatGPT Dot or another local task can send short updates on request. They expire in 5–10 minutes. Approvals stay in the original app.")
                        if state == .available {
                            Text("Install in ~/.agents/skills/wingmirror-progress. Other local tools can discover this skill. It grants no computer access.").textSelection(.enabled)
                        }
                        HStack {
                            Button(testing ? "Sending…" : "Send Sample") { test() }
                                .buttonStyle(SetupButtonStyle()).disabled(testing)
                                .help("Send a sample from Wingmirror to Messages for 30 seconds. No account needed.")
                            if state != .unavailable {
                                Button("Show Files") { reveal() }.buttonStyle(SetupButtonStyle())
                            }
                            Spacer()
                            switch state {
                            case .available:
                                Button("Install Local Skill") { changeSkill() }.buttonStyle(SetupButtonStyle(primary: true))
                            case .installed:
                                Button("Remove Skill…") { changeSkill() }.buttonStyle(SetupButtonStyle())
                            case .conflict, .unavailable:
                                Text(state == .conflict ? "Existing folder left in place" : "Missing app resources").foregroundStyle(Setup.accent)
                            }
                        }
                        Text(message.isEmpty ? "Send Sample tests the panel for 30 seconds. No assistant account needed." : message).font(.caption)
                        if !problem.isEmpty { Text(problem).foregroundStyle(Setup.accent) }
                    }
                    section(state == .installed ? "Try the installed skill" : "How to send an update") {
                        Picker("Assistant", selection: $example) {
                            ForEach(AssistantShortcut.allCases, id: \.self) { item in
                                Text(item == .chatgpt ? "ChatGPT Dot" : item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        Text(example.guidance)
                        Text(example.example).foregroundStyle(Setup.fg).textSelection(.enabled)
                    }
                    section("Action Grid shortcuts") {
                        Text("Add Action Grid to see these buttons. They open the app or website. They don’t monitor sessions or submit prompts.")
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(AssistantShortcut.allCases, id: \.self) { item in
                                let target = item.action?.value
                                Toggle(isOn: Binding(get: { selected.contains(item) }, set: { enabled in
                                    if enabled { selected.insert(item) } else { selected.remove(item) }
                                    save(selected)
                                })) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).foregroundStyle(Setup.fg)
                                        Text(target == nil ? "App unavailable" : target == "https://claude.ai/duet" ? "Web app" : "Mac app")
                                            .font(.caption).foregroundStyle(Setup.muted)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .toggleStyle(.switch).controlSize(.small).disabled(target == nil && !selected.contains(item))
                            }
                        }
                        Text("Your actions.json buttons take priority. The grid holds up to 48 buttons.").font(.caption)
                    }
                }
                .padding(.trailing, Setup.scroller)
            }.padding(.trailing, -Setup.scroller)
            HStack {
                Text("Updates stay on this Mac. No cloud relay.").font(.caption)
                Spacer()
                Button("Done", action: done).buttonStyle(SetupButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 20)
        .frame(width: Self.width, height: Self.height(for: screenHeight), alignment: .topLeading)
        .font(.system(size: 13)).foregroundStyle(Setup.muted).background(Setup.bg).tint(Setup.accent)
    }

    private func section<Content: View>(_ heading: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).foregroundStyle(Setup.fg).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(Setup.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func reveal() {
        if let folder = state == .available ? skill.bundled : skill.destination {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    private func changeSkill() {
        do {
            if state == .installed {
                let alert = NSAlert()
                alert.messageText = "Move the Wingmirror skill to the Trash?"
                alert.informativeText = "This removes ~/.agents/skills/wingmirror-progress. To revoke Dot’s computer access, use its profile in ChatGPT."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Move to Trash")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                try skill.remove()
            } else {
                try skill.install()
            }
            problem = ""
        } catch { problem = error.localizedDescription }
        state = skill.state()
    }

    private func test() {
        testing = true
        Task { @MainActor in
            let received = await Task.detached { AssistantSample.send(port: RunMode.livePort) }.value
            testing = false
            message = received ? "Sample sent. Open Messages within 30 seconds. This tests Wingmirror only." : "Couldn’t send the sample. Check Wingmirror is running."
        }
    }
}
