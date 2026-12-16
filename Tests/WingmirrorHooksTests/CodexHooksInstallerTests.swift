import XCTest
@testable import WingmirrorHooks

final class CodexHooksInstallerTests: XCTestCase {
    var root: URL!
    var installer: CodexHooksInstaller!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-codex-hooks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("codex"), withIntermediateDirectories: true)
        // The support directory has a space in it, like the real one.
        installer = CodexHooksInstaller(hooksURL: root.appendingPathComponent("codex/hooks.json"),
                                        supportDirectory: root.appendingPathComponent("Application Support/Wingmirror/hooks", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: helpers

    func write(_ object: Any) throws {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]).write(to: installer.hooksURL)
    }

    func file() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.hooksURL)) as? [String: Any])
    }

    func groups(_ file: [String: Any], _ event: String) -> [[String: Any]] {
        (file["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    }

    func ours(_ file: [String: Any], _ event: String) -> [[String: Any]] {
        groups(file, event).flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.filter { ($0["command"] as? String)?.contains("codex-hook.sh") == true }
    }

    func same(_ object: [String: Any], _ other: [String: Any]) -> Bool {
        NSDictionary(dictionary: object).isEqual(to: other)
    }

    func backups() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: installer.hooksURL.deletingLastPathComponent().path).filter { $0.contains("wingmirror-backup") }
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// The shape of a file another tool has already written to: one SessionStart hook and a description.
    let existing: [String: Any] = [
        "description": "Hooks for the notes tool",
        "hooks": [
            "SessionStart": [["matcher": "startup|resume", "hooks": [["type": "command", "command": "/usr/local/bin/notes-sync --quiet", "timeout": 10]]]],
        ],
    ]

    func assertOneFullSet(_ file: [String: Any], line: UInt = #line) {
        for entry in CodexHooksInstaller.events {
            let hooks = ours(file, entry.event)
            XCTAssertEqual(hooks.count, 1, entry.event, line: line)
            XCTAssertEqual(hooks.first?["type"] as? String, "command", line: line)
            XCTAssertEqual(hooks.first?["command"] as? String, "/bin/sh '\(installer.scriptURL.path)' \(entry.path)", line: line)
            XCTAssertEqual(hooks.first?["timeout"] as? Int, entry.timeout, line: line)
        }
    }

    // MARK: install

    func testInstallIntoAMissingFileCreatesIt() throws {
        XCTAssertTrue(installer.codexPresent)
        XCTAssertEqual(try installer.status().installed, false)
        XCTAssertEqual(try installer.status().missingEvents, CodexHooksInstaller.events.map(\.event))

        XCTAssertNil(try installer.install(), "there was no file to back up")
        let after = try file()
        XCTAssertEqual(Array(after.keys), ["hooks"])
        XCTAssertEqual(Set((after["hooks"] as! [String: Any]).keys), Set(CodexHooksInstaller.events.map(\.event)))
        assertOneFullSet(after)
        for entry in CodexHooksInstaller.events {
            let group = try XCTUnwrap(groups(after, entry.event).first)
            XCTAssertEqual(Array(group.keys), ["hooks"], "no matcher: every \(entry.event) is reported")
        }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))
        XCTAssertEqual(try backups(), [])
        XCTAssertEqual(try installer.status().installed, true)
        XCTAssertEqual(try installer.status().missingEvents, [])
    }

    func testInstallBesideAnotherToolsHookLeavesItFirstAndUntouched() throws {
        try write(existing)
        let before = try Data(contentsOf: installer.hooksURL)
        let backup = try XCTUnwrap(try installer.install())
        XCTAssertEqual(try Data(contentsOf: backup), before)
        XCTAssertTrue(backup.lastPathComponent.hasPrefix("hooks.json.wingmirror-backup-"))

        let after = try file()
        XCTAssertEqual(after["description"] as? String, "Hooks for the notes tool")
        let sessionStart = groups(after, "SessionStart")
        XCTAssertEqual(sessionStart.count, 2)
        XCTAssertTrue(same(sessionStart[0], ((existing["hooks"] as! [String: Any])["SessionStart"] as! [[String: Any]])[0]))
        XCTAssertEqual(ours(after, "SessionStart").count, 1)
        XCTAssertNotNil(sessionStart[1]["hooks"])
        assertOneFullSet(after)
    }

    func testInstallTwiceLeavesOneSetAndChangesNothingTheSecondTime() throws {
        try write(existing)
        _ = try installer.install()
        let once = try Data(contentsOf: installer.hooksURL)
        XCTAssertNil(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), once)
        XCTAssertEqual(try backups().count, 1, "nothing is backed up when nothing is changed")
        assertOneFullSet(try file())
    }

    func testInstallRepairsASetMissingOneEvent() throws {
        try write(existing)
        _ = try installer.install()
        var partial = try file()
        var hooks = partial["hooks"] as! [String: Any]
        hooks["PreToolUse"] = nil
        partial["hooks"] = hooks
        try write(partial)
        XCTAssertEqual(try installer.status().installed, true)
        XCTAssertEqual(try installer.status().missingEvents, ["PreToolUse"])

        XCTAssertNotNil(try installer.install())
        XCTAssertEqual(try installer.status().missingEvents, [])
        let after = try file()
        assertOneFullSet(after)
        XCTAssertEqual(groups(after, "SessionStart").count, 2)
    }

    func testAnotherToolsMatchingScriptNameDoesNotBelongToWingmirror() throws {
        let commands = [
            "other-team-codex-hook.sh",
            "/bin/sh '/Applications/Old Place/codex-hook.sh' turn",
            installer.command(for: "turn") + " --audit",
            installer.command(for: "unknown")
        ]
        let handlers = commands.map { ["type": "command", "command": $0] }
        let before: [String: Any] = ["hooks": ["Stop": [["hooks": handlers]], "Interrupt": [Any]()]]
        try write(before)
        XCTAssertFalse(try installer.status().installed)
        XCTAssertNil(try installer.uninstall())
        _ = try installer.install()
        XCTAssertTrue(try installer.status().missingEvents.isEmpty)
        XCTAssertTrue(same(try groups(file(), "Stop")[0], ["hooks": handlers]))
        XCTAssertNil(try installer.install())
        _ = try installer.uninstall()
        XCTAssertTrue(same(try file(), before))
    }

    func testAnOutdatedEntryOfOursIsReplaced() throws {
        // Left by an earlier build: another timeout, a matcher group shared with
        // someone else's handler, and an event this build does not use.
        let old: [String: Any] = ["type": "command", "command": installer.command(for: "turn"), "timeout": 30, "async": true]
        let theirs: [String: Any] = ["type": "command", "command": "/usr/local/bin/log-stop"]
        try write([
            "hooks": [
                "Stop": [["hooks": [old, theirs]], ["hooks": [old]]],
                "Notification": [["hooks": [old]]],
            ],
        ])
        XCTAssertEqual(try installer.status().installed, true)
        XCTAssertTrue(try installer.status().missingEvents.contains("Stop"), "an entry with the wrong timeout needs repair")

        XCTAssertNotNil(try installer.install())
        let after = try file()
        assertOneFullSet(after)
        let stop = groups(after, "Stop")
        XCTAssertEqual(stop.count, 2)
        XCTAssertTrue(same(stop[0], ["hooks": [theirs]]), "the other handler keeps its group and its place")
        XCTAssertNil((after["hooks"] as! [String: Any])["Notification"], "an event left with nothing is removed")
    }

    func testThePermissionRequestIsTheOnlyOneCodexWaitsFor() throws {
        _ = try installer.install()
        let after = try file()
        for entry in CodexHooksInstaller.events {
            let hook = try XCTUnwrap(ours(after, entry.event).first)
            if entry.event == "PermissionRequest" {
                XCTAssertNil(hook["async"])
                XCTAssertEqual(hook["timeout"] as? Int, 600)
                XCTAssertEqual(Set(hook.keys), ["type", "command", "timeout"])
            } else {
                XCTAssertEqual(hook["async"] as? Bool, true, entry.event)
                XCTAssertEqual(hook["timeout"] as? Int, ["SessionEnd", "Interrupt"].contains(entry.event) ? 3 : 5, entry.event)
            }
        }
    }

    func testEveryCommandIsValidShellAndNamesAnAllowedPath() throws {
        // A folder with a space and a single quote in its name is the hardest case for the quoting.
        for folder in ["Application Support/Wingmirror/hooks", "Owner's Mac/Application Support/hooks"] {
            installer.supportDirectory = root.appendingPathComponent(folder, isDirectory: true)
            try? FileManager.default.removeItem(at: installer.hooksURL)
            _ = try installer.install()
            let after = try file()
            let script = try String(contentsOf: installer.scriptURL, encoding: .utf8)
            for entry in CodexHooksInstaller.events {
                let command = try XCTUnwrap(ours(after, entry.event).first?["command"] as? String)
                XCTAssertEqual(try shell(["-n", "-c", command]).status, 0, command)
                // What the shell makes of the words after /bin/sh: the script's path, whole, and the bus path.
                let words = try shell(["-c", "printf '%s\\n' " + command.dropFirst("/bin/sh ".count)])
                XCTAssertEqual(words.output, "\(installer.scriptURL.path)\n\(entry.path)\n", command)
                XCTAssertTrue(script.contains(" \(entry.path) |") || script.contains("| \(entry.path))"), "\(entry.path) is not a path the script accepts")
            }
        }
    }

    // MARK: uninstall

    func testUninstallRestoresTheOtherToolsEntryExactly() throws {
        try write(existing)
        _ = try installer.install()
        XCTAssertNotNil(try installer.uninstall())
        XCTAssertTrue(same(try file(), existing))
        XCTAssertFalse(exists(installer.scriptURL))
        XCTAssertFalse(exists(installer.stateURL))
        XCTAssertEqual(try installer.status().installed, false)
        XCTAssertNil(try installer.uninstall(), "nothing to remove the second time")
    }

    func testUninstallRemovesTheFileItCreated() throws {
        _ = try installer.install()
        // A repair must not forget that the file was made here.
        var partial = try file()
        var hooks = partial["hooks"] as! [String: Any]
        hooks["Stop"] = nil
        partial["hooks"] = hooks
        try write(partial)
        XCTAssertNotNil(try installer.install())
        XCTAssertNil(try installer.install())
        XCTAssertNotNil(try installer.uninstall())
        XCTAssertFalse(exists(installer.hooksURL))
        XCTAssertFalse(exists(installer.scriptURL))
    }

    func testUninstallKeepsACreatedFileThatSomeoneElseHasAddedTo() throws {
        _ = try installer.install()
        var grown = try file()
        var hooks = grown["hooks"] as! [String: Any]
        hooks["SessionStart"] = ((existing["hooks"] as! [String: Any])["SessionStart"] as! [Any]) + (hooks["SessionStart"] as! [Any])
        grown["hooks"] = hooks
        try write(grown)
        _ = try installer.uninstall()
        XCTAssertTrue(same(try file(), ["hooks": existing["hooks"]!]))
    }

    func testUninstallLeavesAFileItDidNotCreateEvenWhenEmpty() throws {
        try write(["hooks": [String: Any]()])
        _ = try installer.install()
        _ = try installer.uninstall()
        XCTAssertTrue(same(try file(), ["hooks": [String: Any]()]))

        // A file with no hooks key gets it back out again.
        try write(["description": "nothing yet"])
        _ = try installer.install()
        _ = try installer.uninstall()
        XCTAssertTrue(same(try file(), ["description": "nothing yet"]))
    }

    // MARK: refusals

    func testAMalformedFileIsRefusedAndLeftAlone() throws {
        let odd = [
            "{\"hooks\": {",                                   // not JSON
            "[]",                                              // not an object
            "{\"hooks\": []}",                                 // hooks is not an object
            "{\"hooks\": null}",
            "{\"hooks\": {\"Stop\": {\"hooks\": []}}}",        // an event is not a list
        ]
        for text in odd {
            try Data(text.utf8).write(to: installer.hooksURL)
            XCTAssertThrowsError(try installer.install(), text) { error in
                XCTAssertTrue("\(error)".contains("nothing was changed"), "\(error)")
            }
            XCTAssertThrowsError(try installer.uninstall(), text)
            XCTAssertThrowsError(try installer.status(), text)
            installer.refreshScript()
            XCTAssertEqual(try Data(contentsOf: installer.hooksURL), Data(text.utf8))
            XCTAssertEqual(try backups(), [])
            XCTAssertFalse(exists(installer.scriptURL))
            XCTAssertFalse(exists(installer.stateURL))
        }
    }

    func testNoCodexNoChange() throws {
        installer.hooksURL = root.appendingPathComponent("absent/hooks.json")
        XCTAssertFalse(installer.codexPresent)
        XCTAssertThrowsError(try installer.install())
        XCTAssertNil(try installer.uninstall())
        XCTAssertFalse(exists(root.appendingPathComponent("absent")))
        XCTAssertFalse(exists(installer.scriptURL))
    }

    // MARK: the script

    func testRefreshScriptReplacesAStaleScriptAndLeavesTheFileAlone() throws {
        // Nothing installed: nothing is written.
        installer.refreshScript()
        XCTAssertFalse(exists(installer.scriptURL))

        try write(existing)
        _ = try installer.install()
        let bundled = try Data(contentsOf: installer.scriptURL)
        let before = try Data(contentsOf: installer.hooksURL)
        try Data("#!/bin/sh\n# an older one\n".utf8).write(to: installer.scriptURL)
        installer.refreshScript()
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), bundled)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), before)
        XCTAssertEqual(try backups().count, 1, "only the install made a backup")
    }

    func testTheScriptIsQuietAndQuickWithNothingListening() throws {
        _ = try installer.install()
        // Port 9 has nothing on it; the port is always set here so the real bus is never reached.
        for path in ["tool-start", "permission", "../../api/state", ""] {
            let started = Date()
            let result = try shell([installer.scriptURL.path, path], input: "{\"session_id\":\"s\"}", port: "9")
            XCTAssertEqual(result.status, 0, path)
            XCTAssertEqual(result.output, "", path)
            XCTAssertLessThan(Date().timeIntervalSince(started), 1.0, path)
        }
        // A port that is not a number is not put into an address.
        let result = try shell([installer.scriptURL.path, "tool-start"], input: "{}", port: "9@example.com")
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "")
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
        process.standardError = Pipe()
        process.standardInput = standardInput
        try process.run()
        standardInput.fileHandleForWriting.write(Data(input.utf8))
        try standardInput.fileHandleForWriting.close()
        process.waitUntilExit()
        return (String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), process.terminationStatus)
    }
}
