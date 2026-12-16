import XCTest
import WingmirrorBus
@testable import WingmirrorHooks

final class CopilotInstallerTests: XCTestCase {
    var root: URL!
    var installer: CopilotInstaller!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-copilot-\(UUID().uuidString)", isDirectory: true)
        // Copilot's folder as it is before any hook has been added: there, with no hooks folder in it.
        try FileManager.default.createDirectory(at: root.appendingPathComponent("copilot"), withIntermediateDirectories: true)
        // The support directory has a space in it, like the real one.
        installer = CopilotInstaller(hooksURL: root.appendingPathComponent("copilot/hooks/wingmirror.json"),
                                     supportDirectory: root.appendingPathComponent("Application Support/Wingmirror/hooks", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: helpers

    func file() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.hooksURL)) as? [String: Any])
    }

    func entries(_ file: [String: Any], _ event: String) -> [[String: Any]] {
        (file["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func listing(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }

    func backups() throws -> [String] {
        guard exists(installer.supportDirectory) else { return [] }
        return try listing(installer.supportDirectory).filter { $0.contains("wingmirror-backup") }
    }

    // MARK: install

    func testInstallWritesTheOneFileAndMakesTheHooksFolder() throws {
        XCTAssertTrue(installer.copilotPresent)
        XCTAssertFalse(exists(installer.folderURL))
        XCTAssertTrue(installer.status() == (false, false))

        XCTAssertNil(try installer.install(), "there was no file to keep a copy of")
        XCTAssertEqual(try listing(installer.folderURL), ["wingmirror.json"])
        XCTAssertEqual(try listing(root.appendingPathComponent("copilot")), ["hooks"], "nothing else of Copilot's is touched")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))
        XCTAssertTrue(installer.status() == (true, true))

        let after = try file()
        XCTAssertEqual(Set(after.keys), ["version", "hooks"])
        XCTAssertEqual(after["version"] as? Int, 1)
        XCTAssertEqual(Set((after["hooks"] as! [String: Any]).keys), Set(CopilotInstaller.events.map(\.event)))
        for entry in CopilotInstaller.events {
            let hooks = entries(after, entry.event)
            XCTAssertEqual(hooks.count, 1, entry.event)
            XCTAssertEqual(hooks.first?["type"] as? String, "command")
            XCTAssertEqual(hooks.first?["bash"] as? String, "/bin/sh '\(installer.scriptURL.path)' \(entry.path)")
            XCTAssertEqual(hooks.first?["timeoutSec"] as? Int, 5)
            XCTAssertEqual(hooks.first?["matcher"] as? String, entry.matcher, entry.event)
            XCTAssertEqual(Set(hooks.first?.keys.map { $0 } ?? []), entry.matcher == nil ? ["type", "bash", "timeoutSec"] : ["type", "bash", "timeoutSec", "matcher"])
        }
    }

    func testNoHookIsRegisteredThatCouldDecideOrRefuseATool() throws {
        _ = try installer.install()
        let events = Set((try file()["hooks"] as! [String: Any]).keys.map { $0.lowercased() })
        // A failing command hook on preToolUse refuses the call, and permissionRequest's answer decides one.
        XCTAssertTrue(events.isDisjoint(with: ["pretooluse", "permissionrequest"]))
        // Only the notifications that mean the session is waiting for its owner.
        XCTAssertEqual(entries(try file(), "notification").first?["matcher"] as? String, "permission_prompt|elicitation_dialog")
        let text = String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self)
        XCTAssertFalse(text.contains("\"http\""))
    }

    func testInstallTwiceChangesNothingTheSecondTime() throws {
        _ = try installer.install()
        let once = try Data(contentsOf: installer.hooksURL)
        XCTAssertNil(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), once)
        XCTAssertEqual(try backups(), [])
        XCTAssertEqual(try listing(installer.folderURL), ["wingmirror.json"])
    }

    func testAFileFromAnotherVersionIsOutOfDateAndIsReplaced() throws {
        try FileManager.default.createDirectory(at: installer.folderURL, withIntermediateDirectories: true)
        // Left by another build: another folder, another timeout, and an event this build does not use.
        let stale = Data(#"{"version": 1, "hooks": {"sessionStart": [{"type": "command", "bash": "/bin/sh '/Applications/Old Place/copilot-hook.sh' session-start", "timeoutSec": 30}]}}"#.utf8)
        try stale.write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, false))

        let backup = try XCTUnwrap(try installer.install())
        XCTAssertEqual(try Data(contentsOf: backup), stale)
        XCTAssertEqual(backup.deletingLastPathComponent().path, installer.supportDirectory.path, "a second file beside it would be loaded as hooks")
        XCTAssertTrue(backup.lastPathComponent.hasPrefix("wingmirror.json.wingmirror-backup-"))
        XCTAssertTrue(installer.status() == (true, true))
        XCTAssertEqual(try listing(installer.folderURL), ["wingmirror.json"])
        XCTAssertFalse(String(decoding: try Data(contentsOf: installer.hooksURL), as: UTF8.self).contains("Old Place"))
    }

    func testAFileEditedByHandIsOutOfDateAndIsReplaced() throws {
        _ = try installer.install()
        var edited = try file()
        edited["disableAllHooks"] = true
        try JSONSerialization.data(withJSONObject: edited).write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, false))
        XCTAssertNotNil(try installer.install())
        XCTAssertNil(try file()["disableAllHooks"])

        // One hook taken out, and a file that is no longer JSON at all.
        var hooks = try file()["hooks"] as! [String: Any]
        hooks["Stop"] = nil
        try JSONSerialization.data(withJSONObject: ["version": 1, "hooks": hooks]).write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, false))
        try Data("{\"version\": 1, \"hooks\": {".utf8).write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, false))
        XCTAssertNotNil(try installer.install())
        XCTAssertTrue(installer.status() == (true, true))
        XCTAssertEqual(try backups().count, 2)
    }

    func testTheSameFileWrittenAnotherWayIsStillCurrent() throws {
        _ = try installer.install()
        // Keys in another order and no indentation: the same hooks.
        try JSONSerialization.data(withJSONObject: try file()).write(to: installer.hooksURL)
        XCTAssertTrue(installer.status() == (true, true))
        XCTAssertNil(try installer.install())
    }

    func testEveryCommandIsValidShellAndNamesAnAllowedPath() throws {
        // A folder with a space and a single quote in its name is the hardest case for the quoting.
        for folder in ["Application Support/Wingmirror/hooks", "Owner's Mac/Application Support/hooks"] {
            installer.supportDirectory = root.appendingPathComponent(folder, isDirectory: true)
            _ = try installer.install()
            let after = try file()
            let script = try String(contentsOf: installer.scriptURL, encoding: .utf8)
            for entry in CopilotInstaller.events {
                let command = try XCTUnwrap(entries(after, entry.event).first?["bash"] as? String)
                XCTAssertEqual(try shell(["-n", "-c", command]).status, 0, command)
                // What the shell makes of the words after /bin/sh: the script's path, whole, and the bus path.
                let words = try shell(["-c", "printf '%s\\n' " + command.dropFirst("/bin/sh ".count)])
                XCTAssertEqual(words.output, "\(installer.scriptURL.path)\n\(entry.path)\n", command)
                XCTAssertTrue(script.contains(" \(entry.path) |") || script.contains("| \(entry.path))"), "\(entry.path) is not a path the script accepts")
            }
        }
    }

    // MARK: uninstall

    func testUninstallRemovesTheFileAndTheFolderItMade() throws {
        _ = try installer.install()
        // An update must not forget that the folder was made here.
        try Data("{}".utf8).write(to: installer.hooksURL)
        _ = try installer.install()
        XCTAssertTrue(try installer.uninstall())
        XCTAssertFalse(exists(installer.folderURL))
        XCTAssertEqual(try listing(root.appendingPathComponent("copilot")), [])
        XCTAssertFalse(exists(installer.scriptURL))
        XCTAssertFalse(exists(installer.stateURL))
        XCTAssertTrue(installer.status() == (false, false))
        XCTAssertFalse(try installer.uninstall(), "nothing to remove the second time")
    }

    func testUninstallRemovesOnlyOurFile() throws {
        // A hooks folder that was already there, with someone else's file in it.
        try FileManager.default.createDirectory(at: installer.folderURL, withIntermediateDirectories: true)
        let theirs = installer.folderURL.appendingPathComponent("notes.json")
        let text = Data(#"{"version": 1, "hooks": {"sessionEnd": [{"type": "command", "bash": "/usr/local/bin/notes-sync --quiet"}]}}"#.utf8)
        try text.write(to: theirs)

        _ = try installer.install()
        XCTAssertEqual(try listing(installer.folderURL), ["notes.json", "wingmirror.json"])
        XCTAssertEqual(try Data(contentsOf: theirs), text)
        XCTAssertTrue(try installer.uninstall())
        XCTAssertEqual(try listing(installer.folderURL), ["notes.json"])
        XCTAssertEqual(try Data(contentsOf: theirs), text)

        // The folder stays even when empty, because it was not made here.
        try FileManager.default.removeItem(at: theirs)
        _ = try installer.install()
        _ = try installer.uninstall()
        XCTAssertEqual(try listing(installer.folderURL), [])
    }

    func testUninstallKeepsAFolderItMadeThatSomeoneElseHasAddedTo() throws {
        _ = try installer.install()
        let theirs = installer.folderURL.appendingPathComponent("notes.json")
        try Data("{}".utf8).write(to: theirs)
        _ = try installer.uninstall()
        XCTAssertEqual(try listing(installer.folderURL), ["notes.json"])
    }

    func testNoCopilotNoChange() throws {
        installer.hooksURL = root.appendingPathComponent("absent/hooks/wingmirror.json")
        XCTAssertFalse(installer.copilotPresent)
        XCTAssertThrowsError(try installer.install()) { error in
            XCTAssertTrue("\(error)".contains("does not seem to be set up"), "\(error)")
        }
        XCTAssertFalse(try installer.uninstall())
        installer.refreshScript()
        XCTAssertFalse(exists(root.appendingPathComponent("absent")))
        XCTAssertFalse(exists(installer.scriptURL))
        XCTAssertFalse(exists(installer.stateURL))
    }

    func testTheHomeFolderCanBeMoved() throws {
        let user = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(CopilotInstaller.standard(environment: [:]).hooksURL.path, user.appendingPathComponent(".copilot/hooks/wingmirror.json").path)
        XCTAssertEqual(CopilotInstaller.standard(environment: ["COPILOT_HOME": ""]).hooksURL.path, user.appendingPathComponent(".copilot/hooks/wingmirror.json").path)
        XCTAssertEqual(CopilotInstaller.standard(environment: ["COPILOT_HOME": "/Volumes/Work/copilot"]).hooksURL.path, "/Volumes/Work/copilot/hooks/wingmirror.json")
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
        for path in CopilotInstaller.events.map(\.path) + ["permission", "tool-start", "../../api/state", ""] {
            let started = Date()
            let result = try shell([installer.scriptURL.path, path], input: "{\"session_id\":\"s\"}", port: "9")
            XCTAssertEqual(result.status, 0, path)
            XCTAssertEqual(result.output, "", path)
            XCTAssertLessThan(Date().timeIntervalSince(started), 1.0, path)
        }
        // A port that is not a number is not put into an address.
        let result = try shell([installer.scriptURL.path, "turn"], input: "{}", port: "9@example.com")
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "")
    }

    func testTheInstalledCommandsReportASessionToTheBusAndPrintNothing() async throws {
        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }

        _ = try installer.install()
        let after = try file()
        func run(_ event: String, _ input: String) throws {
            let command = try XCTUnwrap(entries(after, event).first?["bash"] as? String)
            let result = try shell(["-c", command], input: input, port: "\(port)")
            XCTAssertEqual(result.status, 0, event)
            // Copilot reads what a hook prints as its answer.
            XCTAssertEqual(result.output, "", event)
        }
        func session() async throws -> [String: Any]? {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
            return ((try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))["sessions"] as? [[String: Any]])?.first
        }

        try run("SessionStart", #"{"hook_event_name":"SessionStart","session_id":"script-1","timestamp":"2026-11-17T09:30:00.000Z","cwd":"/Users/example/code/sync","source":"startup"}"#)
        var found = try await session()
        XCTAssertEqual(found?["id"] as? String, "script-1")
        XCTAssertEqual(found?["agent"] as? String, "copilot")
        XCTAssertEqual(found?["state"] as? String, "idle")

        try run("notification", #"{"sessionId":"script-1","timestamp":1794907800000,"cwd":"/Users/example/code/sync","hook_event_name":"Notification","message":"Copilot wants to run a command","title":"Permission needed","notification_type":"permission_prompt"}"#)
        found = try await session()
        XCTAssertEqual(found?["state"] as? String, "waiting_permission")

        try run("SessionEnd", #"{"hook_event_name":"SessionEnd","session_id":"script-1","timestamp":"2026-11-17T09:31:00.000Z","cwd":"/Users/example/code/sync","reason":"user_exit"}"#)
        found = try await session()
        XCTAssertNil(found)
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

    func testThePermissionHookIsWrittenOnlyWhenAskedFor() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-copilot-\(UUID().uuidString)")
        let support = home.appendingPathComponent("support")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".copilot"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        var installer = CopilotInstaller(hooksURL: home.appendingPathComponent(".copilot/hooks/wingmirror.json"), supportDirectory: support)
        _ = try installer.install()
        XCTAssertTrue(installer.status().current)

        // Switched on, the file as it stands is out of date until it is written again.
        installer.asksBeforeRisky = true
        XCTAssertFalse(installer.status().current)
        _ = try installer.install()
        XCTAssertTrue(installer.status().current)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.hooksURL)) as? [String: Any])
        let hooks = try XCTUnwrap(written["hooks"] as? [String: Any])
        let entry = try XCTUnwrap((hooks["permissionRequest"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["timeoutSec"] as? Int, 300)
        XCTAssertTrue((entry["bash"] as? String)?.hasSuffix(" permission") == true)
        XCTAssertNil(hooks["preToolUse"])
        XCTAssertNil(hooks["PreToolUse"])
    }
}
