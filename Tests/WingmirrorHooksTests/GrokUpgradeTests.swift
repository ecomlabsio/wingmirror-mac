import XCTest
@testable import WingmirrorHooks

final class GrokUpgradeTests: XCTestCase {
    private var root: URL!
    private var installer: GrokInstaller!

    // Exact first-preview bytes. This is test input only, never executed.
    private static let previousScript = Data(#"""
        #!/bin/sh
        # Grok Build also sends the prompt or tool arguments on stdin. Drain it without
        # storing or forwarding it. Only the three documented environment fields are needed.
        exec >/dev/null 2>&1
        /bin/cat >/dev/null

        case $GROK_HOOK_EVENT in
          SessionStart | UserPromptSubmit | PostToolUse | PostToolUseFailure | Stop | StopFailure | SessionEnd) ;;
          *) exit 0 ;;
        esac
        [ -n "$GROK_SESSION_ID" ] || exit 0
        port=${WINGMIRROR_PORT-7317}
        case $port in
          '' | *[!0123456789]* | ??????*) exit 0 ;;
        esac
        [ "$port" -gt 0 ] && [ "$port" -le 65535 ] || exit 0

        # The event name is from the fixed list above. Let plutil escape both free-form
        # values, including quotes, backslashes and newlines in a workspace name.
        printf '{"hookEventName":"%s"}' "$GROK_HOOK_EVENT" |
          /usr/bin/plutil -insert sessionId -string "$GROK_SESSION_ID" -o - - |
          /usr/bin/plutil -insert workspaceRoot -string "$GROK_WORKSPACE_ROOT" -o - - |
          /usr/bin/curl -q --noproxy '*' --silent --max-time 1 --output /dev/null \
            -H 'Content-Type: application/json' --data-binary @- \
            "http://127.0.0.1:$port/hooks/grok/status"

        # Never let a missing panel or an HTTP reply influence the prompt or a tool.
        exit 0

        """#.utf8)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Grok's first preview \(UUID().uuidString)")
        let folder = root.appendingPathComponent(".grok/hooks")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        installer = GrokInstaller(hooksURL: folder.appendingPathComponent("wingmirror.json"))
        // The old command included the absolute path to this particular installation.
        let command = "/bin/sh '" + installer.scriptURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let item: [String: Any] = ["type": "command", "command": command, "timeout": 2]
        let events = ["SessionStart", "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure", "SessionEnd"]
        let hooks = Dictionary(uniqueKeysWithValues: events.map { ($0, [["hooks": [item]]]) })
        var bytes = try JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        bytes.append(0x0a)
        try bytes.write(to: installer.hooksURL)
        XCTAssertEqual(Self.previousScript.count, 1177)
        try Self.previousScript.write(to: installer.scriptURL)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testUpgradeUpdatesBothFilesOnceAndCanRepairAPartialUpgrade() throws {
        let oldRegistration = try Data(contentsOf: installer.hooksURL)
        XCTAssertTrue(installer.status().installed)
        XCTAssertFalse(installer.status().current)
        XCTAssertTrue(try installer.install())
        let newRegistration = try Data(contentsOf: installer.hooksURL)
        let newHelper = try Data(contentsOf: installer.scriptURL)
        XCTAssertNotEqual(oldRegistration, newRegistration)
        XCTAssertNotEqual(Self.previousScript, newHelper)
        XCTAssertTrue(installer.status().current)
        XCTAssertFalse(try installer.install())

        try Self.previousScript.write(to: installer.scriptURL)
        XCTAssertFalse(installer.status().current)
        XCTAssertTrue(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), newHelper)
        try oldRegistration.write(to: installer.hooksURL)
        XCTAssertFalse(installer.status().current)
        XCTAssertTrue(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), newRegistration)
        XCTAssertFalse(try installer.install())
    }

    func testDisconnectOfOriginalPreviewRemovesOnlyItsTwoFiles() throws {
        let other = installer.hooksURL.deletingLastPathComponent().appendingPathComponent("personal.json")
        try Data("{}".utf8).write(to: other)
        XCTAssertTrue(try installer.uninstall())
        XCTAssertFalse(try installer.uninstall())
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.scriptURL.path))
        XCTAssertEqual(try Data(contentsOf: other), Data("{}".utf8))
    }

    func testPreviousFilesWithOneByteChangedAreProtected() throws {
        let original = try Data(contentsOf: installer.hooksURL)
        var registration = original
        registration[registration.count - 1] = 0x20
        try registration.write(to: installer.hooksURL)
        XCTAssertThrowsError(try installer.install())
        XCTAssertThrowsError(try installer.uninstall())
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), Self.previousScript)
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), registration)

        try original.write(to: installer.hooksURL)
        var helper = Self.previousScript
        helper[helper.count - 1] = 0x20
        try helper.write(to: installer.scriptURL)
        XCTAssertThrowsError(try installer.install())
        XCTAssertEqual(try Data(contentsOf: installer.hooksURL), original)
        XCTAssertTrue(try installer.uninstall())
        XCTAssertEqual(try Data(contentsOf: installer.scriptURL), helper)
    }
}
