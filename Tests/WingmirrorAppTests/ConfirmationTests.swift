import XCTest
@testable import Wingmirror

final class ConfirmationTests: XCTestCase {
    private let all: [Confirmation] = [
        .disconnectClaude(settings: "~/.claude/settings.json"),
        .disconnectCodex(hooks: "~/.codex/hooks.json", config: "~/.codex/config.toml"),
        .disconnectCopilot(file: "~/.copilot/hooks/wingmirror.json"),
        .disconnectCursor(file: "~/.cursor/hooks.json", kept: "~/Library/Application Support/Wingmirror/hooks"),
        .removeLogo,
        .importLayout(from: "Wingmirror Layout.json", previous: "~/Library/Application Support/Wingmirror/layout.previous.json"),
        .resetPicture,
        .disconnectShopify(name: "Demo Store", domain: "demo-store.myshopify.com"),
    ]

    func testNothingIsDoneUnlessTheAnswerIsYes() {
        for question in all {
            var asked: [Confirmation] = [], done = 0
            XCTAssertFalse(question.run(ask: { asked.append($0); return false }, then: { done += 1 }))
            XCTAssertEqual(done, 0, question.title)
            XCTAssertEqual(asked, [question])
            XCTAssertTrue(question.run(ask: { _ in true }, then: { done += 1 }))
            XCTAssertEqual(done, 1, question.title)
        }
    }

    func testEachIsAQuestionWithItsOwnWordToGoAhead() {
        for question in all {
            XCTAssertTrue(question.title.hasSuffix("?"), question.title)
            XCTAssertFalse(question.detail.isEmpty)
            XCTAssertFalse(["", "OK", "Yes", "Cancel"].contains(question.proceed), question.title)
        }
    }

    func testDisconnectingSaysWhichFileAndWhereItsBackupGoes() {
        let claude = Confirmation.disconnectClaude(settings: "~/.claude/settings.json")
        XCTAssertTrue(claude.detail.contains("~/.claude/settings.json"))
        XCTAssertTrue(claude.detail.contains("kept beside it, with .wingmirror-backup and the date and time added to its name"))

        let cursor = Confirmation.disconnectCursor(file: "~/.cursor/hooks.json", kept: "~/Library/Application Support/Wingmirror/hooks")
        XCTAssertTrue(cursor.detail.contains("~/.cursor/hooks.json"))
        XCTAssertTrue(cursor.detail.contains("~/Library/Application Support/Wingmirror/hooks"))

        // Copilot's file is the app's own: it is deleted, and no backup is promised.
        let copilot = Confirmation.disconnectCopilot(file: "~/.copilot/hooks/wingmirror.json")
        XCTAssertTrue(copilot.detail.contains("~/.copilot/hooks/wingmirror.json is deleted"))
        XCTAssertTrue(copilot.detail.contains("no copy is kept"))
        XCTAssertFalse(copilot.detail.contains("backup"))
    }

    func testCodexIsDescribedByWhatIsConnected() {
        let both = Confirmation.disconnectCodex(hooks: "~/.codex/hooks.json", config: "~/.codex/config.toml").detail
        XCTAssertTrue(both.contains("~/.codex/hooks.json") && both.contains("~/.codex/config.toml") && both.contains("A backup of each file"))
        let hooksOnly = Confirmation.disconnectCodex(hooks: "~/.codex/hooks.json", config: nil).detail
        XCTAssertTrue(hooksOnly.contains("A backup of the file"))
        XCTAssertFalse(hooksOnly.contains("notify"))
        let oldWay = Confirmation.disconnectCodex(hooks: nil, config: "~/.codex/config.toml").detail
        XCTAssertTrue(oldWay.contains("notify") && oldWay.contains("A backup of the file"))
        XCTAssertFalse(oldWay.contains("hooks.json"))
        XCTAssertFalse(Confirmation.disconnectCodex(hooks: nil, config: nil).detail.contains("backup"))
    }

