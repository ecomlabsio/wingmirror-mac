import WebKit
import XCTest

extension PanelServingTests {
    /// Exercise the real Flow animations and the fades as cards take up or release space.
    @MainActor
    func testAgentFlowUsesOnlyTheVacantColumnsAtFullDensity() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            Object.defineProperty(document, "hidden", { value: false });
            \(Self.motionProbe)
            const media = window.matchMedia.bind(window);
            const motion = Object.assign(new EventTarget(), { matches: false });
            window.matchMedia = q => q.includes("prefers-reduced-motion") ? motion : media(q);
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/widgets/agents/index.html"))
        for moving in [true, false] {
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1696, height: 608), configuration: configuration)
            web.load(URLRequest(url: url))
            for _ in 0..<200 {
                if !web.isLoading, try await web.evaluateJavaScript("!!window.wm") as? Bool == true { break }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            let result = try await web.callAsyncJavaScript("""
                const send = data => window.dispatchEvent(new MessageEvent("message", {
                  source: window, data: { wm: 1, ...data }
                }));
                const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
                const waitFor = async (name, ready) => {
                  const deadline = performance.now() + 6000;
                  while (!ready()) {
                    if (performance.now() > deadline) throw Error("Flow did not reach " + name);
                    await sleep(60);
                  }
                };
                const space = document.querySelector("#space");
                const canvas = () => space.querySelector("canvas");
                const viewport = () => space.querySelector(".wm-sky");
                const draws = observeBackdrop();
                const checkMotion = async expected => {
                  const before = draws();
                  // Offscreen WebKit can delay the first display callback.
                  // Require consecutive frames after the resize, so painting
                  // the new crop once cannot count as continuous motion.
                  if (expected) {
                    await waitFor("three successive frames", () => draws() >= before + 3);
                    return true;
                  }
                  await sleep(180);
                  return before > 0 && draws() === before;
                };
                const now = new Date().toISOString();
                const sessions = Array.from({ length: 5 }, (_, i) => ({
                  id: "s" + i, agent: "codex", project: "Shop " + i,
                  state: "running", state_since: now, started_at: now
                }));
                const show = count => send({ type: "data", topic: "sessions", value: sessions.slice(0, count) });
                send({ type: "init", size: { width: innerWidth, height: innerHeight },
                  settings: { columns: 5, fill: false, pinned: true, empty_space: "Flow" },
                  theme: { scale: 0.66, effects: true, backdrops: moving } });
                await wm.ready();
                show(0);
                await document.fonts.ready;
                await waitFor("full field", () => canvas()?.width > 0 && viewport()?.clientWidth > 0);
                // Use the actual full field as the reference on both Retina and standard displays.
                const whole = viewport().getBoundingClientRect();
                const width = canvas().width, height = canvas().height;
                const pixels = () => [...space.querySelectorAll("canvas")].reduce((n,c) => n+c.width*c.height, 0);
                const fullPixels = pixels();
                const fits = columns => {
                  if (space.hidden || !canvas()) return false;
                  const box = viewport().getBoundingClientRect();
                  return Math.abs(box.width / whole.width - columns / 5) < 0.025
                    && Math.abs(box.right - whole.right) < 3
                    && canvas().width >= box.width - 3 && canvas().width < width * (columns / 5 + 0.2)
                    && Math.abs(canvas().height - height) < 3;
                };
                show(4);
                await waitFor("one empty column", () => fits(1));
                const cropped = pixels() < fullPixels * 0.36 && width >= innerWidth - 3;
                const initial = await checkMotion(moving);
                show(3);
                await waitFor("two empty columns", () => fits(2));
                // Allow the newly exposed cell to finish fading in before taking it back.
                await sleep(700);
                show(4);
                await waitFor("one empty column again", () => fits(1));
                show(5);
                await waitFor("a completely covered picture", () => space.hidden);
                const stopped = await checkMotion(false);
                show(4);
                await waitFor("the last column to reopen", () => fits(1));
                const resumed = await checkMotion(moving);
                return { cropped, initial, stopped, resumed };
                """, arguments: ["moving": moving], in: nil, contentWorld: .page)
            let state = try XCTUnwrap(result as? [String: Bool])
            for key in ["cropped", "initial", "stopped", "resumed"] {
                XCTAssertEqual(state[key], true, "Flow moving = \(moving), \(key)")
            }
        }
    }
}
