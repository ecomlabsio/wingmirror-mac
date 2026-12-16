import WebKit
import XCTest
@testable import WingmirrorPanel

/// Exercise the real buttons and layout in WebKit. The in-memory SDK sends nothing to the app.
final class ApprovalViewTests: XCTestCase {
    @MainActor
    private func widget(_ name: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1264, height: 600), configuration: configuration)
        let fake = """
        <script>
        let publish, settings;
        const wm = {
          ready: async () => ({ settings: { empty_space: "None" }, size: { width: 1264, height: 600 } }),
          subscribe: (topic, callback) => { if (topic === "sessions") publish = callback },
          onSettings: (callback) => { settings = callback },
          onEffect() {}, onResize() {}, onSeen() {}, naming() {}, action: async () => ({}),
          lively: () => false, noting: () => false
        };
        function show(tool, cut, eligible, quick) {
          if (settings) settings({ quick_edits: quick });
          const now = new Date().toISOString();
          const content = (tool === "Edit" ? "- first\\n+ " : "") + (cut ? "x".repeat(19980) : "A line");
          const action = { id: "act_example", tool, summary: "note.txt", detail: "note.txt\\n" + content,
                           created_at: now, truncated: cut, can_approve: eligible };
          publish([{ id: "s1", agent: "claude", project: "Example", state: "waiting_permission",
                     started_at: now, state_since: now, pending_action: action }]);
          return Array.from(document.querySelectorAll("#root button")).filter(b => !b.disabled && b.getClientRects().length > 0)
            .map(b => b.textContent.trim());
        }
        </script>
        """
        let css = try String(contentsOf: PanelResources.webRoot.appendingPathComponent("tokens.css"), encoding: .utf8)
        let html = try String(contentsOf: PanelResources.widgetsRoot.appendingPathComponent("\(name)/index.html"), encoding: .utf8)
            .replacingOccurrences(of: "<link rel=\"stylesheet\" href=\"/web/tokens.css\">", with: "<style>\(css)</style>")
            .replacingOccurrences(of: "<script src=\"/web/sdk/wm.js\"></script>", with: fake)
            .replacingOccurrences(of: "<script src=\"/web/sdk/backdrop.js\"></script>", with: "")
        web.loadHTMLString(html, baseURL: nil)
        for _ in 0..<200 {
            if !web.isLoading, try await web.evaluateJavaScript("typeof publish === 'function'") as? Bool == true { return web }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("\(name) never subscribed to sessions")
        return web
    }

    @MainActor
    func testOversizedEditsAndWritesInBothWidgets() async throws {
        for name in ["agents", "approvals"] {
            let web = try await widget(name)
            for tool in ["Edit", "Write"] {
                for quick in [true, false] {
                    for (cut, eligible) in [(true, false), (false, true), (false, false)] {
                        let result = try await web.evaluateJavaScript("show('\(tool)', \(cut), \(eligible), \(quick))")
                        let buttons = try XCTUnwrap(result as? [String])
                        let example = "\(name) \(tool), cut \(cut), eligible \(eligible), quick \(quick)"
                        XCTAssertEqual(buttons.contains("Approve"), eligible && (quick || name == "approvals"), example)
                        XCTAssertTrue(buttons.contains("Deny"), example)
                        let notice = try await web.evaluateJavaScript("document.getElementById('root').innerText.includes('Too long · review in terminal')")
                        XCTAssertEqual(notice as? Bool, cut, example)
                        if name == "agents" {
                            XCTAssertTrue(buttons.contains(cut ? "Preview" : "Read change"), example)
                            let badge = try await web.evaluateJavaScript("document.querySelector('.badge').textContent")
                            XCTAssertEqual(badge as? String, "Approval", "a half-width widget needs the short status")
                            if cut {
                                let safe = try await web.evaluateJavaScript("""
                                (() => {
                                  document.querySelector('.read').click();
                                  const sheet = document.querySelector('.sheet');
                                  const safe = sheet.querySelector('.approve').hidden && !sheet.querySelector('.deny').disabled
                                    && sheet.querySelector('.hint').textContent.includes('answer it in the terminal');
                                  sheet.querySelector('.back').click();
                                  return safe;
                                })()
                                """)
                                XCTAssertEqual(safe as? Bool, true, example)
                            }
                        } else if !eligible {
                            XCTAssertTrue(buttons.contains("Terminal"), example)
                        }
                    }
                }
            }
        }
    }
}