    func testImportSaysWhereTheReplacedLayoutGoesOrThatItIsNotKept() {
        let kept = Confirmation.importLayout(from: "Mine.json", previous: "~/Library/Application Support/Wingmirror/layout.previous.json").detail
        XCTAssertTrue(kept.contains("“Mine.json”"))
        XCTAssertTrue(kept.contains("is kept as ~/Library/Application Support/Wingmirror/layout.previous.json"))
        XCTAssertTrue(Confirmation.importLayout(from: "Mine.json", previous: nil).detail.contains("is not kept"))
    }

    func testOnlyTheLiveAppKeepsTheReplacedLayout() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        XCTAssertEqual(AppDelegate.previousLayoutFile(port: 7317, snapshot: false, home: home)?.path, "/Users/someone/Library/Application Support/Wingmirror/layout.previous.json")
        XCTAssertNil(AppDelegate.previousLayoutFile(port: 7317, snapshot: true, home: home))
        XCTAssertNil(AppDelegate.previousLayoutFile(port: 7403, snapshot: false, home: home))
    }

    func testTheReplacedLayoutIsWrittenWholeAndOverAnEarlierCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-app-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("inner/layout.previous.json")
        let first: [String: Any] = ["pages": [["name": "Agents", "widgets": [["widget": "agents", "settings": ["remembered": ["order": ["a", "b"]]]]]]], "look": ["theme": "midnight"]]
        XCTAssertNil(AppDelegate.keep(first, at: file))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary, first as NSDictionary)
        let second: [String: Any] = ["pages": [Any]()]
        XCTAssertNil(AppDelegate.keep(second, at: file))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary, second as NSDictionary)
    }

    /// An exported layout is for another Mac, so what a widget remembered of this one's
    /// projects is left out wherever the widget is placed, the ambient page included.
    func testAnExportedLayoutLeavesOutWhatWidgetsRemembered() throws {
        let agents: [String: Any] = ["widget": "agents", "col": 0, "row": 0, "cols": 12, "rows": 8,
                                     "settings": ["columns": 4, "remembered": ["order": ["claude/storefront", "codex/stock-sync"]]]]
        let clock: [String: Any] = ["widget": "clock", "col": 12, "row": 0, "cols": 4, "rows": 4, "settings": ["seconds": true]]
        let layout: [String: Any] = ["grid": 24, "look": ["theme": "midnight"],
                                     "pages": [["id": "agents", "name": "Agents", "widgets": [agents, clock]]],
                                     "ambient": ["widgets": [agents, clock]]]
        let out = AppDelegate.forExport(layout)
        func settings(_ page: Any?) -> [[String: Any]] { (((page as? [String: Any])?["widgets"] as? [[String: Any]]) ?? []).compactMap { $0["settings"] as? [String: Any] } }
        for page in [(out["pages"] as? [Any])?.first, out["ambient"]] {
            let kept = settings(page)
            XCTAssertEqual(kept.count, 2)
            XCTAssertNil(kept[0]["remembered"])
            XCTAssertEqual(kept[0]["columns"] as? Int, 4, "every other setting stays")
            XCTAssertEqual(kept[1]["seconds"] as? Bool, true)
        }
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: out), as: UTF8.self).contains("storefront"))
        XCTAssertEqual((out["look"] as? [String: String])?["theme"], "midnight")
        // A layout that never arranged the ambient page gains no key for it.
        XCTAssertNil(AppDelegate.forExport(["grid": 24, "pages": []])["ambient"])
    }

    func testAFolderThatCannotBeMadeIsReportedNotThrown() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-app-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A file stands where the folder would have to be.
        try Data().write(to: folder.appendingPathComponent("blocked"))
        XCTAssertNotNil(AppDelegate.keep(["pages": [Any]()], at: folder.appendingPathComponent("blocked/layout.previous.json")))
    }
}
