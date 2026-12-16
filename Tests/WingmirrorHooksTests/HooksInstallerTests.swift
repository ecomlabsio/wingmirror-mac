import XCTest
import WingmirrorBus
@testable import WingmirrorHooks

final class HooksInstallerTests: XCTestCase {
    var root: URL!
    var installer: HooksInstaller!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-hooks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The support directory has a space in it, like the real one.
        installer = HooksInstaller(settingsURL: root.appendingPathComponent("claude/settings.json"),
                                   supportDirectory: root.appendingPathComponent("Application Support/Wingmirror/hooks", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: helpers

    func writeSettings(_ object: [String: Any]) throws {
        try FileManager.default.createDirectory(at: installer.settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]).write(to: installer.settingsURL)
    }

    func settings() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.settingsURL)) as? [String: Any])
    }

    func ourHooks(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
        let groups = (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.filter { ($0["url"] as? String)?.hasPrefix("http://127.0.0.1:7317/hooks/claude/") == true }
    }

    /// The shape of a settings file that already has a status line, hooks and unrelated keys.
    let existing: [String: Any] = [
        "$schema": "https://json.schemastore.org/claude-code-settings.json",
        "model": "opus",
        "permissions": ["allow": ["Bash(ls:*)"], "deny": []],
        "statusLine": ["type": "command", "command": "bash \"/Users/example/.claude/usage.sh\"", "padding": 1],
        "hooks": [
            "PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "bash ~/.claude/hooks/check.sh"]]]],
            "PostToolUse": [["matcher": "Edit|Write", "hooks": [["type": "command", "command": "bash ~/.claude/hooks/format.sh"]]]],
            "SessionStart": [["hooks": [["type": "command", "command": "echo hello"]]]],
        ],
    ]

    // MARK: install

    func testInstallIntoExistingSettingsKeepsEverythingElse() throws {
        try writeSettings(existing)
        let report = try installer.install(claudeVersion: "2.1.325")
        let after = try settings()

        XCTAssertEqual(after["model"] as? String, "opus")
        XCTAssertEqual(after["$schema"] as? String, existing["$schema"] as? String)
        XCTAssertTrue(NSDictionary(dictionary: after["permissions"] as! [String: Any]).isEqual(to: existing["permissions"] as! [String: Any]))

        let statusLine = try XCTUnwrap(after["statusLine"] as? [String: Any])
        XCTAssertEqual(statusLine["type"] as? String, "command")
        XCTAssertEqual(statusLine["command"] as? String, "\"\(installer.scriptURL.path)\"")
        XCTAssertEqual(statusLine["refreshInterval"] as? Int, 10)
        XCTAssertEqual(statusLine["padding"] as? Int, 1, "the user's other status line options are kept")

        for entry in HooksInstaller.events {
            let hooks = ourHooks(after, entry.event)
            XCTAssertEqual(hooks.count, 1, entry.event)
            XCTAssertEqual(hooks[0]["type"] as? String, "http")
            XCTAssertEqual(hooks[0]["url"] as? String, "http://127.0.0.1:7317/hooks/claude/\(entry.path)")
            XCTAssertEqual(hooks[0]["timeout"] as? Int, entry.timeout)
        }

        // Hooks that were already there are untouched, including on an event we also use.
        let all = after["hooks"] as! [String: Any]
        // PreToolUse is now one of ours too: the user's own entries are still there, first and unchanged, with ours after them.
        let before = (existing["hooks"] as! [String: Any])["PreToolUse"] as! [Any]
        let preToolUse = all["PreToolUse"] as! [Any]
        XCTAssertEqual(preToolUse.count, before.count + 1)
        XCTAssertTrue(NSArray(array: Array(preToolUse.prefix(before.count))).isEqual(to: before))
        XCTAssertTrue(NSArray(array: all["SessionStart"] as! [Any]).isEqual(to: (existing["hooks"] as! [String: Any])["SessionStart"] as! [Any]))
        let postToolUse = all["PostToolUse"] as! [[String: Any]]
        XCTAssertEqual(postToolUse.count, 2)
        XCTAssertEqual(postToolUse[0]["matcher"] as? String, "Edit|Write")

        XCTAssertNil(after["allowedHttpHookUrls"], "no allowlist is created where there was none")

        // Backup holds the original bytes.
        let backup = try XCTUnwrap(report.backup)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: backup)) as? [String: Any])
        XCTAssertTrue(NSDictionary(dictionary: saved).isEqual(to: existing))

        // The script is in place and executable, and the previous command is remembered.
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))
        XCTAssertEqual(try String(contentsOf: installer.previousCommandURL, encoding: .utf8), "bash \"/Users/example/.claude/usage.sh\"")

        let status = try installer.status()
        XCTAssertTrue(status.statusLineInstalled)
        XCTAssertTrue(status.missingEvents.isEmpty)
        XCTAssertEqual(status.installedForClaudeVersion, "2.1.325")
        XCTAssertEqual(status.previousStatusLineCommand, "bash \"/Users/example/.claude/usage.sh\"")
    }

    func testInstallIsIdempotent() throws {
        try writeSettings(existing)
        _ = try installer.install()
        let once = try settings()
        _ = try installer.install()
        let twice = try settings()
        XCTAssertTrue(NSDictionary(dictionary: once).isEqual(to: twice))
        for entry in HooksInstaller.events { XCTAssertEqual(ourHooks(twice, entry.event).count, 1, entry.event) }
        XCTAssertEqual(try String(contentsOf: installer.previousCommandURL, encoding: .utf8), "bash \"/Users/example/.claude/usage.sh\"",
                       "a second install must not record our own script as the previous command")
    }

    func testUninstallRestoresTheOriginalSettings() throws {
        try writeSettings(existing)
        _ = try installer.install()
        let report = try installer.uninstall()
        XCTAssertNotNil(report.backup)
        XCTAssertTrue(NSDictionary(dictionary: try settings()).isEqual(to: existing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.stateURL.path))
        let status = try installer.status()
        XCTAssertFalse(status.statusLineInstalled)
        XCTAssertTrue(status.hookEvents.isEmpty)
    }

    func testInstallAndUninstallWithNoSettingsFile() throws {
        let report = try installer.install()
        XCTAssertNil(report.backup)
        let after = try settings()
        XCTAssertEqual((after["statusLine"] as? [String: Any])?["refreshInterval"] as? Int, 10)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.previousCommandURL.path))
        _ = try installer.uninstall()
        XCTAssertTrue(try settings().isEmpty)
    }

    func testKeepsAFasterRefreshInterval() throws {
        try writeSettings(["statusLine": ["type": "command", "command": "date", "refreshInterval": 2]])
        _ = try installer.install()
        XCTAssertEqual((try settings()["statusLine"] as? [String: Any])?["refreshInterval"] as? Int, 2)
        _ = try installer.uninstall()
        XCTAssertEqual((try settings()["statusLine"] as? [String: Any])?["command"] as? String, "date")
    }

    func testAllowlistGetsTheBusAndLosesItAgain() throws {
        try writeSettings(["allowedHttpHookUrls": ["https://hooks.example.com/*"]])
        _ = try installer.install()
        XCTAssertEqual(try settings()["allowedHttpHookUrls"] as? [String], ["https://hooks.example.com/*", "http://127.0.0.1:7317/*"])
        _ = try installer.install()
        XCTAssertEqual((try settings()["allowedHttpHookUrls"] as? [String])?.count, 2)
        _ = try installer.uninstall()
        XCTAssertEqual(try settings()["allowedHttpHookUrls"] as? [String], ["https://hooks.example.com/*"])
    }

    // MARK: more than one port

    func installer(port: UInt16) -> HooksInstaller {
        HooksInstaller(settingsURL: installer.settingsURL, supportDirectory: installer.supportDirectory, port: port)
    }

    /// Every hook on an event that posts to the bus's Claude Code endpoints, whatever the port.
    func busHooks(_ settings: [String: Any], _ event: String) -> [String] {
        let groups = (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["url"] as? String }
            .filter { $0.hasPrefix("http://127.0.0.1:") && $0.contains("/hooks/claude/") }
    }

    func testInstallOnASparePortReplacesTheLiveSet() throws {
        try writeSettings(existing)
        _ = try installer.install(claudeVersion: "2.1.325")
        let spare = installer(port: 7399)
        _ = try spare.install()

        let after = try settings()
        for entry in HooksInstaller.events {
            XCTAssertEqual(busHooks(after, entry.event), ["http://127.0.0.1:7399/hooks/claude/\(entry.path)"], entry.event)
        }
        XCTAssertEqual(((after["hooks"] as? [String: Any])?["PostToolUse"] as? [Any])?.count, 2, "the user's own hook and one of ours")
        XCTAssertEqual((after["statusLine"] as? [String: Any])?["command"] as? String, "\"\(installer.scriptURL.path)\"")
        XCTAssertEqual(try String(contentsOf: installer.previousCommandURL, encoding: .utf8), "bash \"/Users/example/.claude/usage.sh\"")
        XCTAssertTrue(try spare.status().missingEvents.isEmpty)
        XCTAssertTrue(try installer.status().hookEvents.isEmpty, "nothing points at 7317 any more")

        // Either run can take everything out, and what was there before comes back.
        _ = try installer.uninstall()
        XCTAssertTrue(NSDictionary(dictionary: try settings()).isEqual(to: existing))
    }

    func testUninstallRemovesHooksLeftForAnotherPort() throws {
        // Two sets side by side, as an install from a spare-port run used to leave them.
        var crowded = existing
        var hooks = existing["hooks"] as! [String: Any]
        for entry in HooksInstaller.events {
            var groups = hooks[entry.event] as? [Any] ?? []
            groups.append(["hooks": [["type": "http", "url": "http://127.0.0.1:7317/hooks/claude/\(entry.path)"]]])
            groups.append(["hooks": [["type": "http", "url": "http://127.0.0.1:7399/hooks/claude/\(entry.path)"]]])
            hooks[entry.event] = groups
        }
        // Not ours: another host, another path, and a port that is not a number.
        let others: [[String: Any]] = [
            ["type": "http", "url": "http://127.0.0.1:7317/hooks/codex/notify"],
            ["type": "http", "url": "http://localhost:7317/hooks/claude/turn"],
            ["type": "http", "url": "http://127.0.0.1:/hooks/claude/turn"],
            ["type": "http", "url": "http://127.0.0.1:73x7/hooks/claude/turn"],
        ]
        hooks["Stop"] = (hooks["Stop"] as! [Any]) + [["hooks": others]]
        crowded["hooks"] = hooks
        try writeSettings(crowded)

        _ = try installer.uninstall()
        let after = try settings()
        for entry in HooksInstaller.events where entry.event != "Stop" { XCTAssertEqual(busHooks(after, entry.event), [], entry.event) }
        let stop = try XCTUnwrap((after["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        XCTAssertEqual(stop.count, 1)
        XCTAssertTrue(NSArray(array: stop[0]["hooks"] as! [Any]).isEqual(to: others))
        let all = after["hooks"] as! [String: Any]
        XCTAssertTrue(NSArray(array: all["PostToolUse"] as! [Any]).isEqual(to: (existing["hooks"] as! [String: Any])["PostToolUse"] as! [Any]))
        XCTAssertNil(all["Notification"], "an event left with nothing is dropped")

        // Installing over the two sets leaves one.
        try writeSettings(crowded)
        _ = try installer.install()
        let merged = try settings()
        for entry in HooksInstaller.events where entry.event != "Stop" {
            XCTAssertEqual(busHooks(merged, entry.event), ["http://127.0.0.1:7317/hooks/claude/\(entry.path)"], entry.event)
        }
        XCTAssertEqual(busHooks(merged, "Stop").filter { $0.contains(":7317/") || $0.contains(":7399/") }, ["http://127.0.0.1:7317/hooks/claude/turn"])
    }

    func testAllowlistFollowsThePort() throws {
        try writeSettings(["allowedHttpHookUrls": ["https://hooks.example.com/*", "http://127.0.0.1:9000/*"]])
        _ = try installer.install()
        _ = try installer(port: 7399).install()
        XCTAssertEqual(try settings()["allowedHttpHookUrls"] as? [String], ["https://hooks.example.com/*", "http://127.0.0.1:9000/*", "http://127.0.0.1:7399/*"])
        _ = try installer.uninstall()
        XCTAssertEqual(try settings()["allowedHttpHookUrls"] as? [String], ["https://hooks.example.com/*", "http://127.0.0.1:9000/*"],
                       "the user's own local pattern is not ours to remove")
    }

    func testInvalidSettingsAreLeftAlone() throws {
        try FileManager.default.createDirectory(at: installer.settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let broken = Data("{ not json".utf8)
        try broken.write(to: installer.settingsURL)
        XCTAssertThrowsError(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.settingsURL), broken)

        let array = Data("[1, 2]".utf8)
        try array.write(to: installer.settingsURL)
        XCTAssertThrowsError(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.settingsURL), array)
    }

    func testKeepsFilePermissions() throws {
        try writeSettings(existing)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: installer.settingsURL.path)
        _ = try installer.install()
        let mode = try FileManager.default.attributesOfItem(atPath: installer.settingsURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    // MARK: the status line script

    func runScript(input: String, port: UInt16, terminal: [String: String] = [:]) throws -> (output: String, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "\"\(installer.scriptURL.path)\""]
        var environment = ProcessInfo.processInfo.environment
        environment["WINGMIRROR_PORT"] = String(port)
        // The script keeps a small file in the temporary folder; it goes away with the test's own.
        environment["TMPDIR"] = root.path
        for name in ["TERM_PROGRAM", "TERM_SESSION_ID", "ITERM_SESSION_ID", "WEZTERM_PANE", "KITTY_WINDOW_ID"] { environment[name] = terminal[name] }
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        return (String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), process.terminationStatus)
    }

    func testScriptForwardsToTheBusAndRunsThePreviousCommand() async throws {
        // The previous command prints a field from its input, proving it received the same JSON.
        try writeSettings(["statusLine": ["type": "command", "command": "/usr/bin/sed -n 's/.*\"display_name\":\"\\([^\"]*\\)\".*/model=\\1/p'"]])
        _ = try installer.install()

        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }

        let input = "{\"session_id\":\"script-1\",\"cwd\":\"/tmp/demo\",\"model\":{\"display_name\":\"Opus\"},\"context_window\":{\"used_percentage\":7}}"
        let result = try runScript(input: input, port: port)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output.trimmingCharacters(in: .newlines), "model=Opus")

        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let session = (state["sessions"] as? [[String: Any]])?.first
        XCTAssertEqual(session?["id"] as? String, "script-1")
        XCTAssertEqual(session?["model"] as? String, "Opus")
        XCTAssertEqual(session?["context_pct"] as? Double, 7)
    }

    func testScriptIsQuietAndQuickWhenTheBusIsDown() throws {
        try writeSettings(["statusLine": ["type": "command", "command": "echo previous"]])
        _ = try installer.install()
        let started = Date()
        // Port 9 (discard) has nothing listening on loopback.
        let result = try runScript(input: "{\"session_id\":\"x\"}", port: 9)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "previous\n")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0)
    }

    func testScriptPrintsNothingWithNoPreviousCommand() throws {
        _ = try installer.install()
        let result = try runScript(input: "{\"session_id\":\"x\"}", port: 9)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "")
    }

    func testScriptReportsItsTerminal() async throws {
        try writeSettings(["statusLine": ["type": "command", "command": "echo previous"]])
        _ = try installer.install()

        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }

        // The stray characters, and the identifier left over from another terminal, must not arrive.
        let terminal = ["TERM_PROGRAM": "iTerm.app", "ITERM_SESSION_ID": "w0t1p0:6F0C5B1E-2A4D-4E8B-9C3F-0A1B2C3D4E5F\"; $(echo x)\r\n", "TERM_SESSION_ID": "stale"]
        // Twice: the second run reads the tty from the file the first one left.
        for _ in 0..<2 {
            let result = try runScript(input: "{\"session_id\":\"script-2\",\"cwd\":\"/tmp/demo\"}", port: port, terminal: terminal)
            XCTAssertEqual(result.status, 0)
            XCTAssertEqual(result.output, "previous\n")
        }

        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let reported = try XCTUnwrap((state["sessions"] as? [[String: Any]])?.first?["terminal"] as? [String: String])
        XCTAssertEqual(reported["program"], "iTerm.app")
        XCTAssertEqual(reported["session"], "w0t1p0:6F0C5B1E-2A4D-4E8B-9C3F-0A1B2C3D4E5Fechox")
        if let tty = reported["tty"] { XCTAssertNotNil(tty.range(of: "^/dev/ttys[0-9]+$", options: .regularExpression)) }
    }

    // MARK: refresh

    func testRefreshReplacesAStaleScriptAndLeavesTheSettingsAlone() throws {
        try writeSettings(existing)
        _ = try installer.install()
        let bundled = try Data(contentsOf: installer.scriptURL)
        try Data("#!/bin/sh\n# an earlier version\n".utf8).write(to: installer.scriptURL)
        let settingsBefore = try Data(contentsOf: installer.settingsURL)
        let folder = installer.settingsURL.deletingLastPathComponent().path
        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: folder).sorted()
        let previousBefore = try Data(contentsOf: installer.previousCommandURL)

        XCTAssertTrue(try installer.refreshScripts())

        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), bundled)
        let mode = try FileManager.default.attributesOfItem(atPath: installer.scriptURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o755)
        XCTAssertEqual(try Data(contentsOf: installer.settingsURL), settingsBefore, "the settings file is byte for byte as it was")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder).sorted(), filesBefore, "no backup is made, because nothing is changed")
        XCTAssertEqual(try Data(contentsOf: installer.previousCommandURL), previousBefore)

        XCTAssertFalse(try installer.refreshScripts(), "a script that is current is not rewritten")
    }

    func testRefreshPutsBackAMissingScript() throws {
        _ = try installer.install()
        try FileManager.default.removeItem(at: installer.scriptURL)
        XCTAssertTrue(try installer.refreshScripts())
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))
    }

    func testRefreshDoesNothingWhenNotInstalled() throws {
        // No settings file at all.
        XCTAssertFalse(try installer.refreshScripts())
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.supportDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.settingsURL.path))

        // Settings with someone else's status line, and a script left behind by an uninstall.
        try writeSettings(existing)
        _ = try installer.install()
        _ = try installer.uninstall()
        let stale = Data("#!/bin/sh\n# left behind\n".utf8)
        try stale.write(to: installer.scriptURL)
        let settingsBefore = try Data(contentsOf: installer.settingsURL)
        XCTAssertFalse(try installer.refreshScripts())
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), stale)
        XCTAssertEqual(try Data(contentsOf: installer.settingsURL), settingsBefore)

        // Settings that cannot be read are not an error here, and nothing is written.
        try Data("not json".utf8).write(to: installer.settingsURL)
        XCTAssertFalse(try installer.refreshScripts())
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), stale)
    }

    // MARK: how long Claude Code waits for an answer

    /// Rewrites the timeout of the installed permission hook, or takes it out, as an earlier
    /// version of the app would have left it.
    func setPermissionTimeout(_ timeout: Int?) throws {
        var all = try settings()
        var hooks = try XCTUnwrap(all["hooks"] as? [String: Any])
        var groups = try XCTUnwrap(hooks["PermissionRequest"] as? [[String: Any]])
        var list = try XCTUnwrap(groups[0]["hooks"] as? [[String: Any]])
        list[0]["timeout"] = timeout
        groups[0]["hooks"] = list
        hooks["PermissionRequest"] = groups
        all["hooks"] = hooks
        try writeSettings(all)
    }

    func testThePermissionHookIsGivenHoursAndTheBusHoldsJustUnderIt() throws {
        _ = try installer.install()
        let hook = try XCTUnwrap(ourHooks(try settings(), "PermissionRequest").first)
        XCTAssertEqual(hook["timeout"] as? Int, 43_200)
        XCTAssertEqual(HooksInstaller.permissionTimeout, 12 * 3600)
        let status = try installer.status()
        XCTAssertEqual(status.permissionTimeout, 43_200)
        XCTAssertTrue(status.outdatedEvents.isEmpty)
        XCTAssertTrue(status.missingEvents.isEmpty)
        // The hold is worked out from the timeout, so the two cannot drift apart.
        let hold = BusConfig.hold(underHookTimeout: TimeInterval(HooksInstaller.permissionTimeout))
        XCTAssertEqual(hold, 43_190)
        XCTAssertLessThan(hold, TimeInterval(HooksInstaller.permissionTimeout))
        XCTAssertEqual(BusConfig.claudeHold(most: hold, asked: true, installedTimeout: status.permissionTimeout.map { TimeInterval($0) }), 43_190)
    }

    func testAConnectionMadeByAnEarlierVersionIsOutOfDateUntilItIsUpdated() throws {
        try writeSettings(existing)
        _ = try installer.install()
        try setPermissionTimeout(600)

        var status = try installer.status()
        XCTAssertEqual(status.permissionTimeout, 600)
        XCTAssertEqual(status.outdatedEvents, ["PermissionRequest"])
        XCTAssertEqual(status.missingEvents, ["PermissionRequest"], "reported the way a hook that is not there is, so the same update is offered")
        XCTAssertTrue(status.hookEvents.contains("PermissionRequest"), "though the hook is there")
        XCTAssertTrue(status.statusLineInstalled)
        XCTAssertTrue(status.updateReason.contains("12 hours"), status.updateReason)
        XCTAssertTrue(status.updateReason.contains("10 minutes"), status.updateReason)
        XCTAssertFalse(status.updateReason.contains("more hook"), status.updateReason)
        // Until then the bus holds a request no longer than that connection lets Claude Code wait.
        let most = BusConfig.hold(underHookTimeout: TimeInterval(HooksInstaller.permissionTimeout))
        XCTAssertEqual(BusConfig.claudeHold(most: most, asked: true, installedTimeout: status.permissionTimeout.map { TimeInterval($0) }), 590)

        // The update is the ordinary install: one figure changes and nothing else does.
        let before = try settings()
        _ = try installer.install()
        let after = try settings()
        XCTAssertEqual(ourHooks(after, "PermissionRequest").count, 1)
        XCTAssertEqual(ourHooks(after, "PermissionRequest").first?["timeout"] as? Int, 43_200)
        var expected = before
        var hooks = try XCTUnwrap(expected["hooks"] as? [String: Any])
        hooks["PermissionRequest"] = try XCTUnwrap((after["hooks"] as? [String: Any])?["PermissionRequest"])
        expected["hooks"] = hooks
        XCTAssertTrue(NSDictionary(dictionary: after).isEqual(to: expected), "everything but that hook is as it was")
        XCTAssertEqual((after["hooks"] as? [String: [Any]])?["PreToolUse"]?.count, 2, "the owner's own hooks among it")
        status = try installer.status()
        XCTAssertTrue(status.missingEvents.isEmpty)
        XCTAssertTrue(status.outdatedEvents.isEmpty)
        XCTAssertEqual(status.permissionTimeout, 43_200)
    }

    func testAPermissionHookWithNoTimeoutWaitsClaudeCodesDefault() throws {
        _ = try installer.install()
        try setPermissionTimeout(nil)
        let status = try installer.status()
        XCTAssertEqual(status.permissionTimeout, 600)
        XCTAssertEqual(status.outdatedEvents, ["PermissionRequest"])
    }

    func testWithNoPermissionHookThereIsNoTimeoutToReport() throws {
        var status = try installer.status()
        XCTAssertNil(status.permissionTimeout)
        XCTAssertTrue(status.outdatedEvents.isEmpty)
        // A hook for another port is another bus's.
        _ = try HooksInstaller(settingsURL: installer.settingsURL, supportDirectory: installer.supportDirectory, port: 7399).install()
        status = try installer.status()
        XCTAssertNil(status.permissionTimeout)
        XCTAssertTrue(status.outdatedEvents.isEmpty)
        XCTAssertTrue(status.missingEvents.contains("PermissionRequest"))
    }

    func testTheReasonToUpdateSaysWhatIsMissing() throws {
        _ = try installer.install()
        var all = try settings()
        var hooks = try XCTUnwrap(all["hooks"] as? [String: Any])
        hooks["PreToolUse"] = nil
        all["hooks"] = hooks
        try writeSettings(all)
        XCTAssertTrue(try installer.status().updateReason.contains("one more hook"))
        XCTAssertFalse(try installer.status().updateReason.contains("hours"))
        try setPermissionTimeout(600)
        let both = try installer.status().updateReason
        XCTAssertTrue(both.contains("one more hook") && both.contains("12 hours"), both)
    }
}
