import WebKit
import XCTest

extension PanelServingTests {
    /// A window one point short of native size used to crop the far edge. Exercise
    /// the resize handler with both display scales, independently of the test Mac.
    @MainActor
    func testPanelFitsNearNativeWidthsAndCentersOnBackingPixels() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 360), configuration: configuration)
        web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/?demo=1"))))
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript("!!window.wingmirror") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let result = try await web.evaluateJavaScript("""
            (() => {
              const panel = document.querySelector("#panel");
              const problems = [];
              for (const pixelRatio of [1, 2]) {
                for (const width of [1280, 2558, 2559, 2560, 2561, 2562]) {
                  Object.defineProperties(window, {
                    innerWidth: { value: width, configurable: true },
                    innerHeight: { value: 720, configurable: true },
                    devicePixelRatio: { value: pixelRatio, configurable: true }
                  });
                  window.dispatchEvent(new Event("resize"));
                  const bounds = panel.getBoundingClientRect();
                  const margin = (width - bounds.width) / 2;
                  if (bounds.left < 0 || bounds.right > width + 0.01 ||
                      Math.abs(bounds.width - Math.min(width, 2560)) > 0.01 ||
                      Math.abs(bounds.left - margin) * pixelRatio > 0.51 ||
                      !Number.isInteger(bounds.left * pixelRatio) ||
                      (width >= 2560 && panel.style.transform !== "none")) {
                    problems.push(width + " at " + pixelRatio + "x");
                  }
                }
              }
              return problems;
            })()
            """)
        XCTAssertEqual(result as? [String], [])
    }

    /// Exercise a change in System Settings while the original rail is still mounted.
    /// The panel starts with motion reduced, so restoring it must also undo the initial
    /// suppression in the widget's theme. Do not change the test Mac's own settings.
    @MainActor
    func testMotionChangesWithoutReloadingThePanel() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            const media = window.matchMedia.bind(window);
            const preference = Object.assign(new EventTarget(), { matches: window === top });
            window.matchMedia = query => query.includes("prefers-reduced-motion") ? preference : media(query);
            if (window === top) {
              window.motion = reduced => {
                preference.matches = reduced;
                preference.dispatchEvent(new Event("change"));
              };
              window.reports = [];
              window.addEventListener("message", event => {
                if (event.source === document.querySelector("#rail iframe")?.contentWindow &&
                    typeof event.data?.lively === "boolean") reports.push(event.data.lively);
              });
            }
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        configuration.userContentController.addUserScript(WKUserScript(source: """
            if (location.pathname === "/widgets/rail/index.html") {
              const report = () => parent.postMessage({ lively: wm.lively() }, "*");
              wm.ready().then(report);
              window.addEventListener("message", event => { if (event.data?.type === "motion") report(); });
            }
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: false))

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 360), configuration: configuration)
        web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/?demo=1"))))
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript("!!window.reports?.length") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let result = try await web.callAsyncJavaScript("""
            const opening = document.querySelector("#opening");
            const still = opening.getAnimations({ subtree: true }).length === 0 &&
              getComputedStyle(opening.querySelector(".word .block")).opacity === "1" &&
              getComputedStyle(opening.querySelector(".bar")).display === "none";
            motion(false);
            wingmirror.showEffect("granted", { x: 800, y: 345, at: 0.5 });
            const effect = document.querySelector("#effects");
            const started = effect.childElementCount > 0;
            motion(true);
            for (let i = 0; i < 100 && reports.length < 3; i++)
              await new Promise(done => setTimeout(done, 20));
            return { still, started, cleared: effect.childElementCount === 0, reports };
            """, arguments: [:], in: nil, contentWorld: .page)
        let report = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(report["still"] as? Bool, true)
        XCTAssertEqual(report["started"] as? Bool, true)
        XCTAssertEqual(report["cleared"] as? Bool, true)
        XCTAssertEqual(report["reports"] as? [Bool], [false, true, false])
    }
}
