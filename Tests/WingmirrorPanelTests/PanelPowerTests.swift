import WebKit
import XCTest

extension PanelServingTests {
    @MainActor
    func testAgentClockSkipsUnchangedTextAndCatchesUpOnReveal() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1696, height: 608), configuration: configuration)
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
            const size = { width: innerWidth, height: innerHeight };
            send({ type: "init", size, settings: { empty_space: "Off", pinned: false }, theme: { effects: true } });
            await wm.ready();
            let now = Date.UTC(2026, 0, 4, 12);
            Date.now = () => now;
            const start = new Date(now - 3 * 86400000).toISOString();
            const active = new Date(now - 120000).toISOString();
            const session = { id: "one", agent: "codex", project: "Shop", started_at: start, last_active: active };
            const show = state => send({ type: "data", topic: "sessions", value: [{ ...session, state, state_since: active }] });
            const tick = () => send({ type: "data", topic: "clock", value: { now: new Date(now).toISOString() } });
            show("idle");
            const root = document.querySelector("#root");
            const watch = new MutationObserver(() => {});
            watch.observe(root, { subtree: true, attributes: true, childList: true, characterData: true });
            now += 1000;
            tick();
            const quiet = watch.takeRecords().length === 0 && root.querySelector("[data-rested]") !== null;
            show("running");
            const elapsed = () => root.querySelector("[data-spent]")?.textContent;
            const initial = elapsed();
            const finite = root.getAnimations({ subtree: true }).every(a => a.effect.getTiming().iterations !== Infinity);
            send({ type: "seen", seen: false });
            now += 5000;
            tick();
            const paused = elapsed() === initial;
            send({ type: "seen", seen: true });
            const current = elapsed() === "2m 06s";
            now += 1000;
            tick();
            return quiet && finite && paused && current && elapsed() === "2m 07s";
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? Bool, true)
    }

    /// Measure actual draws on both GPU and CPU paths. No display-rate callbacks should
    /// be pending for a still or covered picture, even after repeated data.
    @MainActor
    func testMovingBackdropsDefaultOnAndRespectVisibilityAndReducedMotion() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            Object.defineProperty(document, "hidden", { value: false, configurable: true });
            \(Self.motionProbe)
            const media = window.matchMedia.bind(window);
            window.preference = Object.assign(new EventTarget(), { matches: false });
            window.matchMedia = query => query.includes("prefers-reduced-motion") ? preference : media(query);
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        for widget in ["agents", "ambient"] {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/widgets/\(widget)/index.html"))
            for moving in [true, false] {
                let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 840, height: 296), configuration: configuration)
                web.load(URLRequest(url: url))
                for _ in 0..<200 {
                    if !web.isLoading, try await web.evaluateJavaScript("!!window.wm") as? Bool == true { break }
                    try await Task.sleep(nanoseconds: 25_000_000)
                }
                let result = try await web.callAsyncJavaScript("""
                    const draws = observeBackdrop();
                    const check = async enabled => {
                      const before = draws();
                      await new Promise(resolve => setTimeout(resolve, 180));
                      return before > 0 && (draws() > before) === enabled;
                    };
                    const send = data => window.dispatchEvent(new MessageEvent("message", {
                      source: window, data: { wm: 1, ...data }
                    }));
                    const seen = seen => send({ type: "seen", seen });
                    const sessions = () => send({ type: "data", topic: "sessions", value: [] });
                    const theme = moving ? { effects: true } : { effects: true, backdrops: false };
                    const settings = widget === "ambient" ? { layer: "backdrop", style: "flow" } : {};
                    send({ type: "init", size: { width: innerWidth, height: innerHeight }, theme, settings });
                    await wm.ready();
                    sessions();
                    const started = await check(moving);
                    seen(false);
                    sessions();
                    const covered = await check(false);
                    seen(true);
                    sessions();
                    const resumed = await check(moving);
                    preference.matches = true;
                    preference.dispatchEvent(new Event("change"));
                    const quiet = await check(false);
                    preference.matches = false;
                    preference.dispatchEvent(new Event("change"));
                    const restored = await check(moving);
                    Object.defineProperty(document, "hidden", { value: true, configurable: true });
                    document.dispatchEvent(new Event("visibilitychange"));
                    const hidden = await check(false);
                    Object.defineProperty(document, "hidden", { value: false, configurable: true });
                    document.dispatchEvent(new Event("visibilitychange"));
                    return { started, covered, resumed, quiet, restored, hidden, visible: await check(moving) };
                    """, arguments: ["widget": widget, "moving": moving], in: nil, contentWorld: .page)
                let state = try XCTUnwrap(result as? [String: Bool])
                for key in ["started", "covered", "resumed", "quiet", "restored", "hidden", "visible"] {
                    XCTAssertEqual(state[key], true, "\(widget), moving = \(moving), \(key)")
                }
            }
        }
    }
}
