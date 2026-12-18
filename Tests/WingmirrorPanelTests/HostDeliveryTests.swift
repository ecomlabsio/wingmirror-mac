import WebKit
import XCTest

extension PanelServingTests {
    /// Count deliveries inside the actual sandboxed frames. Tool updates change the Agents
    /// cards, but neither the lights on the ambient page nor the counts on the bar.
    @MainActor
    func testAmbientSkipsToolUpdatesAndRevealsTheLatestRequest() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            if (window === top) {
              window.wingmirrorQuiet = true;
              Object.defineProperty(document, "hidden", { value: false });
              window.WebSocket = class { constructor() { window.stream = this; } close() {} };
              window.deliveries = { agents: [], rail: [], ambient: [] };
              window.clockTicks = 0;
              const interval = window.setInterval;
              window.setInterval = (fn, ms, ...args) => {
                if (ms === 1000) { window.tick = fn; return 1; }
                return interval(fn, ms, ...args);
              };
              addEventListener("message", ({ data }) => {
                if (data?.report) deliveries[data.report.widget].push(data.report);
                if (data?.ambientTick) clockTicks++;
              });
            } else {
              const widget = location.pathname.split("/")[2];
              addEventListener("message", ({ data }) => {
                if (widget === "ambient" && data?.type === "data" && data.topic === "clock")
                  parent.postMessage({ ambientTick: true }, "*");
                if (data?.type !== "data" || data.topic !== "sessions") return;
                const first = data.value[0];
                parent.postMessage({ report: { widget, count: data.value.length,
                  summary: first?.current_tool?.summary, detail: first?.pending_action?.detail } }, "*");
              });
            }
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false))

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2560, height: 720), configuration: configuration)
        web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))))
        for _ in 0..<200 {
            if try await web.evaluateJavaScript("!!window.stream && deliveries.agents.length > 0 && deliveries.rail.length > 0") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let result = try await web.callAsyncJavaScript("""
            const { agents, rail, ambient } = deliveries;
            const until = async test => {
              for (let i = 0; i < 100; i++) {
                if (test()) return;
                await new Promise(resolve => setTimeout(resolve, 20));
              }
              throw Error(JSON.stringify(deliveries));
            };
            const now = new Date().toISOString();
            const one = { id: "one", agent: "codex", project: "Shop", state: "running", started_at: now, state_since: now };
            const tool = summary => ({ ...one, current_tool: { tool: "Read", summary, since: now } });
            const two = { ...one, id: "two", project: "Desk" };
            const send = (...sessions) => stream.onmessage({ data: JSON.stringify({
              type: "snapshot", state: { widgets_version: 0, sessions }
            }) });
            send(tool("a"));
            await until(() => agents.at(-1).count === 1 && rail.at(-1).count === 1);
            window.wingmirrorStartAmbient = true;
            send(tool("start"));
            await until(() => ambient.length >= 1);
            const launched = !window.wingmirrorStartAmbient && wingmirror.ambientVisible();
            await until(() => clockTicks > 0 && window.tick);
            const realNow = Date.now;
            const start = Math.floor(realNow() / 60000) * 60000;
            const before = clockTicks;
            for (let s = 0; s <= 60; s++) {
              Date.now = () => start + s * 1000;
              tick();
            }
            Date.now = realNow;
            await until(() => clockTicks >= before + 2);
            const single = document.querySelectorAll("#ambient iframe").length === 1;
            agents.length = rail.length = ambient.length = 0;
            send(tool("b"));
            send(tool("c"));
            send(tool("d"), two);
            await until(() => ambient.some(report => report.count === 2));
            const quiet = single && !agents.length && !rail.length && ambient.length === 1;
            send({ ...one, state: "waiting_permission", pending_action: {
              id: "act_test", tool: "Read", summary: "file", detail: "full request", created_at: now
            } }, two);
            await until(() => agents.some(report => report.detail === "full request") && rail.length);
            window.wingmirrorStartAmbient = true;
            send({ ...one, state: "waiting_permission" }, two);
            const skipped = !window.wingmirrorStartAmbient && !wingmirror.ambientVisible();
            const woke = agents.length === 1 && rail.length === 1 && document.querySelector("#ambient").hidden;
            // A small clock still needs a separate, full-width backdrop. An empty
            // page gets just the picture. Neither preview is allowed to act.
            const box = document.createElement("div");
            document.body.append(box);
            const slots = [{ widget: "ambient", col: 0, row: 0, cols: 12, rows: 8, settings: {} }];
            const preview = widgets => wingmirrorHost.ambientPreview(box, { ambient: { widgets }, pages: [] });
            preview(slots);
            const frames = [...box.querySelectorAll("iframe")];
            const split = frames.length === 2 && frames.every(f => f.inert) && frames[0].classList.contains("layer")
              && parseFloat(frames[1].style.width) < 2560;
            preview([]);
            const bare = box.querySelectorAll("iframe").length === 1 && !!box.querySelector("iframe.layer");
            wingmirrorHost.ambientPreview(box, null);
            return clockTicks === before + 2 && launched && skipped && quiet && woke && split && bare && !box.childElementCount;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? Bool, true)
    }
}
