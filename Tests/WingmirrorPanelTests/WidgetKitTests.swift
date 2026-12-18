import XCTest
@testable import WingmirrorBus
@testable import WingmirrorPanel

final class WidgetKitTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-kit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func write(_ id: String, manifest: String, page: String? = "<link rel=\"stylesheet\" href=\"/web/tokens.css\"><script src=\"/web/sdk/wm.js\"></script>") throws -> URL {
        let home = folder.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: home.appendingPathComponent("manifest.json"))
        if let page { try Data(page.utf8).write(to: home.appendingPathComponent("index.html")) }
        return home
    }

    func errors(_ url: URL) -> [String] { WidgetKit.validate(url).filter { $0.level == .error }.map(\.message) }
    func warnings(_ url: URL) -> [String] { WidgetKit.validate(url).filter { $0.level == .warning }.map(\.message) }

    func testANewWidgetIsValidAsWritten() throws {
        let made = try WidgetKit.scaffold(id: "build-status", name: "Build Status", in: folder)
        XCTAssertEqual(WidgetKit.validate(made), [])
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: made.appendingPathComponent("manifest.json"))) as? [String: Any])
        XCTAssertEqual(manifest["id"] as? String, "build-status")
        XCTAssertEqual(manifest["name"] as? String, "Build Status")
        XCTAssertEqual(manifest["actions"] as? [String], [], "a new widget asks for nothing beyond the panel")
        XCTAssertEqual(manifest["network"] as? [String], [])
    }

    func testTheTopicsAWidgetMayListAreTheOnesThePanelHandsOut() throws {
        let host = try String(contentsOf: PanelResources.webRoot.appendingPathComponent("host.js"), encoding: .utf8)
        /// The names in the first list in the page's script that follows `opening`.
        func names(after opening: String) throws -> [String] {
            let rest = try XCTUnwrap(host.range(of: opening).map { host[$0.upperBound...] }, "host.js no longer has \(opening)")
            let list = rest[..<(try XCTUnwrap(rest.firstIndex(of: "]")))]
            return list.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
        }
        let fromTheBus = try names(after: "const TOPICS = [")
        let fromOutside = try names(after: "const EXTRA = [")
        XCTAssertEqual(Set(WidgetKit.topics), Set(fromTheBus + fromOutside), "a topic the kit accepts and the panel refuses, or the other way about")

        // What comes in the snapshot goes out again whenever it changes; the three the page
        // makes for itself are sent from where they change.
        let local = try names(after: "const LOCAL = [")
        XCTAssertEqual(Set(local), ["clock", "pages", "status"])
        XCTAssertTrue(Set(local).isSubset(of: fromTheBus))
        XCTAssertTrue(Set(fromTheBus).isDisjoint(with: fromOutside))
        for topic in local {
            XCTAssertTrue(host.contains("publish(\"\(topic)\")"), "\(topic) is never published")
        }
        XCTAssertTrue(host.contains("if (LOCAL.includes(topic)) return null;"))
        XCTAssertTrue(host.contains("frame.topics.set(message.topic, textFor(message.topic, frame))"))
        XCTAssertTrue(host.contains("for (const [topic, last] of frame.topics)"))
        XCTAssertTrue(host.contains("const text = textFor(topic, frame)"))
        XCTAssertTrue(host.contains("if (EXTRA.includes(topic)) return (snapshot.extras && snapshot.extras[topic])"))
        for topic in fromTheBus where !local.contains(topic) {
            XCTAssertTrue(host.contains("case \"\(topic)\": return snapshot.\(topic)"), "\(topic) is never read out of the snapshot")
        }

        let made = try write("everything", manifest: #"{"name":"Everything","version":"1.0.0","sizes":[[2,2]],"data":["connections","tally"]}"#)
        XCTAssertEqual(errors(made), [])
    }

    func testTheActionsAWidgetNeedsAGrantForAreTheOnesThePanelGuards() throws {
        let host = try String(contentsOf: PanelResources.webRoot.appendingPathComponent("host.js"), encoding: .utf8)
        let rest = try XCTUnwrap(host.range(of: "const GUARDED = [").map { host[$0.upperBound...] }, "host.js no longer has its list of guarded actions")
        let guarded = rest[..<(try XCTUnwrap(rest.firstIndex(of: "]")))].split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
        // The menu offers a grant for each action in the kit's list, and the panel refuses
        // without one by its own: an action in the second and not the first could never be allowed.
        XCTAssertEqual(Set(WidgetKit.guardedActions), Set(guarded), "an action the panel wants a grant for and the menu never offers, or the other way about")
        XCTAssertEqual(Set(WidgetKit.guardedActions), Set(Bus.guardedActions), "the bus keeps grants by a list of its own, which must be the same one")
        XCTAssertTrue(Set(WidgetKit.guardedActions).isSubset(of: Set(WidgetKit.actions)))
        for action in WidgetKit.actions + WidgetKit.builtInActions {
            XCTAssertTrue(host.contains("\n    \(action)(") || host.contains("\n    async \(action)("), "\(action) may be listed, and the panel has no such action")
        }
    }

    func testALeastSizeIsCheckedLikeTheSizes() throws {
        let made = try WidgetKit.scaffold(id: "stretchy", name: "Stretchy", in: folder)
        let file = made.appendingPathComponent("manifest.json")
        func with(_ least: Any) throws -> [String] {
            var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            manifest["min_size"] = least
            try JSONSerialization.data(withJSONObject: manifest).write(to: file)
            return errors(made)
        }
        XCTAssertEqual(try with([1.5, 1]), [], "halves are allowed")
        XCTAssertEqual(try with([2, 2]), [])
        XCTAssertEqual(try with([1.25, 1]).count, 1, "but nothing finer than a half")
        XCTAssertEqual(try with([13, 1]).count, 1)
        XCTAssertEqual(try with("small").count, 1)
    }

    func testNewRefusesABadIDAndAnExistingFolder() throws {
        XCTAssertThrowsError(try WidgetKit.scaffold(id: "Build Status", name: "x", in: folder))
        XCTAssertThrowsError(try WidgetKit.scaffold(id: "../escape", name: "x", in: folder))
        XCTAssertThrowsError(try WidgetKit.scaffold(id: "-rf", name: "x", in: folder), "an id must not read as an option")
        XCTAssertFalse(WidgetKit.isValidID("-leading"))
        XCTAssertTrue(WidgetKit.isValidID("trailing-"))
        XCTAssertTrue(WidgetKit.isValidID("in-the-middle"))
        _ = try WidgetKit.scaffold(id: "once", name: "Once", in: folder)
        XCTAssertThrowsError(try WidgetKit.scaffold(id: "once", name: "Twice", in: folder))
    }

    func testEveryBuiltInWidgetPassesItsOwnCheck() throws {
        let ids = try FileManager.default.contentsOfDirectory(atPath: PanelResources.widgetsRoot.path).sorted()
        XCTAssertEqual(ids, ["activity", "agents", "ambient", "approvals", "clock", "figures", "git", "grid", "messages", "panel", "quota", "rail", "shopify", "system", "tokens"])
        for id in ids where id != "rail" {
            XCTAssertEqual(errors(PanelResources.widgetsRoot.appendingPathComponent(id)), [], id)
        }
        // The rail sits in its own slot outside the grid, which no other widget may do.
        XCTAssertEqual(errors(PanelResources.widgetsRoot.appendingPathComponent("rail")), ["size 12 × 0 does not fit the 12 × 4 grid"])
    }

    func testManifestProblemsAreNamed() throws {
        XCTAssertEqual(errors(try write("no-manifest", manifest: "", page: nil).deletingLastPathComponent().appendingPathComponent("missing")), ["manifest.json is missing"])
        XCTAssertEqual(errors(try write("not-json", manifest: "{ nope")), ["manifest.json is not a JSON object"])

        let bad = try write("bad", manifest: #"""
        {"id":"other","sizes":[[13,1],[2,5],[3]],"data":["sessions","secrets"],"actions":["resolve_pending","format_disk"],
         "network":["https://api.example.com/v1","*.example.com","ok.example.com"],
         "settings":[{"key":"a","type":"toggle"},{"key":"a","type":"dial"},{"type":"text"},{"key":"b","type":"select"}]}
        """#)
        let found = errors(bad)
        for expected in ["manifest id \"other\" does not match the folder name \"bad\"", "manifest needs a name", "size 13 × 1 does not fit the 12 × 4 grid",
                         "size 2 × 5 does not fit the 12 × 4 grid", "each size is [columns, rows]", "network entry \"https://api.example.com/v1\" must be a bare host name such as api.example.com",
                         "network entry \"*.example.com\" must be a bare host name such as api.example.com", "setting \"a\" is listed twice", "every setting needs a key",
                         "setting \"b\" is a select and needs options"] {
            XCTAssertTrue(found.contains(expected), "missing: \(expected)\nfound: \(found)")
        }
        XCTAssertTrue(found.contains { $0.hasPrefix("unknown data topic \"secrets\"") })
        XCTAssertTrue(found.contains { $0.hasPrefix("unknown action \"format_disk\"") })
        XCTAssertFalse(found.contains { $0.contains("ok.example.com") })
        XCTAssertTrue(warnings(bad).contains { $0.hasPrefix("\"resolve_pending\" reaches outside the panel") }, "a guarded action is allowed, and flagged")
    }

    /// A setting may carry a line saying what it changes, which the settings area shows under it.
    func testASettingMaySayWhatItChanges() throws {
        let fine = try write("said", manifest: #"""
        {"id":"said","name":"Said","version":"1","sizes":[[2,2]],
         "settings":[{"key":"quick","type":"toggle","label":"Approve from the card","description":"One tap approves a change without opening it","default":false}]}
        """#)
        XCTAssertEqual(WidgetKit.validate(fine), [])
        let wrong = try write("said-wrong", manifest: #"""
        {"id":"said-wrong","name":"Said","version":"1","sizes":[[2,2]],
         "settings":[{"key":"a","type":"toggle","description":7,"default":false},
                     {"key":"b","type":"toggle","description":"This line goes on for a good deal longer than the panel has any room to show under a switch","default":false}]}
        """#)
        XCTAssertEqual(errors(wrong), ["setting \"a\" has a description that is not text"])
        XCTAssertTrue(warnings(wrong).contains { $0.hasPrefix("setting \"b\" has a description of") })
        let editor = try String(contentsOf: PanelResources.webRoot.appendingPathComponent("layout-editor.js"), encoding: .utf8)
        XCTAssertTrue(editor.contains("setting.description"), "the settings area shows it")
    }

    func testPageProblemsAreNamed() throws {
        let good = #"{"name":"X","version":"1","sizes":[[2,2]]}"#
        XCTAssertEqual(errors(try write("no-page", manifest: good, page: nil)), ["index.html is missing or not text"])
        XCTAssertEqual(errors(try write("no-sdk", manifest: good, page: "<p>hello</p>")), ["index.html must load the SDK: <script src=\"/web/sdk/wm.js\"></script>"])
        let remote = try write("remote", manifest: good, page: "<script src=\"https://cdn.example.com/chart.js\"></script><script src=\"/web/sdk/wm.js\"></script>")
        XCTAssertEqual(errors(remote), [])
        XCTAssertTrue(warnings(remote).contains { $0.contains("loads something from another site") })
        XCTAssertTrue(warnings(remote).contains { $0.contains("/web/tokens.css") })
    }

    func testPackMakesOneFileAndRefusesAnInvalidWidget() throws {
        let made = try WidgetKit.scaffold(id: "packed", name: "Packed", in: folder)
        let file = try WidgetKit.pack(made)
        XCTAssertEqual(file.lastPathComponent, "packed.wmwidget")
        let list = Process()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        list.arguments = ["-Z1", file.path]
        let pipe = Pipe()
        list.standardOutput = pipe
        try list.run()
        list.waitUntilExit()
        let names = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init).sorted()
        XCTAssertEqual(names, ["packed/", "packed/index.html", "packed/manifest.json"])

        let broken = try write("broken", manifest: #"{"name":"B"}"#)
        XCTAssertThrowsError(try WidgetKit.pack(broken))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("broken.wmwidget").path))
    }

    func testALinkInsideAWidgetIsAnError() throws {
        let made = try WidgetKit.scaffold(id: "linked", name: "Linked", in: folder)
        let secret = folder.appendingPathComponent("secret.txt")
        try Data("not the widget's".utf8).write(to: secret)
        let assets = made.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: assets.appendingPathComponent("notes.txt"), withDestinationURL: secret)
        XCTAssertEqual(errors(made), ["assets/notes.txt is a symbolic link; a widget's files must be in its own folder"])
        XCTAssertThrowsError(try WidgetKit.pack(made))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("linked.wmwidget").path))

        // Reached through a link, an ordinary widget is still an ordinary widget.
        let plain = try WidgetKit.scaffold(id: "plain", name: "Plain", in: folder)
        let elsewhere = folder.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let alias = elsewhere.appendingPathComponent("plain")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: plain)
        XCTAssertEqual(errors(alias), [])
    }
}

/// Grants: what one of the owner's widgets may do beyond the panel, and who may say so.
final class WidgetGrantTests: XCTestCase {
    var folder: URL!
    var bus: Bus!
    var port: UInt16 = 0
    let token = "test-token"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-grants-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = try WidgetKit.scaffold(id: "mine", name: "Mine", in: folder)
        try rewriteManifest(made) { $0["actions"] = ["resolve_pending", "show_page"] }
        try start()
    }

    override func tearDownWithError() throws {
        bus.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    func rewriteManifest(_ widget: URL, _ change: (inout [String: Any]) -> Void) throws {
        let url = widget.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        change(&manifest)
        try JSONSerialization.data(withJSONObject: manifest).write(to: url)
    }

    func start(grants: URL? = nil) throws {
        var config = BusConfig()
        config.port = 0
        config.builtInWidgetRoots = [PanelResources.widgetsRoot]
        config.webRoot = PanelResources.webRoot
        config.userWidgetRoots = [folder]
        config.adminToken = token
        config.widgetWatchSeconds = 0.05
        config.grantsURL = grants
        bus = Bus(config: config)
        port = try bus.start()
    }

    func send(_ method: String, _ path: String, _ body: [String: Any]? = nil, token: String? = nil) async throws -> (status: Int, json: [String: Any]) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        if let token { request.setValue(token, forHTTPHeaderField: "X-Wingmirror-Admin") }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:])
    }

    func mine() async throws -> [String: Any] {
        let widgets = try await send("GET", "/api/widgets").json["widgets"] as? [[String: Any]] ?? []
        return try XCTUnwrap(widgets.first { $0["id"] as? String == "mine" })
    }

    func version() async throws -> Int { try await send("GET", "/api/state").json["widgets_version"] as? Int ?? -1 }

    /// Waits for the watcher to have fingerprinted the folder.
    func settle() async throws { try await Task.sleep(nanoseconds: 300_000_000) }

    func testNothingIsGrantedUntilTheAppSaysSo() async throws {
        try await settle()
        let before = try await mine()
        XCTAssertEqual(before["built_in"] as? Bool, false)
        XCTAssertEqual(before["granted"] as? [String], [], "listing an action in the manifest is a request, not a grant")

        // The panel's page has no token, so it cannot grant, and neither can a guess.
        let noToken = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]])
        XCTAssertEqual(noToken.status, 403)
        let wrong = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: "guess")
        XCTAssertEqual(wrong.status, 403)
        let still = try await mine()
        XCTAssertEqual(still["granted"] as? [String], [])

        let granted = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        XCTAssertEqual(granted.status, 200)
        let after = try await mine()
        XCTAssertEqual(after["granted"] as? [String], ["resolve_pending"])
    }

    func testOnlyWhatWasAskedForAndOnlyGuardedActions() async throws {
        try await settle()
        // The widget never asked for the display, so it does not get it.
        let extra = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending", "set_display"]], token: token)
        XCTAssertEqual(extra.json["granted"] as? [String], ["resolve_pending"])
        let unknown = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["format_disk"]], token: token)
        XCTAssertEqual(unknown.status, 400)
        let builtIn = try await send("PUT", "/api/widgets/agents/grants", ["actions": ["resolve_pending"]], token: token)
        XCTAssertEqual(builtIn.status, 404, "built-in widgets are not granted things; they already have them")
        let missing = try await send("PUT", "/api/widgets/nope/grants", ["actions": []], token: token)
        XCTAssertEqual(missing.status, 404)
    }

    func testAnyChangeToTheWidgetCancelsItsGrantAndReloadsThePanel() async throws {
        try await settle()
        _ = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        let granted = try await mine()
        XCTAssertEqual(granted["granted"] as? [String], ["resolve_pending"])
        let before = try await version()

        // One byte added to the page.
        let page = folder.appendingPathComponent("mine/index.html")
        try (String(contentsOf: page, encoding: .utf8) + "\n").write(to: page, atomically: true, encoding: .utf8)
        try await settle()
        let after = try await mine()
        XCTAssertEqual(after["granted"] as? [String], [], "the widget is no longer the one that was approved")
        let later = try await version()
        XCTAssertGreaterThan(later, before, "and the panel is told to load its widgets again")
    }

    func testANewWidgetAppearsWithoutARestart() async throws {
        try await settle()
        let before = try await version()
        _ = try WidgetKit.scaffold(id: "second", name: "Second", in: folder)
        try await settle()
        let widgets = try await send("GET", "/api/widgets").json["widgets"] as? [[String: Any]] ?? []
        XCTAssertTrue(widgets.contains { $0["id"] as? String == "second" })
        let after = try await version()
        XCTAssertGreaterThan(after, before)
    }

    func testGrantsSurviveARestartOnlyForAnUnchangedWidget() async throws {
        bus.stop()
        let file = folder.appendingPathComponent("grants.json")
        try start(grants: file)
        try await settle()
        _ = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        bus.stop()

        try start(grants: file)
        try await settle()
        let kept = try await mine()
        XCTAssertEqual(kept["granted"] as? [String], ["resolve_pending"])
        bus.stop()

        try rewriteManifest(folder.appendingPathComponent("mine")) { $0["name"] = "Changed while the app was not running" }
        try start(grants: file)
        try await settle()
        let dropped = try await mine()
        XCTAssertEqual(dropped["granted"] as? [String], [])
    }
}

extension WidgetGrantTests {
    func testOversizeFolderAndInvalidCodeCannotKeepAnExistingGrant() async throws {
        let home = folder.appendingPathComponent("mine")
        let granted = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        XCTAssertEqual(granted.status, 200)
        let original = try await mine()
        let revision = try XCTUnwrap(original["revision"] as? String)
        let check = ["revision": revision, "action": "resolve_pending"]
        let allowed = try await send("POST", "/api/widgets/mine/check", check)
        XCTAssertEqual(allowed.status, 204)
        let extras = home.appendingPathComponent("extras")
        try FileManager.default.createDirectory(at: extras, withIntermediateDirectories: true)
        for i in 0..<499 { try Data().write(to: extras.appendingPathComponent("z\(i)")) }
        XCTAssertTrue(WidgetKit.validate(home).contains { $0.message.contains("500 files") })
        for _ in 0..<80 {
            if try await send("POST", "/api/widgets/mine/check", check).status == 403 { break }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        let refused = try await send("POST", "/api/widgets/mine/check", check)
        XCTAssertEqual(refused.status, 403)
        let hidden = try await send("GET", "/widgets/mine/index.html")
        XCTAssertEqual(hidden.status, 404)
        try FileManager.default.removeItem(at: extras)
        try await settle()
        let back = try await mine()
        XCTAssertEqual(back["granted"] as? [String], [])
    }

    func testLinkedAssetAndInvalidNetworkHostPreventLoading() async throws {
        let home = folder.appendingPathComponent("mine")
        let asset = home.appendingPathComponent("nested")
        try FileManager.default.createSymbolicLink(at: asset, withDestinationURL: folder)
        try await settle()
        let denied = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        XCTAssertEqual(denied.status, 404)
        try FileManager.default.removeItem(at: asset)
        try rewriteManifest(home) { $0["network"] = ["not a host"] }
        try await settle()
        let stillUnavailable = try await send("GET", "/widgets/mine/index.html")
        XCTAssertEqual(stillUnavailable.status, 404)
    }

    func testARevokedOrReplacedFrameLosesAuthorityBeforeRedraw() async throws {
        let original = try await mine()
        let revision = try XCTUnwrap(original["revision"] as? String)
        let check = ["revision": revision, "action": "resolve_pending"]
        let grant: [String: Any] = ["actions": ["resolve_pending"], "revision": revision]
        _ = try await send("PUT", "/api/widgets/mine/grants", grant, token: token)
        _ = try await send("PUT", "/api/widgets/mine/grants", ["actions": []], token: token)
        let blocked = try await send("POST", "/api/widgets/mine/check", check)
        XCTAssertEqual(blocked.status, 403)
        try rewriteManifest(folder.appendingPathComponent("mine")) { $0["name"] = "Changed" }
        try await settle()
        let staleMenu = try await send("PUT", "/api/widgets/mine/grants", grant, token: token)
        XCTAssertEqual(staleMenu.status, 409)
        _ = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        let staleFrame = try await send("POST", "/api/widgets/mine/check", check)
        XCTAssertEqual(staleFrame.status, 403)
    }

    func testFailedGrantDoesNotEnableAnythingAndRevocationIsRetried() async throws {
        bus.stop()
        let blocked = folder.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let file = blocked.appendingPathComponent("grants.json")
        try start(grants: file)
        let failed = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        XCTAssertEqual(failed.status, 500)
        let widget = try await mine()
        XCTAssertEqual(widget["granted"] as? [String], [])
        try FileManager.default.removeItem(at: blocked)
        let success = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        XCTAssertEqual(success.status, 200)
        try FileManager.default.removeItem(at: blocked)
        try Data().write(to: blocked)
        let removed = try await send("PUT", "/api/widgets/mine/grants", ["actions": []], token: token)
        XCTAssertEqual(removed.status, 500)
        let after = try await mine()
        XCTAssertEqual(after["granted"] as? [String], [])
        try FileManager.default.removeItem(at: blocked)
        bus.stop()
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        XCTAssertEqual(saved?.count, 0)
    }
}
