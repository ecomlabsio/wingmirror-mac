import WebKit
import XCTest

extension PanelServingTests {
    /// Replay status-line updates through the real widget SDK. The two quota
    /// windows may arrive separately, and a reset may fall between snapshots.
    @MainActor
    func testQuotaDistinguishesWaitingResetAndReportedZero() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/widgets/quota/index.html"))
        for size in [CGSize(width: 628, height: 296), CGSize(width: 840, height: 600)] {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
            web.load(URLRequest(url: url))
            for _ in 0..<200 {
                if !web.isLoading, try await web.evaluateJavaScript("!!window.wm") as? Bool == true { break }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            let result = try await web.callAsyncJavaScript("""
                const send = data => window.dispatchEvent(new MessageEvent("message", {
                  source: window, data: { wm: 1, ...data }
                }));
                const size = { width: innerWidth, height: innerHeight };
                send({ type: "init", size, theme: {} });
                await wm.ready();
                let now = Date.UTC(2026, 0, 1, 12, 0, 10);
                Date.now = () => now;
                const usage = limits => send({ type: "data", topic: "usage",
                  value: { raw: limits ? { rate_limits: limits } : null } });
                const weekly = { used_percentage: 19, resets_at: now / 1000 + 172800 };
                const session = () => document.querySelector(".window");
                const values = () => [...document.querySelectorAll(".value")].map(node => node.textContent);
                usage(null);
                const empty = document.body.textContent.includes("reply in Claude Code");
                usage({ seven_day: weekly });
                const partial = values();
                const advice = session().textContent.includes("Check after Claude replies");
                document.body.getBoundingClientRect();
                await document.fonts.ready;
                const fits = [...document.querySelectorAll(".value, .resets")].every(node => {
                  const rect = node.getBoundingClientRect();
                  const parent = node.parentElement.getBoundingClientRect();
                  return rect.width > 0 && rect.height > 0 && rect.left >= parent.left - 1 &&
                    rect.right <= parent.right + 1 && rect.bottom <= innerHeight && node.scrollWidth <= node.clientWidth + 1;
                });
                usage({ five_hour: { used_percentage: 0 }, seven_day: weekly });
                const zero = values();
                const unknownTime = session().textContent.includes("Reset time unknown");
                usage({ five_hour: { used_percentage: 87, resets_at: now / 1000 + 5 }, seven_day: weekly });
                const before = values();
                now += 5000;
                send({ type: "data", topic: "clock", value: { now: new Date(now).toISOString() } });
                const reset = values();
                usage({ seven_day: weekly });
                const dropped = values();
                usage({ five_hour: { used_percentage: 3, resets_at: now / 1000 + 18000 }, seven_day: weekly });
                return { empty, partial, advice, fits, zero, unknownTime, before, reset, dropped, fresh: values() };
                """, arguments: [:], in: nil, contentWorld: .page)
            let state = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(state["empty"] as? Bool, true)
            XCTAssertEqual(state["partial"] as? [String], ["Waiting", "19%"])
            XCTAssertEqual(state["advice"] as? Bool, true)
            XCTAssertEqual(state["fits"] as? Bool, true, "Quota text must fit at \(size)")
            XCTAssertEqual(state["zero"] as? [String], ["0%", "19%"])
            XCTAssertEqual(state["unknownTime"] as? Bool, true)
            XCTAssertEqual(state["before"] as? [String], ["87%", "19%"])
            XCTAssertEqual(state["reset"] as? [String], ["Reset", "19%"])
            XCTAssertEqual(state["dropped"] as? [String], ["Reset", "19%"])
            XCTAssertEqual(state["fresh"] as? [String], ["3%", "19%"])
        }
    }
}
