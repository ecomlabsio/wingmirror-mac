import WebKit
import XCTest

extension PanelServingTests {
    // Offscreen WKWebViews may suppress display callbacks. Supply a test
    // refresh clock and count submitted draws, including the 2D fallback.
    static let motionProbe = """
        window.observeBackdrop = () => {
          let paints = 0;
          function watch(type, method) {
            const original = type.prototype[method];
            type.prototype[method] = function(...args) {
              // Each scene starts with one field draw. Stars and embers
              // add a POINTS pass over that field in the very same frame.
              if (this.canvas.closest(".wm-sky") && (method === "clearRect" || args[0] !== this.POINTS)) paints++;
              return original.apply(this, args);
            };
          }
          if (window.WebGL2RenderingContext) watch(WebGL2RenderingContext, "drawArrays");
          watch(CanvasRenderingContext2D, "clearRect");
          window.requestAnimationFrame = fn => setTimeout(() => fn(performance.now()), 16);
          window.cancelAnimationFrame = id => clearTimeout(id);
          return () => paints;
        };
        """

    /// Exercise the SDK as a widget would, including the original caller-owned canvas API.
    @MainActor
    func testBackdropArtworkPlaybackAndCleanup() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            Object.defineProperty(document, "hidden", { value: false });
            const media = window.matchMedia.bind(window);
            window.matchMedia = query => query.includes("prefers-reduced-motion") ?
              Object.assign(new EventTarget(), { matches: false }) : media(query);
            \(Self.motionProbe)
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 300), configuration: configuration)
        web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/widgets/ambient/index.html"))))
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript("!!window.wmBackdrop") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let result = try await web.callAsyncJavaScript("""
            const host = document.createElement("div");
            host.style.cssText = "position:relative;width:720px;height:240px";
            document.body.append(host);
            const draws = observeBackdrop();
            // Drive a 60 Hz clock without depending on macOS throttling an
            // offscreen view. Count real WebGL or vector submissions.
            let now = 0, id = 0;
            const timers = new Map(), frames = new Map();
            Object.defineProperty(performance, "now", { value: () => now });
            window.requestAnimationFrame = fn => { frames.set(++id, fn); return id; };
            window.cancelAnimationFrame = n => frames.delete(n);
            window.setTimeout = (fn,delay) => { timers.set(++id, {fn, due:now+delay}); return id; };
            window.clearTimeout = n => timers.delete(n);
            const advance = (n, hz = 60, delayed = false) => {
              for (let i=0; i<n; i++) {
                const next = now + 1000/hz;
                for (const [key, job] of timers) if (job.due <= next) {
                  timers.delete(key);
                  now = job.due;
                  job.fn();
                }
                now = next;
                const run = [...frames.values()];
                frames.clear();
                // A once-per-second task can run before the display callback.
                // The refresh timestamp stays fixed while JS is delayed.
                if (delayed && i%60 === 30) now += 12;
                run.forEach(fn => fn(next));
                now = next;
              }
            };
            let rests = true, stable = true, clean = true;
            for (const style of ["drift", "stars", "silk", "flow"]) {
              const scene = wmBackdrop(host, style, {accent:"#C2F428"}, {still:true});
              const layer = host.querySelector("canvas");
              const original = draws();
              scene.update({palette:"Theme"});
              stable &&= draws() === original;
              scene.update({palette:"Iris", sessions:["one","two"]});
              const changed = draws();
              scene.update({sessions:[{id:"one"},{id:"two"}]});
              stable &&= changed > original && draws() === changed && layer === host.querySelector("canvas");
              advance(6);
              rests &&= draws() === changed && layer.getAnimations().length === 0;
              scene.update({still:false});
              advance(60);
              const normalFrames = draws() - changed;
              if (normalFrames < 29 || normalFrames > 60)
                throw Error(style + " normal frame count " + normalFrames);
              if (style === "flow" && layer.getContext("webgl2")) {
                const before = draws();
                advance(180,60,true);
                const submitted = draws()-before;
                if (submitted !== 180) throw Error("Flow lost a refresh after a late callback: " + submitted);
                advance(24,120);
                const fast = draws();
                advance(120,120);
                if (Math.abs(draws()-fast-60)>1) throw Error("Flow exceeded the high-refresh budget");
              }
              const normal = layer.width;
              scene.update({mode:"low"});
              const low = draws();
              advance(60);
              const lowFrames = draws() - low;
              if (layer.width >= normal || lowFrames < 14 || lowFrames > 16 || lowFrames >= normalFrames)
                throw Error(style + " low frame count " + lowFrames + ", width " + layer.width + " vs " + normal);
              scene.update({mode:"off"});
              const frozen = draws();
              scene.stop();
              scene.start();
              advance(9);
              rests &&= frozen === draws();
              scene.destroy();
              scene.start();
              scene.update({palette:"Tide"});
              clean &&= !host.childElementCount && !timers.size && !frames.size && draws() === frozen;
            }
            // Read synchronously after the draw call. WebGL can discard a presented
            // frame, so reading after a display refresh would be ambiguous.
            const gpu = !!document.createElement("canvas").getContext("webgl2");
            const scenes = new Set(), colours = new Set();
            const snapshot = () => {
              const layer = host.querySelector("canvas");
              const gl = layer.getContext("webgl2");
              if (!gl) return layer.toDataURL();
              const pixels = new Uint8Array(32 * layer.height * 4);
              gl.readPixels(210, 0, 32, layer.height, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
              return pixels.reduce((v,b) => Math.imul(v^b,16777619), 2166136261);
            };
            let accelerated = true;
            for (const style of ["drift","stars","silk","flow"]) {
              const scene = wmBackdrop(host, style, {accent:"#C2F428"}, {still:true});
              accelerated &&= !gpu || !!host.querySelector("canvas").getContext("webgl2");
              scenes.add(snapshot());
              if (style === "silk") for (const palette of Object.keys(wmBackdrop.palettes)) {
                scene.update({palette});
                colours.add(snapshot());
              }
              scene.destroy();
            }
            const own = document.createElement("canvas");
            own.style.cssText = "width:500px;height:180px";
            host.append(own);
            const custom = wmBackdrop(own, "silk", {}, { ground: false, still: true });
            const image = own.toDataURL();
            custom.update({ palette: "Iris" });
            const repainted = own.toDataURL() !== image;
            custom.destroy();
            return { rests, stable, clean, accelerated, custom: repainted && own.isConnected,
              distinct: scenes.size === 4 && colours.size === 5 };
            """, arguments: [:], in: nil, contentWorld: .page)
        let state = try XCTUnwrap(result as? [String: Bool])
        for key in ["rests", "stable", "clean", "accelerated", "custom", "distinct"] {
            XCTAssertEqual(state[key], true, key)
        }
    }
}
