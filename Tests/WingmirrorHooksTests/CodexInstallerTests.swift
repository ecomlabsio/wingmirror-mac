import XCTest
import WingmirrorBus
@testable import WingmirrorHooks

final class CodexInstallerTests: XCTestCase {
    var root: URL!
    var installer: CodexInstaller!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-codex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("codex"), withIntermediateDirectories: true)
        installer = CodexInstaller(configURL: root.appendingPathComponent("codex/config.toml"),
                                   supportDirectory: root.appendingPathComponent("Application Support/Wingmirror/hooks", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func write(_ text: String) throws { try Data(text.utf8).write(to: installer.configURL) }
    func config() throws -> String { try String(contentsOf: installer.configURL, encoding: .utf8) }
    func notify() throws -> [String]? { try CodexInstaller.findNotify(in: config())?.values }

    /// The shape of a real config: a notify program already set, with a space in its path, then tables.
    let existing = """
    model = "codex-1"
    model_reasoning_effort = "high"
    notify = [
        "/Users/example/.codex/computer-use/Codex Computer Use.app/Contents/MacOS/Client",
        "turn-ended",
    ]

    service_tier = "fast"

    [desktop]
    conversationDetailMode = "steps"

    [features]
    hooks = true

    """

    func testPutsTheShimFirstAndKeepsTheOriginalProgram() throws {
        try write(existing)
        let backup = try XCTUnwrap(try installer.install())
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), existing)
        XCTAssertEqual(try notify(), [installer.scriptURL.path, "/Users/example/.codex/computer-use/Codex Computer Use.app/Contents/MacOS/Client", "turn-ended"])
        XCTAssertTrue(installer.isInstalled)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installer.scriptURL.path))

        // Everything else in the file is byte for byte as it was.
        let after = try config()
        XCTAssertTrue(after.hasPrefix("model = \"codex-1\"\nmodel_reasoning_effort = \"high\"\nnotify = ["))
        XCTAssertTrue(after.hasSuffix("]\n\nservice_tier = \"fast\"\n\n[desktop]\nconversationDetailMode = \"steps\"\n\n[features]\nhooks = true\n"))
    }

    func testInstallTwiceChangesNothingTheSecondTime() throws {
        try write(existing)
        _ = try installer.install()
        let once = try config()
        XCTAssertNil(try installer.install())
        XCTAssertEqual(try config(), once)
    }

    func testUninstallPutsBackExactlyWhatWasThere() throws {
        try write(existing)
        _ = try installer.install()
        XCTAssertNotNil(try installer.uninstall())
        XCTAssertEqual(try config(), existing)
        XCTAssertFalse(installer.isInstalled)
        XCTAssertNil(try installer.uninstall(), "nothing to remove the second time")
    }

    func testAddsNotifyWhereThereWasNoneAndRemovesItAgain() throws {
        let plain = "model = \"codex-1\"\n\n[features]\nhooks = true\n"
        try write(plain)
        _ = try installer.install()
        XCTAssertEqual(try notify(), [installer.scriptURL.path])
        XCTAssertTrue(try config().hasPrefix("notify = ["), "top-level keys have to come before the first table")
        _ = try installer.uninstall()
        XCTAssertEqual(try config(), plain)
    }

    func testDisconnectKeepsNotifierEditsIncludingCommentsAndQuoting() throws {
        let original = "notify = [\n    '/bin/a', # works\n    \"argument\", \n]\n"
        try write(original)
        _ = try installer.install()
        let connected = try config()
        XCTAssertTrue(connected.contains("'/bin/a', # works"))
        try write(connected.replacingOccurrences(of: "'/bin/a', # works", with: "'/bin/b', # changed"))
        _ = try installer.uninstall()
        XCTAssertEqual(try config(), original.replacingOccurrences(of: "'/bin/a', # works", with: "'/bin/b', # changed"))
    }

    func testDisconnectNeverBringsBackANotifierTheOwnerRemoved() throws {
        try write(existing)
        _ = try installer.install()
        try write(CodexInstaller.render([installer.scriptURL.path]) + "\n")
        _ = try installer.uninstall()
        XCTAssertNil(try notify())
    }

    func testDisconnectWithAnEarlierInstallRestoresOriginalOnlyIfUnedited() throws {
        let original = "notify = ['a', 'b']\n"
        for first in ["a", "new"] {
            try write(original)
            _ = try installer.install()
            try write(CodexInstaller.render([installer.scriptURL.path, first, "b"]) + "\n")
            _ = try installer.uninstall()
            XCTAssertEqual(try notify(), [first, "b"])
            if first == "a" { XCTAssertEqual(try config(), original) }
        }
    }

    func testAnOriginallyEmptyNotifyArrayIsKept() throws {
        let original = "notify = [ # kept\n]\n"
        try write(original)
        _ = try installer.install()
        _ = try installer.uninstall()
        XCTAssertEqual(try config(), original)
    }

    func testReadsOtherWaysOfWritingTheList() throws {
        try write("notify = ['/usr/local/bin/notify', \"say \\\"done\\\"\"] # trailing comment\n[features]\n")
        XCTAssertEqual(try notify(), ["/usr/local/bin/notify", "say \"done\""])
        _ = try installer.install()
        XCTAssertEqual(try notify(), [installer.scriptURL.path, "/usr/local/bin/notify", "say \"done\""])
        _ = try installer.uninstall()
        XCTAssertEqual(try config(), "notify = ['/usr/local/bin/notify', \"say \\\"done\\\"\"] # trailing comment\n[features]\n")
    }

    func testIgnoresANotifyKeyInsideATable() throws {
        let nested = "model = \"codex-1\"\n\n[plugin]\nnotify = [\"/bin/other\"]\n"
        try write(nested)
        XCTAssertNil(try notify())
        _ = try installer.install()
        XCTAssertEqual(try notify(), [installer.scriptURL.path])
        XCTAssertTrue(try config().contains("[plugin]\nnotify = [\"/bin/other\"]\n"), "the table's own key is untouched")
    }

    func testRefusesANotifyItCannotRead() throws {
        for odd in ["notify = \"/bin/single\"\n", "notify = [1, 2]\n", "notify = [\"unclosed\n", "notify = [\"a\", [\"nested\"]]\n"] {
            try write(odd)
            XCTAssertThrowsError(try installer.install(), odd)
            XCTAssertEqual(try config(), odd)
        }
    }

    // MARK: what sits above notify

    func backups() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: installer.configURL.deletingLastPathComponent().path).filter { $0.contains("wingmirror-backup") }
    }

    func testFindsNotifyBelowALineThatStartsWithABracketInsideAList() throws {
        let nested = """
        model = "codex-1"
        sandbox_matrix = [
          [ "read", "write" ],
          [
            "network", # it's off by default
          ],
        ]
        notify = ["/usr/local/bin/notify"]

        [features]
        hooks = true

        """
        try write(nested)
        XCTAssertEqual(try notify(), ["/usr/local/bin/notify"])
        _ = try installer.install()
        XCTAssertEqual(try notify(), [installer.scriptURL.path, "/usr/local/bin/notify"])
        XCTAssertEqual(try config().components(separatedBy: "notify =").count, 2, "one notify key, not two")
        _ = try installer.uninstall()
        XCTAssertEqual(try config(), nested)
    }

    func testFindsNotifyBelowAMultiLineStringHoldingBracketLines() throws {
        for quotes in ["\"\"\"", "'''"] {
            let text = """
            model = "codex-1"
            instructions = \(quotes)
            Sections are written like this:
            [features]
            notify = ["/bin/not-this-one"]
            and a quote on its own \(quotes.prefix(2)) does not end it.
            \(quotes)
            notify = ["/usr/local/bin/notify"]

            [features]
            hooks = true

            """
            try write(text)
            XCTAssertEqual(try notify(), ["/usr/local/bin/notify"], quotes)
            _ = try installer.install()
            XCTAssertEqual(try notify(), [installer.scriptURL.path, "/usr/local/bin/notify"], quotes)
            XCTAssertTrue(try config().contains("notify = [\"/bin/not-this-one\"]\n"), "the text inside the string is untouched")
            XCTAssertFalse(try config().hasPrefix("notify"), "nothing was added at the top")
            _ = try installer.uninstall()
            XCTAssertEqual(try config(), text, quotes)
        }
    }

    func testKeepsWindowsLineEndings() throws {
        let lines = ["model = \"codex-1\"", "notify = [", "    \"/usr/local/bin/notify\",", "    \"turn-ended\",", "]", "", "[features]", "hooks = true", ""]
        let windows = lines.joined(separator: "\r\n")
        try write(windows)
        XCTAssertEqual(try notify(), ["/usr/local/bin/notify", "turn-ended"])
        _ = try installer.install()
        XCTAssertEqual(try notify(), [installer.scriptURL.path, "/usr/local/bin/notify", "turn-ended"])
        XCTAssertTrue(installer.isInstalled)
        let after = try config()
        XCTAssertEqual(after.components(separatedBy: "notify =").count, 2, "one notify key, not two")
        XCTAssertFalse(after.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "every line break is still CRLF")
        XCTAssertTrue(after.hasSuffix("]\r\n\r\n[features]\r\nhooks = true\r\n"))
        _ = try installer.uninstall()
        XCTAssertEqual(Data(try config().utf8), Data(windows.utf8))

        // With no notify to start with, the added lines are CRLF too and come out cleanly.
        let plain = "model = \"codex-1\"\r\n\r\n[features]\r\nhooks = true\r\n"
        try write(plain)
        _ = try installer.install()
        XCTAssertEqual(try notify(), [installer.scriptURL.path])
        XCTAssertFalse(try config().replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        _ = try installer.uninstall()
        XCTAssertEqual(Data(try config().utf8), Data(plain.utf8))
    }

    func testRefusesWhenTheTopOfTheFileCannotBeFollowed() throws {
        let unsure = [
            "model = \"codex-1\"\nprompt = \"\"\"\nnever closed\n\n[features]\nnotify = [\"/bin/a\"]\n",   // multi-line string left open
            "model = \"codex-1\nnotify = [\"/bin/a\"]\n",                                                   // string left open
            "roots = [\n  [\"a\"],\n\n[features]\nhooks = true\n",                                         // list left open
            "roots = [\"a\"]]\nnotify = [\"/bin/a\"]\n",                                                   // one bracket too many
            "roots = [\"a\"}\n[features]\n",                                                              // the wrong bracket
            "model\nnotify = [\"/bin/a\"]\n",                                                             // not a setting
            "model =\n[features]\n",                                                                     // no value
        ]
        for text in unsure {
            try write(text)
            XCTAssertThrowsError(try installer.install(), text) { error in
                guard case CodexInstaller.CodexError.unclearStructure = error else { return XCTFail("\(error) for \(text)") }
                XCTAssertTrue("\(error)".contains("nothing was changed"))
            }
            XCTAssertEqual(try config(), text)
            XCTAssertEqual(try backups(), [], "nothing is backed up when nothing is changed")
            XCTAssertFalse(FileManager.default.fileExists(atPath: installer.stateURL.path))
            XCTAssertFalse(installer.isInstalled)
        }
    }

    func testAQuotedOrDottedNotifyKeyIsNotAddedTo() throws {
        for text in ["\"notify\" = [\"/bin/a\"]\n", "notify.program = \"/bin/a\"\n"] {
            try write(text)
            if text.hasPrefix("notify.") {
                XCTAssertThrowsError(try installer.install(), text)
                XCTAssertEqual(try config(), text)
            } else {
                _ = try installer.install()
                XCTAssertEqual(try notify(), [installer.scriptURL.path, "/bin/a"])
                XCTAssertEqual(try config().components(separatedBy: "notify").count, 2 + 1, "the key and the script's own name, and no second key")
                _ = try installer.uninstall()
                XCTAssertEqual(try config(), text)
            }
        }
    }

    func testNoCodexNoChange() throws {
        XCTAssertFalse(installer.codexPresent)
        XCTAssertThrowsError(try installer.install())
        XCTAssertNil(try installer.uninstall())
    }

    // MARK: the shim

    func run(_ arguments: [String], port: UInt16) throws -> (output: String, status: Int32) {
        let process = Process()
        process.executableURL = installer.scriptURL
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["WINGMIRROR_PORT"] = String(port)
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        return (String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), process.terminationStatus)
    }

    func testShimForwardsTheEventAndHandsOverToTheOriginalProgram() async throws {
        try write(existing)
        _ = try installer.install()
        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }

        let event = "{\"type\":\"agent-turn-complete\",\"thread-id\":\"thread-1\",\"turn-id\":\"turn-1\",\"cwd\":\"/Users/example/code/sync\"}"
        // The original program here is echo, which shows exactly what it was handed.
        let result = try run(["/bin/echo", "turn-ended", event], port: port)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "turn-ended \(event)\n")

        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
        let sessions = (try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))["sessions"] as? [[String: Any]]
        XCTAssertEqual(sessions?.first?["id"] as? String, "thread-1")
        XCTAssertEqual(sessions?.first?["agent"] as? String, "codex")
        XCTAssertEqual(sessions?.first?["project"] as? String, "sync")
        XCTAssertEqual(sessions?.first?["state"] as? String, "completed")
    }

    func testShimAloneIsQuietWithTheBusDown() throws {
        try write("model = \"codex-1\"\n")
        _ = try installer.install()
        let started = Date()
        let result = try run(["{\"type\":\"agent-turn-complete\",\"thread-id\":\"t\"}"], port: 9)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0)
    }
}
