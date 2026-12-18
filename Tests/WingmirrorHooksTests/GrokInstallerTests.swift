import XCTest
import WingmirrorBus
@testable import WingmirrorHooks

final class GrokInstallerTests: XCTestCase {
    private var root: URL!
    private var installer: GrokInstaller!
    private var folder: URL { installer.hooksURL.deletingLastPathComponent() }

    override func setUpWithError() throws {
        // Exercise shell quoting of an installation path, including a single quote.
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Wingmirror's tests \(UUID().uuidString)")
        let home = root.appendingPathComponent(".grok")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        installer = GrokInstaller(hooksURL: home.appendingPathComponent("hooks/wingmirror.json"))
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func commands() throws -> [String: String] {
        let data = try Data(contentsOf: installer.hooksURL)
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let events = try XCTUnwrap(file["hooks"] as? [String: [[String: Any]]])
        XCTAssertEqual(events["Notification"]?.first?["matcher"] as? String, "idle_prompt")
        return try events.mapValues { groups in
            XCTAssertEqual(groups.count, 1)
            let hooks = try XCTUnwrap(groups.first?["hooks"] as? [[String: Any]])
            XCTAssertEqual(hooks.count, 1)
            let hook = try XCTUnwrap(hooks.first)
            XCTAssertEqual(Set(hook.keys), ["command", "type", "timeout"])
            XCTAssertEqual(hook["type"] as? String, "command")
            XCTAssertEqual(hook["timeout"] as? Int, 2)
            return try XCTUnwrap(hook["command"] as? String)
        }
    }

    func testInstallIsOptInIdempotentAndReversible() throws {
        let files = FileManager.default
        let missing = GrokInstaller(hooksURL: root.appendingPathComponent("missing/hooks/wingmirror.json"))
        XCTAssertThrowsError(try missing.install())
        XCTAssertFalse(files.fileExists(atPath: folder.path))
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let personal = folder.appendingPathComponent("my-hooks.json")
        let bytes = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"my-tool"}]}]}}"#.utf8)
        try bytes.write(to: personal)
        XCTAssertFalse(installer.status().current)
        XCTAssertTrue(try installer.install())
        XCTAssertTrue(installer.status().current)
        XCTAssertFalse(try installer.install())
        let events = try commands()
        XCTAssertEqual(Set(events.keys), ["SessionStart", "SessionEnd", "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure", "StopCancelled", "Notification"])
        XCTAssertEqual(Set(events.values).count, 1)
        try files.removeItem(at: installer.scriptURL)
        XCTAssertFalse(installer.status().current)
        XCTAssertTrue(try installer.install())
        XCTAssertTrue(installer.status().current)
        XCTAssertTrue(try installer.uninstall())
        XCTAssertFalse(try installer.uninstall())
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["my-hooks.json"])
        XCTAssertEqual(try Data(contentsOf: personal), bytes)
    }

    func testEditedFilesAndLinksAreNeverOverwritten() throws {
        let files = FileManager.default
        try installer.install()
        let original = try Data(contentsOf: installer.hooksURL)
        let changed = Data("personal content".utf8)
        try changed.write(to: installer.hooksURL)
        XCTAssertFalse(installer.status().installed)
        XCTAssertThrowsError(try installer.install())
        XCTAssertThrowsError(try installer.uninstall())
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), changed)
        try original.write(to: installer.hooksURL)
        try changed.write(to: installer.scriptURL)
        XCTAssertFalse(installer.status().current)
        XCTAssertThrowsError(try installer.install())
        XCTAssertTrue(try installer.uninstall())
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), changed)
        try files.removeItem(at: installer.scriptURL)
        let source = root.appendingPathComponent("private.json")
        try original.write(to: source)
        try files.createSymbolicLink(at: installer.hooksURL, withDestinationURL: source)
        XCTAssertThrowsError(try installer.install())
        XCTAssertThrowsError(try installer.uninstall())
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testOldBridgeUnderAnotherFilenameIsLeftAlone() throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let previous = folder.appendingPathComponent("reporter.json")
        let bytes = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"~/bin/wingmirror-bridge.py grok idle"}]}]}}"#.utf8)
        try bytes.write(to: previous)
        XCTAssertThrowsError(try installer.install()) { error in
            guard case GrokInstaller.Problem.duplicate = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["reporter.json"])
        XCTAssertEqual(try Data(contentsOf: previous), bytes)
    }

    func testInstallerDoesNotFollowARedirectedHooksFolder() throws {
        let files = FileManager.default
        let elsewhere = root.appendingPathComponent("shared")
        try files.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        XCTAssertThrowsError(try installer.install())
        XCTAssertThrowsError(try installer.uninstall())
        XCTAssertTrue(try files.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    private let workspace = #"/tmp/owner's "sandbox" \ project"#

    private func run(_ command: String, _ event: String, port: String, id: String = "a1",
                     payload: String = #"{"prompt":"private example","toolInput":{"command":"do not send"}}"#) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", command]
        task.environment = ["GROK_HOOK_EVENT": event, "GROK_SESSION_ID": id, "GROK_WORKSPACE_ROOT": workspace,
                            "WINGMIRROR_PORT": port, "HOME": root.path, "http_proxy": "http://127.0.0.1:9"]
        let input = Pipe(), output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = output
        try task.run()
        input.fileHandleForWriting.write(Data(payload.utf8))
        input.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
        XCTAssertEqual(output.fileHandleForReading.readDataToEndOfFile().count, 0, "The hook never replies to the prompt")
    }

    func testHooksAreQuietWithoutAPanel() throws {
        try installer.install()
        let command = try XCTUnwrap(commands()["UserPromptSubmit"])
        for port in ["9", "0", "99999", "", "9@example.org"] {
            try run(command, "UserPromptSubmit", port: port)
        }
    }

    func testInstalledHooksWithTwoTerminalSessionsAndNoToolInformation() async throws {
        var config = BusConfig()
        config.port = 0
        config.capture = { path, _, data in
            XCTAssertEqual(path, "/hooks/grok/status")
            let body = try? JSONSerialization.jsonObject(with: data) as? [String: String]
            XCTAssertEqual(Set((body ?? [:]).keys), ["sessionId", "workspaceRoot", "hookEventName"])
        }
        let bus = Bus(config: config)
        let port = String(try bus.start())
        defer { bus.stop() }

        try installer.install()
        let entries = try commands()
        func fire(_ event: String, _ id: String) throws {
            try run(try XCTUnwrap(entries[event]), event, port: port, id: id)
        }
        func read() async throws -> [String: String] {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
            let state = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let sessions = try XCTUnwrap(state["sessions"] as? [[String: Any]])
            XCTAssertEqual((state["pending"] as? [Any])?.count, 0)
            let seen = try XCTUnwrap(state["connections"] as? [String: [String: Any]])
            XCTAssertEqual(seen["grok-build"]?["seen"] as? Bool, true)
            XCTAssertEqual(seen["other"]?["seen"] as? Bool, false)
            var rows: [String: String] = [:]
            for session in sessions {
                XCTAssertEqual(session["agent"] as? String, "grok-build")
                XCTAssertEqual(session["cwd"] as? String, workspace)
                rows[try XCTUnwrap(session["id"] as? String)] = try XCTUnwrap(session["state"] as? String)
            }
            XCTAssertEqual(rows.count, sessions.count)
            return rows
        }
        try fire("SessionStart", "a1")
        var rows = try await read()
        XCTAssertEqual(rows, ["grok-build/a1": "idle"])
        try fire("UserPromptSubmit", "a1")
        try fire("PostToolUse", "a1")
        try fire("PostToolUse", "a1")
        try fire("PostToolUseFailure", "b2")
        rows = try await read()
        XCTAssertEqual(rows, ["grok-build/a1": "running", "grok-build/b2": "running"])
        try fire("StopFailure", "a1")
        rows = try await read()
        XCTAssertEqual(rows, ["grok-build/a1": "idle", "grok-build/b2": "running"])
        try fire("SessionEnd", "a1")
        try fire("Stop", "b2")
        rows = try await read()
        XCTAssertEqual(rows, ["grok-build/b2": "idle"])
        try fire("SessionEnd", "b2")
        try run(try XCTUnwrap(entries["Stop"]), "PreToolUse", port: port)
        try run(try XCTUnwrap(entries["Stop"]), "Stop", port: port, id: "")
        rows = try await read()
        XCTAssertTrue(rows.isEmpty)

        // A real CLI may use a different spelling in the environment from its JSON key.
        let states = [
            ("SessionStart", "session_start", "idle"), ("UserPromptSubmit", "user_prompt_submit", "running"),
            ("StopCancelled", "stop_cancelled", "idle"), ("PostToolUse", "post_tool_use", "running"),
            ("StopFailure", "stop_failure", "idle"), ("PostToolUseFailure", "post_tool_use_failure", "running"),
            ("Notification", "notification", "idle"), ("UserPromptSubmit", "user_prompt_submit", "running"),
            ("Stop", "stop", "idle")
        ]
        for (key, event, state) in states {
            try run(try XCTUnwrap(entries[key]), event, port: port)
            rows = try await read()
            XCTAssertEqual(rows, ["grok-build/a1": state], event)
        }
        let end = try XCTUnwrap(entries["SessionEnd"])
        try run(end, "session_end", port: port, payload: #"{"subagentType":"worker"}"#)
        rows = try await read()
        XCTAssertEqual(rows, ["grok-build/a1": "idle"], "A child must not remove its parent")
        try run(end, "session_end", port: port)
        rows = try await read()
        XCTAssertTrue(rows.isEmpty)
    }
}
