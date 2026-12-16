import WebKit
import XCTest

extension PanelServingTests {
    @MainActor
    func testAStoreWithoutFiguresStillLetsYouSwitchStores() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/widgets/shopify/index.html"))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 408, height: 296), configuration: configuration)
        web.load(URLRequest(url: url))
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript("!!window.wm") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let result = try await web.callAsyncJavaScript("""
            const send = data => window.dispatchEvent(new MessageEvent("message", {
              source: window, data: { wm: 1, ...data }
            }));
            send({ type: "init", size: { width: innerWidth, height: innerHeight }, settings: {}, theme: {} });
            await wm.ready();
            let now = Date.UTC(2026, 0, 1, 12);
            Date.now = () => now;
            const data = (topic, value) => send({ type: "data", topic, value });
            const first = { domain: "one", name: "First" };
            const second = { domain: "two", name: "Second", problem: { reason: "Token refused" } };
            const line = () => document.querySelector(".none .words")?.textContent || "";
            const button = () => document.querySelector(".next-store");
            data("shopify", { stores: [first, second] });
            const fetching = line().includes("Fetching");
            const original = button();
            now += 21000;
            data("clock", { now: new Date(now).toISOString() });
            const hint = line().includes("Keychain") && button() === original;
            const size = button()?.getBoundingClientRect();
            const fits = size && size.height >= 64 && size.bottom <= innerHeight + 1;
            data("status", { online: false });
            const offline = line().includes("reconnect");
            data("status", { online: true });
            button()?.click();
            const failed = line() === "Token refused";
            button()?.click();
            const returned = line().includes("Fetching");
            data("shopify", { stores: [first] });
            const single = !button();
            data("shopify", { stores: [{ ...first, currency: "GBP", periods: {
              today: { sales: { value: 10 } }, week: { sales: { value: 123 } }
            }}] });
            const week = document.querySelectorAll(".tabs button")[1];
            week?.click();
            const rolling = week?.textContent === "7 days" && week.getAttribute("aria-pressed") === "true" &&
              document.querySelector(".hero .num")?.textContent === "123";
            data("shopify", { stores: [] });
            return { fetching, hint, fits, offline, failed, returned, single, rolling,
              empty: document.body.textContent.includes("No store connected") };
            """, arguments: [:], in: nil, contentWorld: .page)
        let checks = try XCTUnwrap(result as? [String: Bool])
        for key in ["fetching", "hint", "fits", "offline", "failed", "returned", "single", "rolling", "empty"] {
            XCTAssertEqual(checks[key], true, key)
        }
    }

    /// Delay the first bus snapshot until the rail has loaded without the owner's logo.
    @MainActor
    func testSavedLogoReachesARailThatWasReadyBeforeTheStream() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.railLogos = [];
            window.WebSocket = class { constructor() { window.stream = this; } close() {} };
            window.addEventListener("message", event => {
              if (event.source === document.querySelector('iframe[data-widget="rail"]')?.contentWindow &&
                  event.data?.railReady) railLogos.push(event.data.logo);
            });
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addUserScript(WKUserScript(source: """
            if (location.pathname === "/widgets/rail/index.html") {
              wm.ready().then(({theme}) => parent.postMessage({ railReady: true, logo: theme.logo }, "*"));
            }
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2560, height: 720), configuration: configuration)
        web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))))
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript("window.railLogos?.length === 1") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let initial = try await web.evaluateJavaScript("window.railLogos?.length === 1 && railLogos[0] === null")
        XCTAssertEqual(initial as? Bool, true)
        _ = try await web.evaluateJavaScript("""
            window.stream.onmessage({data: JSON.stringify({type: "snapshot", state: {
              logo: "example", widgets_version: 0, sessions: [], pending: []
            }})}); true
            """)
        for _ in 0..<200 {
            if try await web.evaluateJavaScript("railLogos.length >= 2") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let loaded = try await web.evaluateJavaScript("railLogos[1] || ''")
        XCTAssertEqual(loaded as? String, "/logo?v=example")
    }
}
