import WebKit
import XCTest
@testable import WingmirrorBus
@testable import WingmirrorPanel

extension WidgetGrantTests {
    func testUnreadableAndOversizedAssetsCannotBeSkipped() async throws {
        let home = folder.appendingPathComponent("mine")
        let file = home.appendingPathComponent("asset")
        try Data([42]).write(to: file)
        try await settle()
        let grant = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["resolve_pending"]], token: token)
        XCTAssertEqual(grant.status, 200)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertTrue(WidgetKit.validate(home).contains { $0.level == .error })
        try await settle()
        let response = try await send("GET", "/widgets/mine/index.html")
        XCTAssertEqual(response.status, 404)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try await settle()
        let restored = try await mine()
        XCTAssertEqual(restored["granted"] as? [String], [])
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 32 * 1024 * 1024)
        try handle.close()
        XCTAssertTrue(WidgetKit.validate(home).contains { $0.message.contains("32 MiB") })
    }

    /// An old on-disk grant can outlive a failed write. Simulate its return
    /// before relaunch and use an isolated preferences domain for the fallback.
    func testFailedRevocationSurvivesRestartWithStaleFile() throws {
        let suite = "WingmirrorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let parent = folder.appendingPathComponent("settings")
        let url = parent.appendingPathComponent("grants.json")
        var grants = WidgetGrants(url: url, defaults: defaults)
        XCTAssertTrue(grants.set("mine", revision: "one", actions: ["set_display"]))
        let stale = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: parent)
        try Data().write(to: parent)
        XCTAssertFalse(grants.set("mine", revision: "one", actions: []))
        XCTAssertTrue(grants.needsRetry)
        try FileManager.default.removeItem(at: parent)
        try SettingsStore.write(stale, to: url)
        var restarted = WidgetGrants(url: url, defaults: defaults)
        XCTAssertEqual(restarted.allowed("mine", revision: "one"), [])
        restarted.retry()
        XCTAssertFalse(restarted.needsRetry)
        XCTAssertEqual(WidgetGrants(url: url, defaults: nil).allowed("mine", revision: "one"), [])
    }

    @MainActor
    func testChangedWidgetLosesAccessWhileLayoutEditorKeepsItsOldFrame() async throws {
        // Install a tiny widget whose only action changes the bus's in-memory display.
        bus.stop()
        let home = folder.appendingPathComponent("mine")
        try rewriteManifest(home) { $0["actions"] = ["set_display"] }
        let page = """
        <!doctype html><link rel="stylesheet" href="/web/tokens.css">
        <script src="/web/sdk/wm.js"></script><script>
        wm.ready().then(() => parent.postMessage({ widgetReady: true }, "*"));
        window.addEventListener("message", async event => {
          if (!event.data?.testBrightness) return;
          try {
            await wm.action("set_display", { brightness: event.data.testBrightness });
            parent.postMessage({ result: "ok" }, "*");
          } catch (e) { parent.postMessage({ result: e.message }, "*"); }
        });
        </script>
        """
        try Data(page.utf8).write(to: home.appendingPathComponent("index.html"))
        try start()
        let allowed = try await send("PUT", "/api/widgets/mine/grants", ["actions": ["set_display"]], token: token)
        XCTAssertEqual(allowed.status, 200)
        let slot: [String: Any] = ["widget": "mine", "col": 0, "row": 0, "cols": 8, "rows": 4]
        let layout = try await send("PUT", "/api/layout", ["grid": 24, "pages": [["id": "desk", "name": "Desk", "widgets": [slot]]]])
        XCTAssertEqual(layout.status, 200)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.addEventListener('message', e => { if (e.data?.widgetReady) window.readyFrame = e.source; })",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2560, height: 720), configuration: configuration)
        web.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!))
        func waitFor(_ expression: String) async throws -> Bool {
            for _ in 0..<200 {
                if !web.isLoading, try await web.evaluateJavaScript(expression) as? Bool == true { return true }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            return false
        }
        guard try await waitFor("!!window.readyFrame && document.querySelector('#grid iframe[data-widget=mine]')?.contentWindow === readyFrame") else {
            return XCTFail("The custom widget did not load")
        }
        _ = try await web.evaluateJavaScript("""
            window.original = document.querySelector('#grid iframe[data-widget=mine]');
            window.addEventListener("message", e => {
              if (e.source === original.contentWindow && e.data?.result) window.reply = e.data.result;
            });
            original.contentWindow.postMessage({ testBrightness: 64 }, "*");
            """)
        guard try await waitFor("window.reply === 'ok'") else { return XCTFail("The initial grant did not work") }
        let before = try await send("GET", "/api/display")
        XCTAssertEqual(before.json["brightness"] as? Int, 64)
        _ = try await web.evaluateJavaScript("window.wingmirror.editLayout(); true")
        try Data("changed".utf8).write(to: home.appendingPathComponent("asset"))
        guard try await waitFor("wingmirrorHost.manifests.get('mine')?.granted.length === 0") else {
            return XCTFail("The open editor missed the updated permissions")
        }
        let stillThere = try await web.evaluateJavaScript("wingmirrorEditor.isOpen() && original.isConnected")
        XCTAssertEqual(stillThere as? Bool, true)
        _ = try await web.evaluateJavaScript("window.reply = ''; original.contentWindow.postMessage({ testBrightness: 20 }, '*')")
        let refused = try await waitFor("window.reply === 'not_allowed'")
        XCTAssertTrue(refused)
        let after = try await send("GET", "/api/display")
        XCTAssertEqual(after.json["brightness"] as? Int, 64)
    }
}
