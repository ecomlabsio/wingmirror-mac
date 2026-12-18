import WebKit
import XCTest

extension PanelServingTests {
    /// Tool traffic should leave other cards, already fitted headings and animations alone.
    @MainActor
    func testAgentToolTrafficKeepsTheGridAndPendingButtonsInPlace() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1696, height: 720), configuration: configuration)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/widgets/agents/index.html"))
        web.load(URLRequest(url: url))
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript("!!window.wm") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let result = try await web.callAsyncJavaScript("""
            const send = data => window.dispatchEvent(new MessageEvent("message", {
              source: window, data: { wm: 1, ...data }
            }));
            send({ type: "init", size: { width: innerWidth, height: innerHeight },
              settings: { empty_space: "Off", columns: 3 }, theme: { effects: true } });
            await wm.ready();
            const now = new Date().toISOString();
            const one = { id: "one", agent: "codex", project: "A long project name that needs fitting",
              started_at: now, state_since: now, state: "running" };
            const two = { ...one, id: "two", project: "Shop" };
            const show = (...value) => send({ type: "data", topic: "sessions", value });
            const get = selector => document.querySelector(selector);
            show(one, two);
            await document.fonts.ready;
            show(one, two);
            const card = get('[data-key="one"]'), beat = card.querySelector(".beat");
            const title = card.querySelector(".project"), other = get('[data-key="two"]');
            const watch = new MutationObserver(() => {});
            watch.observe(other, { subtree: true, attributes: true, childList: true, characterData: true });
            const work = { ...one, context_pct: 25, context_history: [2, 10, 25], lines_added: 3,
              current_tool: { tool: "Read", summary: "app.js", since: now },
              recent_tools: [{ tool: "Read", summary: "old.js", at: now }] };
            show(work, two);
            const points = card.querySelector(".spark polyline")?.getAttribute("points");
            const added = card.querySelector(".stats .plus")?.textContent === "+3"
              && card.querySelector(".meter div").style.width === "25%"
              && card.querySelector(".doing .what").textContent === "Reading app.js…";
            const latest = { ...work, current_tool: null, context_history: [8, 15, 25],
              recent_tools: [{ tool: "Read", summary: "new.js", at: now }] };
            show(latest, two);
            const current = !!points && card.querySelector(".spark polyline")?.getAttribute("points") !== points
              && card.querySelector(".recent").textContent.includes("new.js")
              && card.querySelector(".doing").getAttribute("aria-label") === "Thinking…";
            show(one, two);
            const restored = !card.querySelector(".spark, .stats, .recent .row") && !!card.querySelector(".meter.unknown");
            const stable = beat.isConnected && title.isConnected && other.isConnected && !watch.takeRecords().length;
            const decision = { kind: "decision", outcome: "denied", tool: "Edit", summary: "refused.js", at: now };
            const tools = Array.from({ length: 12 }, (_, i) => ({ tool: "Read", summary: i + ".js", at: now }));
            show({ ...work, recent_tools: [decision, ...tools] }, two);
            const rows = card.querySelector(".recent");
            const fitted = rows.scrollHeight <= rows.clientHeight + 1 && !!rows.querySelector(".denied")
              && rows.lastElementChild.textContent.includes("11.js");
            const ask = { ...two, state: "waiting_permission", pending_action: {
              id: "request", created_at: now, summary: "pwd", detail: "pwd", tool: "Bash", can_approve: true
            } };
            show(one, ask);
            await document.fonts.ready;
            show(one, ask);
            const button = get(".approve");
            show(work, ask);
            const steady = button.isConnected && !button.hidden && !button.disabled;
            show(work, { ...ask, pending_action: { ...ask.pending_action, can_approve: false } });
            const guarded = get(".approve").disabled && get(".approve").hidden && !get(".read").hidden;
            return { added, current, restored, stable, fitted, steady, guarded };
            """, arguments: [:], in: nil, contentWorld: .page)
        let state = try XCTUnwrap(result as? [String: Bool])
        for key in ["added", "current", "restored", "stable", "fitted", "steady", "guarded"] {
            XCTAssertEqual(state[key], true, key)
        }
    }
}
