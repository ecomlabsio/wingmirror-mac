import WebKit
import XCTest

extension PanelServingTests {
    /// Give the test bus a session of its own. Even with an accessible bus, Demo should only
    /// load the packaged widgets and should answer its own requests inside the page.
    @MainActor
    func testDemoAnswersStayInThePanel() async throws {
        let root = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        var request = URLRequest(url: root.appendingPathComponent("hooks/claude/statusline"))
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"session_id":"bus-only","cwd":"/tmp/bus-only"}"#.utf8)
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.wingmirrorDemoMode = true;
            window.wingmirrorQuiet = true;
            window.probe = { calls: [], answers: false, cleared: false };
            const fetchResource = window.fetch.bind(window);
            window.fetch = (resource, options) => {
              const request = new Request(resource, options);
              const path = new URL(request.url).pathname;
              probe.calls.push(request.method + " " + path);
              if (request.headers.has("X-Wingmirror-Panel")) probe.error = "Panel credentials in Demo";
              return fetchResource(request);
            };
            window.WebSocket = class {
              constructor() { probe.error = "Demo opened a live stream"; throw Error(probe.error); }
            };
            window.addEventListener("message", event => {
              if (event.source === document.querySelector('#grid iframe[data-widget="agents"]')?.contentWindow)
                Object.assign(probe, event.data?.demoReport);
            });
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        // Exercise the same isolated frame and SDK that the Approve and choice buttons use.
        // Record the first delivery as well as subsequent snapshots, so even a brief leak fails.
        configuration.userContentController.addUserScript(WKUserScript(source: """
            if (location.pathname === "/widgets/agents/index.html") {
              const report = demoReport => parent.postMessage({ demoReport }, "*");
              let requests;
              wm.ready().then(() => wm.subscribe("sessions", sessions => {
                if (JSON.stringify(sessions).includes("bus-only") || sessions.some(s => s.icon))
                  report({ error: "A live session or custom icon reached the widget" });
                if (requests) {
                  if (!sessions.some(s => requests.includes(s.pending_action?.id))) report({ cleared: true });
                  return;
                }
                const approval = sessions.find(s => s.state === "waiting_permission")?.pending_action;
                const question = sessions.find(s => s.state === "needs_input")?.pending_action;
                if (sessions.length !== 6 || new Set(sessions.map(s => s.id)).size !== 6 ||
                    !approval?.id || !question?.id || !question.choices?.length)
                  return report({ error: "Expected six demo sessions, an approval and a question" });
                requests = [approval.id, question.id];
                Promise.all([
                  wm.action("resolve_pending", { id: approval.id, behavior: "allow" }),
                  wm.action("answer_pending", { id: question.id, index: 0 }),
                  wm.action("open_terminal", { session_id: sessions[0].id })
                    .then(() => report({ error: "Demo accepted a terminal action" }), () => {})
                ]).then(() => report({ answers: true })).catch(error => report({ error: String(error) }));
              }));
            }
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: false))

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2560, height: 720), configuration: configuration)
        web.load(URLRequest(url: root))
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript(
                "!!window.probe && !!(probe.error || (probe.answers && probe.cleared))"
            ) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let blocked = try await web.callAsyncJavaScript("""
            const actions = await Promise.allSettled([
              wingmirrorHost.display.set({ brightness: 12 }), wingmirrorHost.logo.choose()
            ]);
            return actions.every(action => action.status === "rejected");
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(blocked as? Bool, true, "Demo must not operate the display or open a file picker")
        let result = try await web.evaluateJavaScript("""
            ({ ...window.probe,
               builtIns: [...wingmirrorHost.manifests.values()].every(m => m.built_in === true),
               assets: performance.getEntriesByType("resource").map(r => new URL(r.name).pathname)
                 .filter(p => p === "/logo" || p.startsWith("/agent-icons/")) })
            """)
        let probe = try XCTUnwrap(result as? [String: Any])
        XCTAssertNil(probe["error"], "\(probe)")
        XCTAssertEqual(probe["calls"] as? [String], ["GET /api/widgets/demo"])
        XCTAssertEqual(probe["builtIns"] as? Bool, true)
        XCTAssertEqual(probe["assets"] as? [String], [])
        XCTAssertEqual(probe["answers"] as? Bool, true, "The widget did not receive both answers")
        XCTAssertEqual(probe["cleared"] as? Bool, true, "The answers did not update the widget")

        let state = try await get("/api/state")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: state.data) as? [String: Any])
        let sessions = try XCTUnwrap(json["sessions"] as? [[String: Any]])
        XCTAssertEqual(sessions.compactMap { $0["id"] as? String }, ["bus-only"])
    }
}
