import XCTest
import WingmirrorBus
@testable import WingmirrorHooks

final class CursorInstallerTests: XCTestCase {
    var root: URL!
    var installer: CursorInstaller!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-cursor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("cursor"), withIntermediateDirectories: true)
        // The support directory has a space in it, like the real one.
        installer = CursorInstaller(hooksURL: root.appendingPathComponent("cursor/hooks.json"),
                                    supportDirectory: root.appendingPathComponent("Application Support/Wingmirror/hooks", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: helpers

    /// A hooks file as another tool might leave it, in the layout Cursor's reference shows
    /// (https://cursor.com/docs/hooks, read 18 Nov 2026): two-space indent, no newline at the
    /// end, an entry with a matcher, one with `failClosed` and `loop_limit`, an event
    /// Wingmirror also uses, and a top-level key that is nobody's business here.
    let someoneElses = """
    {
      "version": 1,
      "note": "kept by hand",
      "hooks": {
        "afterFileEdit": [{ "command": "./hooks/format.sh" }],
        "beforeShellExecution": [
          { "command": "./hooks/approve-network.sh", "timeout": 30, "matcher": "curl|wget|nc ", "failClosed": true }
        ],
        "stop": [{ "command": "./hooks/audit.sh", "loop_limit": 10 }],
        "postToolUse": []
      }
    }
    """

    func write(_ text: String) throws {
        try Data(text.utf8).write(to: installer.hooksURL)
    }

    func file() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.hooksURL)) as? [String: Any])
    }

    func entries(_ file: [String: Any], _ event: String) -> [[String: Any]] {
        (file["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    }

    func ours(_ file: [String: Any], _ event: String) -> [[String: Any]] {
        let commands = (CursorInstaller.events + [CursorInstaller.permission]).map { installer.command(for: $0.path) }
        return entries(file, event).filter { commands.contains($0["command"] as? String ?? "") }
    }

    func others(_ file: [String: Any], _ event: String) -> [[String: Any]] {
        let commands = (CursorInstaller.events + [CursorInstaller.permission]).map { installer.command(for: $0.path) }
        return entries(file, event).filter { !commands.contains($0["command"] as? String ?? "") }
    }

    func same(_ object: Any, _ other: Any) -> Bool {
        (object as? NSObject)?.isEqual(other) == true
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func listing(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }

    func backups() throws -> [String] {
        guard exists(installer.supportDirectory) else { return [] }
        return try listing(installer.supportDirectory).filter { $0.contains("wingmirror-backup") }
    }

    /// Exactly one entry of ours under each event this build writes, as it writes it.
    func assertOneFullSet(_ file: [String: Any], line: UInt = #line) {
        for item in installer.entries() {
            let found = ours(file, item.event)
            XCTAssertEqual(found.count, 1, item.event, line: line)
            XCTAssertTrue(found.first.map { same($0, item.entry) } ?? false, item.event, line: line)
        }
    }

    // MARK: install

    func testInstallIntoAMissingFileCreatesIt() throws {
        XCTAssertTrue(installer.cursorPresent)
        XCTAssertTrue(installer.status() == (false, false))

        XCTAssertNil(try installer.install(), "there was no file to keep a copy of")
        XCTAssertEqual(try listing(root.appendingPathComponent("cursor")), ["hooks.json"], "nothing else is written in Cursor's folder")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))
        XCTAssertTrue(installer.status() == (true, true))

        let after = try file()
        XCTAssertEqual(Set(after.keys), ["version", "hooks"])
        XCTAssertEqual(after["version"] as? Int, 1, "Cursor does not load a file without a version")
        XCTAssertEqual(Set((after["hooks"] as! [String: Any]).keys), Set(CursorInstaller.events.map(\.event)))
        for entry in CursorInstaller.events {
            let hooks = entries(after, entry.event)
            XCTAssertEqual(hooks.count, 1, entry.event)
            XCTAssertEqual(hooks.first?["command"] as? String, "/bin/sh '\(installer.scriptURL.path)' \(entry.path)")
            XCTAssertEqual(hooks.first?["timeout"] as? Int, 5)
            // No `type`, which defaults to a command; no matcher; and never `failClosed`,
            // which would turn a bus that is not running into a refusal.
            XCTAssertEqual(Set(hooks.first?.keys.map { $0 } ?? []), ["command", "timeout"], entry.event)
        }
    }

    func testOnlyEventNamesCursorKnowsAreWritten() throws {
        // Cursor refuses the whole file, everyone's hooks with it, if one event has a name it
        // does not know. These are the names accepted by both the editor (3.30.14) and its
        // command line tool (2026.01.23) on the Mac this was written on.
        let known: Set<String> = ["beforeShellExecution", "beforeMCPExecution", "afterShellExecution", "afterMCPExecution", "beforeReadFile", "afterFileEdit",
                                  "beforeTabFileRead", "afterTabFileEdit", "stop", "beforeSubmitPrompt", "afterAgentResponse", "afterAgentThought",
                                  "sessionStart", "sessionEnd", "preCompact", "subagentStart", "subagentStop", "preToolUse", "postToolUse", "postToolUseFailure"]
        installer.asksBeforeRisky = true
        _ = try installer.install()
        XCTAssertTrue(Set((try file()["hooks"] as! [String: Any]).keys).isSubset(of: known))
    }

    func testInstallBesideAnotherToolsHooksLeavesThemFirstAndUntouched() throws {
        try write(someoneElses)
        let before = try file()
        XCTAssertTrue(installer.status() == (false, false))

        let backup = try XCTUnwrap(try installer.install())
        XCTAssertEqual(String(decoding: try Data(contentsOf: backup), as: UTF8.self), someoneElses, "the copy is the file as it was")
        XCTAssertEqual(backup.deletingLastPathComponent().path, installer.supportDirectory.path)
        XCTAssertEqual(try listing(root.appendingPathComponent("cursor")), ["hooks.json"], "the copy is not kept in Cursor's folder")
        XCTAssertTrue(installer.status() == (true, true))

        let after = try file()
        assertOneFullSet(after)
        XCTAssertEqual(after["note"] as? String, "kept by hand")
        XCTAssertEqual(after["version"] as? Int, 1)
        // Every entry that was there is still there, unchanged, and ahead of ours.
        for event in ["afterFileEdit", "beforeShellExecution", "stop", "postToolUse"] {
            XCTAssertTrue(same(others(after, event), entries(before, event)), event)
        }
        XCTAssertEqual(entries(after, "stop").first?["command"] as? String, "./hooks/audit.sh")
        XCTAssertEqual(entries(after, "stop").count, 2)
        // Reporting only: the other tool's shell hook is still the only one there.
        XCTAssertEqual(entries(after, "beforeShellExecution").count, 1)
        XCTAssertTrue(ours(after, "beforeShellExecution").isEmpty)
    }

    func testInstallTwiceLeavesOneSetAndChangesNothingTheSecondTime() throws {
        try write(someoneElses)
        _ = try installer.install()
        let once = try Data(contentsOf: installer.hooksURL)
        XCTAssertNil(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), once)
        XCTAssertEqual(try backups().count, 1)
        assertOneFullSet(try file())
    }

    func testAnotherToolsMatchingScriptNameDoesNotBelongToWingmirror() throws {
        let commands = [
            "other-team-cursor-hook.sh",
            "/bin/sh '/Applications/Old Place/cursor-hook.sh' stop",
            installer.command(for: "stop") + " --audit",
            installer.command(for: "unknown")
        ]
        let original = try JSONSerialization.data(withJSONObject: ["version": 1, "hooks": ["stop": commands.map { ["command": $0] }]] as [String: Any])
        try original.write(to: installer.hooksURL)
        XCTAssertFalse(installer.status().installed)
        XCTAssertNil(try installer.uninstall())
        _ = try installer.install()
        XCTAssertTrue(installer.status().current)
        XCTAssertEqual(try entries(file(), "stop").compactMap { $0["command"] as? String }, commands + [installer.command(for: "stop")])
        XCTAssertNil(try installer.install())
        _ = try installer.uninstall()
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), original)
    }

    func testEntriesFromAnotherVersionAreOutOfDateAndAreReplaced() throws {
        // Left by another build: another time limit, an event this build does
        // not use, and one of this build's events missing.
        try write("""
        {"version": 1, "hooks": {
          "stop": [{"command": "./hooks/audit.sh"}, {"command": "\(installer.command(for: "stop"))", "timeout": 30}],
          "afterShellExecution": [{"command": "\(installer.command(for: "tool-done"))", "timeout": 30}],
          "afterFileEdit": [{"command": "./hooks/format.sh"}]
        }}
        """)
        XCTAssertTrue(installer.status() == (true, false))

        XCTAssertNotNil(try installer.install())
        XCTAssertTrue(installer.status() == (true, true))
        let after = try file()
        assertOneFullSet(after)
        XCTAssertEqual(entries(after, "stop").first?["command"] as? String, "./hooks/audit.sh")
        XCTAssertEqual(entries(after, "afterFileEdit").count, 1)
        XCTAssertEqual(entries(after, "afterShellExecution").count, 0, "nothing of ours is left under an event this build does not use")
    }

    func testASetWithOneEventMissingIsOutOfDateAndIsRepaired() throws {
        _ = try installer.install()
        var edited = try file()
        var hooks = edited["hooks"] as! [String: Any]
        hooks["postToolUse"] = nil
        edited["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: edited).write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, false))
        XCTAssertNotNil(try installer.install())
        XCTAssertTrue(installer.status() == (true, true))
        assertOneFullSet(try file())
    }

    func testTheSameFileWrittenAnotherWayIsStillCurrent() throws {
        try write(someoneElses)
        _ = try installer.install()
        // Keys in another order and no indentation: the same hooks.
        try JSONSerialization.data(withJSONObject: try file()).write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, true))
        XCTAssertNil(try installer.install())
    }

    func testEveryCommandIsValidShellAndNamesAnAllowedPath() throws {
        installer.asksBeforeRisky = true
        // A folder with a space and a single quote in its name is the hardest case for the quoting.
        for folder in ["Application Support/Wingmirror/hooks", "Owner's Mac/Application Support/hooks"] {
            installer.supportDirectory = root.appendingPathComponent(folder, isDirectory: true)
            _ = try installer.install()
            let after = try file()
            let script = try String(contentsOf: installer.scriptURL, encoding: .utf8)
            for entry in CursorInstaller.events + [CursorInstaller.permission] {
                let command = try XCTUnwrap(ours(after, entry.event).first?["command"] as? String)
                XCTAssertEqual(try shell(["-n", "-c", command]).status, 0, command)
                // What the shell makes of the words after /bin/sh: the script's path, whole, and the bus path.
                let words = try shell(["-c", "printf '%s\\n' " + command.dropFirst("/bin/sh ".count)])
                XCTAssertEqual(words.output, "\(installer.scriptURL.path)\n\(entry.path)\n", command)
                XCTAssertTrue(script.contains(" \(entry.path) |") || script.contains("| \(entry.path))"), "\(entry.path) is not a path the script accepts")
            }
        }
    }

    // MARK: the permission hook

    func testThePermissionHookIsWrittenOnlyWhenAskedFor() throws {
        try write(someoneElses)
        _ = try installer.install()
        XCTAssertTrue(ours(try file(), "beforeShellExecution").isEmpty)

        // Switched on, the file as it stands is out of date until it is written again.
        installer.asksBeforeRisky = true
        XCTAssertTrue(installer.status() == (true, false))
        _ = try installer.install()
        XCTAssertTrue(installer.status() == (true, true))
        var after = try file()
        let entry = try XCTUnwrap(ours(after, "beforeShellExecution").first)
        XCTAssertEqual(entry["timeout"] as? Int, 300, "the time a person may take to answer")
        XCTAssertTrue((entry["command"] as? String)?.hasSuffix(" permission") == true)
        XCTAssertEqual(Set(entry.keys), ["command", "timeout"], "no failClosed: with the bus not running the command is Cursor's to decide")
        // The other tool's hook on the same event is still there, and first.
        XCTAssertEqual(entries(after, "beforeShellExecution").first?["command"] as? String, "./hooks/approve-network.sh")
        XCTAssertEqual(entries(after, "beforeShellExecution").first?["failClosed"] as? Bool, true)

        // Switched off again, ours goes and theirs stays.
        installer.asksBeforeRisky = false
        XCTAssertTrue(installer.status() == (true, false))
        _ = try installer.install()
        after = try file()
        XCTAssertTrue(ours(after, "beforeShellExecution").isEmpty)
        XCTAssertEqual(entries(after, "beforeShellExecution").count, 1)
    }

    // MARK: uninstall

    func testUninstallPutsTheFileBackByteForByte() throws {
        try write(someoneElses)
        _ = try installer.install()
        // Switching the permission hook on and off again in between changes nothing about that.
        installer.asksBeforeRisky = true
        _ = try installer.install()
        installer.asksBeforeRisky = false
        _ = try installer.install()
        installer.asksBeforeRisky = true
        _ = try installer.install()
        XCTAssertNotEqual(String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self), someoneElses)

        XCTAssertNotNil(try installer.uninstall())
        XCTAssertEqual(String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self), someoneElses)
        XCTAssertTrue(installer.status() == (false, false))
        XCTAssertFalse(exists(installer.scriptURL))
        XCTAssertFalse(exists(installer.stateURL))
        XCTAssertEqual(try listing(root.appendingPathComponent("cursor")), ["hooks.json"])
    }

    func testUninstallKeepsWhatSomeoneElseAddedWhileConnected() throws {
        try write(someoneElses)
        let before = try file()
        _ = try installer.install()
        // Another tool adds a hook of its own after ours, under an event that was not there.
        var edited = try file()
        var hooks = edited["hooks"] as! [String: Any]
        hooks["sessionStart"] = (hooks["sessionStart"] as! [Any]) + [["command": "./hooks/session-init.sh"]]
        hooks["preCompact"] = [["command": "./hooks/audit.sh"]]
        edited["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: edited).write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, true), "another tool's entry does not make ours out of date")

        XCTAssertNotNil(try installer.uninstall())
        let after = try file()
        XCTAssertEqual(after["note"] as? String, "kept by hand")
        XCTAssertEqual(after["version"] as? Int, 1)
        let left = after["hooks"] as! [String: Any]
        XCTAssertEqual(Set(left.keys), ["afterFileEdit", "beforeShellExecution", "stop", "postToolUse", "sessionStart", "preCompact"])
        for event in ["afterFileEdit", "beforeShellExecution", "stop", "postToolUse"] {
            XCTAssertTrue(same(entries(after, event), entries(before, event)), event)
        }
        XCTAssertEqual(entries(after, "sessionStart").map { $0["command"] as? String }, ["./hooks/session-init.sh"])
        XCTAssertFalse(String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self).contains("cursor-hook.sh"))
    }

    func testSwitchingThePermissionHookOffLeavesNoEmptyEventBehind() throws {
        // On a file made here, and on the file as Cursor leaves it with no hooks set.
        let empty = "{\n  \"hooks\": {},\n  \"version\": 1\n}"
        for text in [nil, empty] {
            if let text { try write(text) }
            _ = try installer.install()
            installer.asksBeforeRisky = true
            _ = try installer.install()
            XCTAssertEqual(ours(try file(), "beforeShellExecution").count, 1)
            installer.asksBeforeRisky = false
            _ = try installer.install()
            XCTAssertNil((try file()["hooks"] as? [String: Any])?["beforeShellExecution"], "the event came with the entry and goes with it")
            XCTAssertTrue(installer.status() == (true, true))

            XCTAssertNotNil(try installer.uninstall())
            if let text {
                XCTAssertEqual(String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self), text)
                try FileManager.default.removeItem(at: installer.hooksURL)
            } else {
                XCTAssertFalse(exists(installer.hooksURL))
            }
        }
    }

    func testUninstallRemovesTheFileItCreated() throws {
        _ = try installer.install()
        installer.asksBeforeRisky = true
        _ = try installer.install()
        XCTAssertNotNil(try installer.uninstall())
        XCTAssertFalse(exists(installer.hooksURL), "made by the install and holding nothing else")
        XCTAssertEqual(try listing(root.appendingPathComponent("cursor")), [])
        XCTAssertNil(try installer.uninstall(), "nothing of ours is left to remove")
    }

    func testUninstallKeepsACreatedFileThatSomeoneElseHasAddedTo() throws {
        _ = try installer.install()
        var edited = try file()
        var hooks = edited["hooks"] as! [String: Any]
        hooks["afterFileEdit"] = [["command": "./hooks/format.sh"]]
        edited["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: edited).write(to: installer.hooksURL)

        _ = try installer.uninstall()
        let after = try file()
        XCTAssertEqual(after["version"] as? Int, 1, "the file is still one Cursor loads")
        XCTAssertEqual(Set((after["hooks"] as! [String: Any]).keys), ["afterFileEdit"])
    }

    func testUninstallLeavesAFileItDidNotCreateEvenWhenEmpty() throws {
        // The file as Cursor's own settings page leaves it with no hooks set.
        let empty = "{\n  \"hooks\": {},\n  \"version\": 1\n}"
        try write(empty)
        _ = try installer.install()
        XCTAssertTrue(installer.status() == (true, true))
        _ = try installer.uninstall()
        XCTAssertEqual(String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self), empty)
    }

    // MARK: refusals

    func testAMalformedFileIsRefusedAndLeftAlone() throws {
        for text in ["{\"version\": 1, \"hooks\": {", "[1, 2]", "{\"version\": 1, \"hooks\": []}", "{\"version\": 1, \"hooks\": {\"stop\": {\"command\": \"./x.sh\"}}}"] {
            try write(text)
            XCTAssertThrowsError(try installer.install(), text)
            XCTAssertEqual(String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self), text)
            XCTAssertTrue(installer.status() == (false, false))
            XCTAssertFalse(exists(installer.scriptURL), "nothing is written anywhere when the file is refused")
            XCTAssertEqual(try backups(), [])
        }
    }

    func testNoCursorNoChange() throws {
        // Cursor's folder is never made: without it there is no Cursor to connect.
        let nowhere = root.appendingPathComponent("no-cursor-here")
        installer.hooksURL = nowhere.appendingPathComponent("hooks.json")
        XCTAssertFalse(installer.cursorPresent)
        XCTAssertThrowsError(try installer.install())
        XCTAssertFalse(exists(nowhere))
        XCTAssertFalse(exists(installer.supportDirectory))
        XCTAssertNil(try installer.uninstall())
        XCTAssertFalse(exists(nowhere))
        XCTAssertTrue(installer.status() == (false, false))
    }

    func testTheFileCanBeNamedFromOutside() {
        let moved = CursorInstaller.standard(environment: ["WINGMIRROR_CURSOR_HOOKS": "/tmp/elsewhere/hooks.json"])
        XCTAssertEqual(moved.hooksURL.path, "/tmp/elsewhere/hooks.json")
        let usual = CursorInstaller.standard(environment: [:])
        XCTAssertTrue(usual.hooksURL.path.hasSuffix("/.cursor/hooks.json"))
    }

    // MARK: the script

    func testRefreshScriptReplacesAStaleScriptAndLeavesTheFileAlone() throws {
        // Nothing installed: nothing is written.
        installer.refreshScript()
        XCTAssertFalse(exists(installer.scriptURL))

        _ = try installer.install()
        let bundled = try Data(contentsOf: installer.scriptURL)
        let before = try Data(contentsOf: installer.hooksURL)
        try Data("#!/bin/sh\n# an older one\n".utf8).write(to: installer.scriptURL)
        installer.refreshScript()
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), bundled)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), before)
    }

    func testTheScriptIsQuietAndQuickAndAlwaysSucceeds() throws {
        _ = try installer.install()
        // Port 9 has nothing on it; the port is always set here so the real bus is never reached.
        // With nothing listening the permission hook prints nothing too, which is no answer:
        // Cursor then decides by its own rules.
        for path in CursorInstaller.events.map(\.path) + ["permission", "turn", "../../api/state", ""] {
            let started = Date()
            let result = try shell([installer.scriptURL.path, path], input: "{\"conversation_id\":\"c\"}", port: "9")
            XCTAssertEqual(result.status, 0, path)
            XCTAssertEqual(result.output, "", path)
            XCTAssertLessThan(Date().timeIntervalSince(started), 1.0, path)
        }
        // A port that is not a number is not put into an address.
        let result = try shell([installer.scriptURL.path, "stop"], input: "{}", port: "9@example.com")
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "")
    }

    func testAScriptThatHasGoneDoesNotRefuseATool() throws {
        // Cursor takes status 2 as a refusal. With the app removed and the entries left behind,
        // the shell cannot find the script, and what it ends with is not 2.
        _ = try installer.install()
        let command = try XCTUnwrap(ours(try file(), "preToolUse").first?["command"] as? String)
        try FileManager.default.removeItem(at: installer.scriptURL)
        let result = try shell(["-c", command], input: "{}")
        XCTAssertNotEqual(result.status, 2)
        XCTAssertNotEqual(result.status, 0)
    }

    // The bodies are in the shape Cursor's reference gives (https://cursor.com/docs/hooks, read
    // 18 Nov 2026). None was captured from a running Cursor.
    func testTheInstalledCommandsReportASessionToTheBusAndPrintNothing() async throws {
        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }

        installer.asksBeforeRisky = true
        _ = try installer.install()
        let after = try file()
        func run(_ event: String, _ input: String) throws -> String {
            let command = try XCTUnwrap(ours(after, event).first?["command"] as? String)
            let result = try shell(["-c", command], input: input, port: "\(port)")
            XCTAssertEqual(result.status, 0, event)
            return result.output
        }
        func session() async throws -> [String: Any]? {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
            return ((try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))["sessions"] as? [[String: Any]])?.first
        }
        let base = #""conversation_id":"script-1","generation_id":"g-1","model":"example-model","cursor_version":"3.30.14","workspace_roots":["/Users/example/code/sync"],"user_email":"owner@example.com","transcript_path":null"#

        XCTAssertEqual(try run("sessionStart", "{\(base),\"hook_event_name\":\"sessionStart\",\"session_id\":\"script-1\",\"is_background_agent\":false,\"composer_mode\":\"agent\"}"), "")
        var found = try await session()
        XCTAssertEqual(found?["id"] as? String, "script-1")
        XCTAssertEqual(found?["agent"] as? String, "cursor")
        XCTAssertEqual(found?["project"] as? String, "sync")
        XCTAssertEqual(found?["state"] as? String, "idle")

        XCTAssertEqual(try run("beforeSubmitPrompt", "{\(base),\"hook_event_name\":\"beforeSubmitPrompt\",\"prompt\":\"tidy the importer\",\"attachments\":[]}"), "", "printing nothing lets the prompt through")
        found = try await session()
        XCTAssertEqual(found?["state"] as? String, "running")

        // A tool about to run is a step Cursor would take an answer for: none is given.
        XCTAssertEqual(try run("preToolUse", "{\(base),\"hook_event_name\":\"preToolUse\",\"tool_name\":\"Shell\",\"tool_input\":{\"command\":\"npm test\"},\"tool_use_id\":\"t1\",\"cwd\":\"/Users/example/code/sync\"}"), "")
        found = try await session()
        XCTAssertEqual((found?["current_tool"] as? [String: Any])?["summary"] as? String, "npm test")

        // A command that does not look destructive gets no answer from the permission hook.
        XCTAssertEqual(try run("beforeShellExecution", "{\(base),\"hook_event_name\":\"beforeShellExecution\",\"command\":\"npm test\",\"cwd\":\"/Users/example/code/sync\",\"sandbox\":false}"), "")

        XCTAssertEqual(try run("sessionEnd", "{\(base),\"hook_event_name\":\"sessionEnd\",\"session_id\":\"script-1\",\"reason\":\"user_close\",\"duration_ms\":45000,\"is_background_agent\":false,\"final_status\":\"completed\"}"), "")
        found = try await session()
        XCTAssertNil(found)
    }

    func testThePermissionHookPrintsTheAnswerGivenOnThePanel() async throws {
        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }
        _ = try installer.install()
        let script = installer.scriptURL.path
        let body = #"{"conversation_id":"script-2","generation_id":"g-1","model":"example-model","hook_event_name":"beforeShellExecution","cursor_version":"3.30.14","workspace_roots":["/Users/example/code/sync"],"command":"git push --force","cwd":"/Users/example/code/sync","sandbox":false}"#

        func state() async throws -> [String: Any] {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let held = Task.detached { try self.shell([script, "permission"], input: body, port: "\(port)") }
        var action: [String: Any]?
        for _ in 0..<200 where action == nil {
            action = (try await state()["pending"] as? [[String: Any]])?.first
            if action == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        let id = try XCTUnwrap(action?["id"] as? String)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/actions/\(id)")!)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"behavior":"deny"}"#.utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await URLSession.shared.data(for: request)

        let result = try await held.value
        XCTAssertEqual(result.status, 0, "never the status Cursor takes as a refusal: the answer is in what is printed")
        let answer = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
        XCTAssertEqual(answer["permission"] as? String, "deny")
        XCTAssertNotNil(answer["user_message"] as? String)
        XCTAssertNotNil(answer["agent_message"] as? String)
    }

    func shell(_ arguments: [String], input: String = "", port: String = "9") throws -> (output: String, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["WINGMIRROR_PORT"] = port
        process.environment = environment
        let output = Pipe()
        let standardInput = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = standardInput
        try process.run()
        standardInput.fileHandleForWriting.write(Data(input.utf8))
        try standardInput.fileHandleForWriting.close()
        process.waitUntilExit()
        return (String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), process.terminationStatus)
    }
}
