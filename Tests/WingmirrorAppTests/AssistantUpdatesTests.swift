import AppKit
import SwiftUI
import XCTest
import WingmirrorBus
import WingmirrorHooks
@testable import Wingmirror

final class AssistantUpdatesTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testOnlyFixedShortcutsCanBeRestoredAndOnlyInTheLiveApp() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let options = AppOptions(port: RunMode.livePort)
        XCTAssertEqual(AssistantShortcut.selected(for: options, defaults: defaults), [])
        defaults.set(["duet", "duet", "/bin/sh", "https://example.com"], forKey: AssistantShortcut.key)
        XCTAssertEqual(AssistantShortcut.selected(for: options, defaults: defaults), [.duet])
        XCTAssertEqual(AssistantShortcut.selected(for: AppOptions(port: 7399), defaults: defaults), [])
        XCTAssertEqual(AssistantShortcut.selected(for: AppOptions(port: 7317, demo: true), defaults: defaults), [])
        XCTAssertTrue(AssistantShortcut.allCases.compactMap(\.action).allSatisfy { $0.kind == .open })
        XCTAssertEqual(AssistantShortcut.duet.destination { _ in false }, "https://claude.ai/duet")
        XCTAssertEqual(AssistantShortcut.duet.destination { _ in true }, "/Applications/Claude Duet.app")
        XCTAssertEqual(AssistantShortcut.grokBot.destination { $0.hasPrefix("~") }, "~/Applications/Grok Bot.app")
        XCTAssertNil(AssistantShortcut.grokBot.destination { _ in false })
    }

    func testOwnerActionsRetainPriorityAndGridLimits() throws {
        let shortcut = try XCTUnwrap(AssistantShortcut.duet.action)
        func entry(_ id: String) -> OwnerActions.Action {
            .init(id: id, label: "Custom", icon: nil, accent: false, confirm: true, kind: .shortcut, value: "Example", limit: 3)
        }
        let owned = [entry(shortcut.id)]
        let merged = OwnerActions.combined(owned, [shortcut])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.value, "Example")
        XCTAssertEqual(merged.first?.confirm, true)
        let full = (0..<OwnerActions.most).map { entry("id-\($0)") }
        XCTAssertEqual(OwnerActions.combined(full, [shortcut]).map(\.id), full.map(\.id))
        XCTAssertEqual(OwnerActions.combined(Array(full.dropLast()), [shortcut]).last?.id, shortcut.id)
    }

    func testChangingShortcutsPublishesOnlyTheButtonAndKeepsActionFileErrors() async throws {
        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }
        guard port != RunMode.livePort else { return XCTFail("Requires a spare port") }
        let root = try folder()
        let file = root.appendingPathComponent("actions.json")
        let fixture = Data(#"{"actions":"broken"}"#.utf8)
        try fixture.write(to: file)
        let grid = OwnerActions(folder: root) { _ in XCTFail("The shortcut must never run") }
        grid.attach(to: bus)
        for enabled in [true, false] {
            grid.setAssistantShortcuts(enabled ? [.duet] : [])
            let (data, _) = try await OwnRequests.session.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
            let state = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let extras = try XCTUnwrap(state["extras"] as? [String: Any])
            let value = try XCTUnwrap(extras["grid"] as? [String: Any])
            let actions = try XCTUnwrap(value["actions"] as? [[String: Any]])
            XCTAssertEqual(actions.compactMap { $0["id"] as? String }, enabled ? ["wm-open-duet"] : [])
            XCTAssertNil(actions.first?["open"])
            XCTAssertNil(actions.first?["value"])
            XCTAssertNotNil(value["problem"] as? String)
            XCTAssertEqual(try Data(contentsOf: file), fixture)
        }
        XCTAssertEqual(grid.run("wm-open-duet"), "unknown_action")
    }

    func testMessagesAgainstAnIsolatedPanel() async throws {
        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }
        guard port != RunMode.livePort else { return XCTFail("Requires a spare port") }
        let root = try folder()
        let skill = AssistantProgressSkill(home: root)
        try skill.install()
        try Data("url = http://127.0.0.1:0/".utf8).write(to: root.appendingPathComponent(".curlrc"))
        func run(_ args: [String], portValue: String? = nil) throws -> Int32 {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = [skill.destination.appendingPathComponent("scripts/progress.sh").path] + args
            task.environment = ["WINGMIRROR_PORT": portValue ?? String(port), "HOME": root.path, "http_proxy": "http://127.0.0.1:0"]
            task.standardError = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus
        }
        func cards() async throws -> [[String: Any]] {
            let (data, _) = try await OwnRequests.session.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
            let state = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            for key in ["sessions", "pending"] { XCTAssertEqual((state[key] as? [Any])?.count, 0) }
            return try XCTUnwrap(state["cards"] as? [[String: Any]])
        }
        for bad in [["dot", "bad/job", "done"], ["dot", "a\nb", "working"], ["dot", "x", "done", "5"],
                    ["dot", "x", "working", "100"], ["dot", "x", "working", "06"], ["dot", "x", "working", "5e1"],
                    ["dot", "x", "allow"], ["dot/../other", "x", "working"], ["dot", String(repeating: "x", count: 33), "done"]] {
            XCTAssertEqual(try run(bad), 2)
        }
        for badPort in ["", "0", "70000", "1@host", "8080/path", "-1"] {
            XCTAssertEqual(try run(["dot", "job", "working"], portValue: badPort), 2)
        }
        XCTAssertTrue(AssistantSample.send(port: port))
        var messages = try await cards()
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?["title"] as? String, "Sample update")
        XCTAssertEqual(try run(["dot", "panel-test", "clear"]), 0)
        for name in ["dot", "duet", "grok-bot"] {
            XCTAssertEqual(try run([name, "job", "working", "25"]), 0)
            XCTAssertEqual(try run([name, "job", "working", "50"]), 0)
        }
        messages = try await cards()
        XCTAssertEqual(Set(messages.compactMap { $0["id"] as? String }), ["dot/wm-job", "duet/wm-job", "grok-bot/wm-job"])
        XCTAssertTrue(messages.allSatisfy { $0["progress"] as? Int == 50 && $0["session_id"] is NSNull })
        XCTAssertEqual(try run(["dot", "job", "done"]), 0)
        XCTAssertEqual(try run(["duet", "job", "stopped"]), 0)
        XCTAssertEqual(try run(["grok-bot", "job", "needs-input"]), 0)
        messages = try await cards()
        XCTAssertEqual(Set(messages.compactMap { $0["title"] as? String }), ["Done · job", "Stopped · job", "Needs input · job"])
        XCTAssertEqual(messages.compactMap { $0["progress"] as? Int }, [100])
        XCTAssertEqual(try run(["dot", "job", "clear"]), 0)
        messages = try await cards()
        XCTAssertEqual(messages.count, 2)
        XCTAssertFalse(messages.contains { $0["agent"] as? String == "dot" })
    }

    @MainActor func testWindowFitsSmallAndLargeDisplays() throws {
        let skill = AssistantProgressSkill(home: try folder())
        for installed in [false, true] {
            if installed { try skill.install() }
            for height in [CGFloat(480), 900] {
                let view = NSHostingView(rootView: AssistantUpdatesView(skill: skill, screenHeight: height, choices: [.duet], save: { _ in }, done: {}))
                XCTAssertEqual(view.fittingSize.width, AssistantUpdatesView.width)
                XCTAssertLessThanOrEqual(view.fittingSize.height, height)
                guard let folder = pictureFolder else { continue }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                view.appearance = NSAppearance(named: .darkAqua)
                view.frame = NSRect(origin: .zero, size: view.fittingSize)
                let holder = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                holder.contentView = view
                view.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let name = "assistant-updates-\(installed ? "installed" : "new")-\(Int(height)).png"
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name))
            }
        }
    }
}
