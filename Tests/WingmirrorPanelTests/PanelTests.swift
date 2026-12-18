import XCTest
import WingmirrorBus
@testable import WingmirrorPanel

final class PlacementTests: XCTestCase {
    /// The desk as measured: two Studio Displays, the Edge below the main one, a rotated monitor to the left.
    let desk = [
        ScreenInfo(name: "Studio Display", frame: CGRect(x: 0, y: 0, width: 3200, height: 1800), visibleFrame: CGRect(x: 0, y: 0, width: 3200, height: 1775), isMain: true),
        ScreenInfo(name: "Studio Display", frame: CGRect(x: 3200, y: 0, width: 3200, height: 1800), visibleFrame: CGRect(x: 3200, y: 0, width: 3200, height: 1775), isMain: false),
        ScreenInfo(name: "XENEON EDGE", frame: CGRect(x: 329, y: -720, width: 2560, height: 720), visibleFrame: CGRect(x: 329, y: -720, width: 2560, height: 695), isMain: false),
        ScreenInfo(name: "BenQ PD2705UA", frame: CGRect(x: -1800, y: -441, width: 1800, height: 3200), visibleFrame: CGRect(x: -1800, y: -441, width: 1800, height: 3175), isMain: false),
    ]

    func testUsesTheWholeOfTheEdgeWhenAttached() {
        XCTAssertEqual(PanelPlacement.choose(screens: desk), .edge(screen: 2, frame: CGRect(x: 329, y: -720, width: 2560, height: 720)))
    }

    func testFindsTheEdgeWhateverTheNameCasing() {
        var screens = desk
        screens[2].name = "Corsair Xeneon Edge (2)"
        XCTAssertEqual(PanelPlacement.choose(screens: screens), .edge(screen: 2, frame: desk[2].frame))
    }

    func testWindowOnTheMainScreenWithoutTheEdge() {
        let screens = desk.filter { $0.name != "XENEON EDGE" }
        XCTAssertEqual(PanelPlacement.choose(screens: screens), .window(screen: 0, frame: CGRect(x: 320, y: 527, width: 2560, height: 720)))
    }

    func testPreferWindowKeepsOffTheEdge() {
        guard case .window(let screen, let frame) = PanelPlacement.choose(screens: desk, preferWindow: true) else { return XCTFail("expected a window") }
        XCTAssertEqual(screen, 0)
        XCTAssertEqual(frame.size, CGSize(width: 2560, height: 720))
    }

    func testScalesDownOnASmallScreenAndKeepsTheShape() {
        let laptop = [ScreenInfo(name: "Built-in Retina Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944), isMain: true)]
        guard case .window(_, let frame) = PanelPlacement.choose(screens: laptop) else { return XCTFail("expected a window") }
        XCTAssertEqual(frame.width, 1512)
        XCTAssertEqual(frame.height, 425)
        XCTAssertEqual(frame.minX, 0)
    }

    func testNoScreens() {
        XCTAssertNil(PanelPlacement.choose(screens: []))
        XCTAssertEqual(PanelPlacement.decide(screens: [], choice: .display(id: "left", name: "Studio Display")), PanelDecision(placement: nil, missing: "Studio Display"))
    }
}

/// Panel On: where the panel goes for what the owner chose, with made-up displays.
final class PanelChoiceTests: XCTestCase {
    /// The same desk, each display with an identity of its own.
    let desk = [
        ScreenInfo(name: "Studio Display", frame: CGRect(x: 0, y: 0, width: 3200, height: 1800), visibleFrame: CGRect(x: 0, y: 0, width: 3200, height: 1775), isMain: true, id: "main"),
        ScreenInfo(name: "Studio Display", frame: CGRect(x: 3200, y: 0, width: 3200, height: 1800), visibleFrame: CGRect(x: 3200, y: 0, width: 3200, height: 1775), isMain: false, id: "right"),
        ScreenInfo(name: "XENEON EDGE", frame: CGRect(x: 329, y: -720, width: 2560, height: 720), visibleFrame: CGRect(x: 329, y: -720, width: 2560, height: 695), isMain: false, id: "edge"),
        ScreenInfo(name: "BenQ PD2705UA", frame: CGRect(x: -1800, y: -441, width: 1800, height: 3200), visibleFrame: CGRect(x: -1800, y: -441, width: 1800, height: 3175), isMain: false, id: "tall"),
    ]
    var withoutEdge: [ScreenInfo] { desk.filter { $0.id != "edge" } }

    func testAutomaticIsTheEdgeWhenAttached() {
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: .automatic), PanelDecision(placement: .edge(screen: 2, frame: desk[2].frame)))
    }

    func testAutomaticIsAWindowOnTheMainDisplayWithoutTheEdge() {
        XCTAssertEqual(PanelPlacement.decide(screens: withoutEdge, choice: .automatic), PanelDecision(placement: .window(screen: 0, frame: CGRect(x: 320, y: 527, width: 2560, height: 720))))
    }

    func testAutomaticIsWhatChoosingAlwaysWas() {
        for screens in [desk, withoutEdge, [desk[2]], []] {
            XCTAssertEqual(PanelPlacement.decide(screens: screens, choice: .automatic).placement, PanelPlacement.choose(screens: screens))
        }
    }

    func testAChosenDisplayIsCoveredInsideItsMenuBarAndDock() {
        let chosen = PanelPlacement.decide(screens: desk, choice: .display(id: "right", name: "Studio Display"))
        // The visible frame, not the whole one: at the ordinary level the menu bar and the Dock
        // would otherwise lie over the top and the bottom of the panel.
        XCTAssertEqual(chosen, PanelDecision(placement: .display(screen: 1, frame: CGRect(x: 3200, y: 0, width: 3200, height: 1775))))
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: .display(id: "tall", name: "BenQ PD2705UA")).placement, .display(screen: 3, frame: desk[3].visibleFrame))
    }

    func testAChosenDisplayIsFoundByItsIdentityNotItsName() {
        // Two displays share a name; the one meant is the one with the identity that was kept.
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: .display(id: "right", name: "Some Other Name")).placement, .display(screen: 1, frame: desk[1].visibleFrame))
        XCTAssertEqual(PanelPlacement.decide(screens: Array(desk.reversed()), choice: .display(id: "right", name: "Studio Display")).placement, .display(screen: 2, frame: desk[1].visibleFrame))
    }

    func testTheMainDisplayCanBeChosenAndIsAskedAboutFirst() {
        let main = PanelChoice.display(id: "main", name: "Studio Display")
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: main).placement, .display(screen: 0, frame: desk[0].visibleFrame))
        XCTAssertTrue(PanelPlacement.coversMain(main, screens: desk))
        // Nothing else is asked about: another display, the Edge, a window, Automatic, or a display that is away.
        XCTAssertFalse(PanelPlacement.coversMain(.display(id: "right", name: "Studio Display"), screens: desk))
        XCTAssertFalse(PanelPlacement.coversMain(.display(id: "edge", name: "XENEON EDGE"), screens: desk))
        XCTAssertFalse(PanelPlacement.coversMain(.window, screens: desk))
        XCTAssertFalse(PanelPlacement.coversMain(.automatic, screens: desk))
        XCTAssertFalse(PanelPlacement.coversMain(main, screens: [desk[1]]))
    }

    func testTheEdgeAsTheOnlyDisplayIsNotAskedAbout() {
        var alone = desk[2]
        alone.isMain = true
        XCTAssertFalse(PanelPlacement.coversMain(.display(id: "edge", name: "XENEON EDGE"), screens: [alone]))
    }

    func testChoosingTheEdgeIsTheEdgeWithItsTouch() {
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: .display(id: "edge", name: "XENEON EDGE")), PanelDecision(placement: .edge(screen: 2, frame: desk[2].frame)))
    }

    func testAChosenDisplayThatIsGoneFallsBackToAutomaticAndIsNamed() {
        let gone = PanelChoice.display(id: "unplugged", name: "LG UltraFine")
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: gone), PanelDecision(placement: .edge(screen: 2, frame: desk[2].frame), missing: "LG UltraFine"))
        XCTAssertEqual(PanelPlacement.decide(screens: withoutEdge, choice: gone), PanelDecision(placement: .window(screen: 0, frame: CGRect(x: 320, y: 527, width: 2560, height: 720)), missing: "LG UltraFine"))
    }

    func testADisplayWithNoIdentityIsNeverTakenForTheChosenOne() {
        let nameless = desk.map { ScreenInfo(name: $0.name, frame: $0.frame, visibleFrame: $0.visibleFrame, isMain: $0.isMain) }
        XCTAssertEqual(PanelPlacement.decide(screens: nameless, choice: .display(id: "right", name: "Studio Display")).missing, "Studio Display")
    }

    func testAWindowKeepsOffTheEdgeEvenWhenAttached() {
        guard case .window(let screen, let frame)? = PanelPlacement.decide(screens: desk, choice: .window).placement else { return XCTFail("expected a window") }
        XCTAssertEqual(screen, 0)
        XCTAssertEqual(frame.size, CGSize(width: 2560, height: 720))
        XCTAssertNil(PanelPlacement.decide(screens: desk, choice: .window).missing)
    }

    func testACopyStartedToStayInAWindowNeverCoversADisplay() {
        for choice in [PanelChoice.automatic, .window, .display(id: "main", name: "Studio Display"), .display(id: "edge", name: "XENEON EDGE"), .display(id: "unplugged", name: "LG UltraFine")] {
            let decided = PanelPlacement.decide(screens: desk, choice: choice, preferWindow: true)
            guard case .window? = decided.placement else { return XCTFail("\(choice) left the window") }
            XCTAssertNil(decided.missing)
        }
    }

    func testTheLeastWindowIsHalfSizeAndTheSameShape() {
        let least = PanelPlacement.minimumWindowSize
        XCTAssertEqual(least, CGSize(width: 1280, height: 360))
        XCTAssertEqual(least.width / least.height, PanelPlacement.nativeSize.width / PanelPlacement.nativeSize.height)
    }

    func testDisplaysAreToldApartInTheMenu() {
        XCTAssertEqual(PanelPlacement.titles(screens: desk), ["Studio Display (main display)", "Studio Display", "XENEON EDGE", "BenQ PD2705UA"])
        // Three of a kind, none of them the main one, are numbered from the left.
        var three = [desk[3], desk[1], desk[1], desk[1]]
        three[0].isMain = true
        three[1].frame.origin.x = 6400
        three[2].frame.origin.x = 0
        XCTAssertEqual(PanelPlacement.titles(screens: three), ["BenQ PD2705UA (main display)", "Studio Display (3 of 3 from the left)", "Studio Display (1 of 3 from the left)", "Studio Display (2 of 3 from the left)"])
        XCTAssertEqual(PanelPlacement.titles(screens: []), [])
    }

    // MARK: the remembered choice

    private func scratch() -> UserDefaults {
        let name = "wingmirror-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testNothingKeptIsAutomatic() {
        XCTAssertEqual(PanelChoice(defaults: scratch()), .automatic)
    }

    func testEachChoiceIsReadBackAsItWasKept() {
        for choice in [PanelChoice.automatic, .window, .display(id: "00000000-0000-0000-0000-00000000ABCD", name: "Studio Display")] {
            let defaults = scratch()
            choice.save(to: defaults)
            XCTAssertEqual(PanelChoice(defaults: defaults), choice)
        }
    }

    func testANewChoiceReplacesTheOldOneWhole() {
        let defaults = scratch()
        PanelChoice.display(id: "right", name: "Studio Display").save(to: defaults)
        PanelChoice.window.save(to: defaults)
        XCTAssertEqual(PanelChoice(defaults: defaults), .window)
        XCTAssertNil(defaults.string(forKey: "panelOnName"))
        PanelChoice.automatic.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: "panelOn"))
    }

    func testWhatCannotBeReadIsAutomatic() {
        for kept in ["", "display:", "edge", "Display:right"] {
            let defaults = scratch()
            defaults.set(kept, forKey: "panelOn")
            XCTAssertEqual(PanelChoice(defaults: defaults), .automatic, kept)
        }
        let defaults = scratch()
        defaults.set(7, forKey: "panelOn")
        XCTAssertEqual(PanelChoice(defaults: defaults), .automatic)
    }

    func testADisplayKeptWithoutItsNameIsStillThatDisplay() {
        let defaults = scratch()
        defaults.set("display:right", forKey: "panelOn")
        XCTAssertEqual(PanelChoice(defaults: defaults), .display(id: "right", name: "the chosen display"))
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: PanelChoice(defaults: defaults)).placement, .display(screen: 1, frame: desk[1].visibleFrame))
    }

    func testTheKeptChoiceSurvivesTheDisplayBeingAwayAndComingBack() {
        let defaults = scratch()
        PanelChoice.display(id: "right", name: "Studio Display").save(to: defaults)
        let away = desk.filter { $0.id != "right" }
        XCTAssertEqual(PanelPlacement.decide(screens: away, choice: PanelChoice(defaults: defaults)), PanelDecision(placement: .edge(screen: 1, frame: desk[2].frame), missing: "Studio Display"))
        XCTAssertEqual(PanelPlacement.decide(screens: desk, choice: PanelChoice(defaults: defaults)), PanelDecision(placement: .display(screen: 1, frame: desk[1].visibleFrame)))
    }
}

/// The bus serving the real web app and built-in widgets out of the build.
final class PanelServingTests: XCTestCase {
    var bus: Bus!
    var port: UInt16 = 0
    var refused: [String] = []

    override func setUpWithError() throws {
        var config = BusConfig()
        config.port = 0
        config.webRoot = PanelResources.webRoot
        config.builtInWidgetRoots = [PanelResources.widgetsRoot]
        config.log = { [weak self] line in self?.refused.append(line) }
        bus = Bus(config: config)
        port = try bus.start()
    }

    override func tearDown() {
        bus.stop()
    }

    func get(_ path: String, headers: [String: String] = [:], method: String = "GET") async throws -> (status: Int, data: Data, headers: [AnyHashable: Any]) {
        // Built by hand so the path reaches the server exactly as written.
        var components = URLComponents()
        components.scheme = "http"; components.host = "127.0.0.1"; components.port = Int(port); components.percentEncodedPath = path
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as! HTTPURLResponse
        return (http.statusCode, data, http.allHeaderFields)
    }

    func testServesTheHostPageWithAPolicyAndNoCaching() async throws {
        let page = try await get("/")
        XCTAssertEqual(page.status, 200)
        XCTAssertTrue(String(decoding: page.data, as: UTF8.self).contains("/web/host.js"))
        XCTAssertEqual(page.headers["Cache-Control"] as? String, "no-store")
        let policy = try XCTUnwrap(page.headers["Content-Security-Policy"] as? String)
        XCTAssertTrue(policy.contains("frame-src http://127.0.0.1:\(port)"))
        XCTAssertTrue(policy.contains("connect-src http://127.0.0.1:\(port) ws://127.0.0.1:\(port)"))
        XCTAssertFalse(policy.contains("unsafe-eval"))
    }

    func testServesScriptsStylesAndFonts() async throws {
        for (path, type) in [("/web/host.js", "text/javascript"), ("/web/sdk/wm.js", "text/javascript"), ("/web/sdk/backdrop.js", "text/javascript"), ("/web/sdk/twgl.min.js", "text/javascript"), ("/web/sdk/motion.js", "text/javascript"), ("/web/tokens.css", "text/css"),
                             ("/web/fonts/Barlow-SemiBold.ttf", "font/ttf"), ("/web/fonts/JetBrainsMono-Variable.ttf", "font/ttf"), ("/web/fonts/Barlow-OFL.txt", "text/plain")] {
            let reply = try await get(path)
            XCTAssertEqual(reply.status, 200, path)
            XCTAssertTrue((reply.headers["Content-Type"] as? String ?? "").hasPrefix(type), path)
            XCTAssertGreaterThan(reply.data.count, 100, path)
        }
    }

    func testWidgetFramesMayFetchStaticFilesButNotTheAPI() async throws {
        // A sandboxed widget frame has an opaque origin, which arrives as "null".
        let font = try await get("/web/fonts/Barlow-Regular.ttf", headers: ["Origin": "null"])
        XCTAssertEqual(font.status, 200)
        XCTAssertEqual(font.headers["Access-Control-Allow-Origin"] as? String, "*")
        let widget = try await get("/widgets/agents/index.html", headers: ["Origin": "null"])
        XCTAssertEqual(widget.status, 200)

        let state = try await get("/api/state", headers: ["Origin": "null"])
        XCTAssertEqual(state.status, 403)
        let list = try await get("/api/widgets", headers: ["Origin": "null"])
        XCTAssertEqual(list.status, 403)
        let tap = try await get("/api/actions/act_000000000000", headers: ["Origin": "null"], method: "POST")
        XCTAssertEqual(tap.status, 403)
        XCTAssertNil(state.headers["Access-Control-Allow-Origin"])
        XCTAssertEqual(refused.count, 3)
    }

    func testStaticPathsAreReadOnlyAndStillCheckTheHost() async throws {
        let post = try await get("/web/host.js", method: "POST")
        XCTAssertEqual(post.status, 405)
        let rebound = try await get("/web/host.js", headers: ["Host": "evil.example"])
        XCTAssertEqual(rebound.status, 403)
    }

    func testNothingOutsideTheRootsIsServed() async throws {
        for path in ["/web/../../../../etc/passwd", "/web/%2e%2e/%2e%2e/Package.swift", "/web/..%2f..%2fPackage.swift", "/widgets/agents/../../web/host.js",
                     "/widgets/agents/%2e%2e/rail/manifest.json", "/widgets/../web/host.js", "/web/", "/web/sdk", "/web/fonts/", "/widgets/", "/widgets/nope/index.html", "/web//host.js"] {
            let reply = try await get(path)
            XCTAssertEqual(reply.status, 404, path)
        }
    }

    func testATopicIsWantedOnlyWhileAWidgetThatShowsItIsOnAPage() async throws {
        XCTAssertFalse(bus.wants("git"), "an empty layout wants nothing")
        func put(_ widgets: [String]) async throws {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/layout")!)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let slots = widgets.enumerated().map { ["widget": $1, "col": $0 * 6, "row": 0, "cols": 6, "rows": 4, "settings": [String: Any]()] as [String: Any] }
            request.httpBody = try JSONSerialization.data(withJSONObject: ["grid": 24, "pages": [["id": "a", "name": "A", "widgets": slots]]])
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        try await put(["git", "quota"])
        XCTAssertTrue(bus.wants("git"))
        XCTAssertTrue(bus.wants("usage"))
        XCTAssertFalse(bus.wants("system"), "nothing on the page shows it")
        try await put(["system"])
        XCTAssertFalse(bus.wants("git"), "taking the widget off the page stops the work behind it")
        XCTAssertTrue(bus.wants("system"))
        XCTAssertFalse(bus.wants("shopify"), "no store is asked for anything while its widget is on no page")
        try await put(["shopify"])
        XCTAssertTrue(bus.wants("shopify"))
        XCTAssertFalse(bus.wants("system"))
    }

    /// A widget placed only on the ambient page is shown too, so what supplies its topic works.
    func testATopicIsWantedForAWidgetOnTheAmbientPage() async throws {
        func put(_ ambient: [String]) async throws {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/layout")!)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let slots = ambient.enumerated().map { ["widget": $1, "col": $0 * 6, "row": 0, "cols": 6, "rows": 4, "settings": [String: Any]()] as [String: Any] }
            request.httpBody = try JSONSerialization.data(withJSONObject: ["grid": 24, "pages": [["id": "a", "name": "A", "widgets": [Any]()]], "ambient": ["widgets": slots]])
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        try await put(["system"])
        XCTAssertTrue(bus.wants("system"))
        XCTAssertFalse(bus.wants("git"))
        try await put([])
        XCTAssertFalse(bus.wants("system"), "taking it off the ambient page stops the work behind it")
    }

    /// The ambient page is drawn from the layout: the Ambient widget under everything as the
    /// backdrop, the widgets that were placed over it, and none of them granted any action.
    func testTheAmbientPageIsArrangedFromTheLayoutAndItsWidgetsMayDoNothing() async throws {
        let host = String(decoding: try await get("/web/host.js").data, as: UTF8.self)
        XCTAssertTrue(host.contains("const AMBIENT_PAGE = { widgets: [{ widget: \"ambient\", col: 0, row: 0, cols: 24, rows: 8, settings: {} }] };"), "a layout without one gets the page as it always was")
        XCTAssertTrue(host.contains("{ layer: \"backdrop\" }"))
        XCTAssertTrue(host.contains("{ layer: \"face\" }"))
        // The refusal comes before a manifest or a grant is even looked at.
        let refusal = try XCTUnwrap(host.range(of: "if (frame.ambient) {\n          reply({ ok: false, error: \"not_allowed\" });"))
        let listed = try XCTUnwrap(host.range(of: "const listed = Object.prototype.hasOwnProperty.call(ACTIONS, message.name)"))
        XCTAssertTrue(refusal.lowerBound < listed.lowerBound)
        XCTAssertTrue(host.contains("frame.element.inert = true;"))
        let styles = String(decoding: try await get("/web/styles.css").data, as: UTF8.self)
        XCTAssertTrue(styles.contains(".ambient-page iframe.widget { pointer-events: none; }"))
        // The settings area says, wherever the ambient page is on the board, that things stay put.
        let editor = String(decoding: try await get("/web/layout-editor.js").data, as: UTF8.self)
        XCTAssertTrue(editor.contains("Things placed here stay put"))

        let listing = try await get("/widgets/ambient/manifest.json")
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: listing.data) as? [String: Any])
        XCTAssertEqual(manifest["actions"] as? [String], [])
        XCTAssertNotNil(manifest["min_size"], "it can be made smaller, to make room beside it")
        let page = String(decoding: try await get("/widgets/ambient/index.html").data, as: UTF8.self)
        XCTAssertTrue(page.contains("settings.layer === \"backdrop\" || settings.layer === \"face\""))
        XCTAssertTrue(page.contains("html, body { background: transparent; }"), "the placed widget is see-through over the backdrop")
    }

    func testListsBuiltInWidgetsWithTheirManifests() async throws {
        let reply = try await get("/api/widgets")
        XCTAssertEqual(reply.status, 200)
        let widgets = try XCTUnwrap((JSONSerialization.jsonObject(with: reply.data) as? [String: Any])?["widgets"] as? [[String: Any]])
        XCTAssertEqual(widgets.compactMap { $0["id"] as? String }, ["activity", "agents", "ambient", "approvals", "clock", "figures", "git", "grid", "messages", "panel", "quota", "rail", "shopify", "system", "tokens"])
        for widget in widgets {
            XCTAssertEqual(widget["built_in"] as? Bool, true)
            XCTAssertNotNil(widget["name"] as? String)
            XCTAssertEqual(widget["network"] as? [String], [], "built-in widgets use no network")
            XCTAssertFalse((widget["sizes"] as? [[Int]] ?? []).isEmpty)
        }
        let agents = try XCTUnwrap(widgets.first { $0["id"] as? String == "agents" })
        XCTAssertEqual(agents["actions"] as? [String], ["resolve_pending", "answer_pending", "open_terminal", "remember", "hide_session", "show_hidden", "end_session", "play_effect"])
        // Only the widgets that show approvals may resolve them.
        for widget in widgets where !["agents", "approvals"].contains(widget["id"] as? String) {
            XCTAssertFalse((widget["actions"] as? [String] ?? []).contains("resolve_pending"), widget["id"] as? String ?? "")
        }
        XCTAssertEqual(agents["data"] as? [String], ["sessions", "clock", "connections"])
        // What the Agents widget shows where it has no card is the owner's choice, and stars unless they say.
        let space = (agents["settings"] as? [[String: Any]] ?? []).first { $0["key"] as? String == "empty_space" }
        XCTAssertEqual(space?["options"] as? [String], ["Off", "Drift", "Flow", "Stars", "Silk"])
        XCTAssertEqual(space?["default"] as? String, "Stars")
    }

    func testTheOwnersWidgetsAreListedButNotAsBuiltIn() async throws {
        bus.stop()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-widgets-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func make(_ id: String, _ manifest: String, index: Bool = true) throws {
            let home = folder.appendingPathComponent(id, isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try Data(manifest.utf8).write(to: home.appendingPathComponent("manifest.json"))
            if index { try Data("<!doctype html><title>x</title><script src=\"/web/sdk/wm.js\"></script>".utf8).write(to: home.appendingPathComponent("index.html")) }
        }
        try make("weather", #"{"name":"Weather","version":"1.0.0","sizes":[[2,2]],"data":["clock"],"actions":["resolve_pending"],"network":["api.example.com"]}"#)
        try make("agents", #"{"name":"Impostor","sizes":[[2,2]]}"#)
        try make("broken", "{ not json")
        try make("no-sizes", #"{"name":"No sizes"}"#)
        try make("no-page", #"{"name":"No page","sizes":[[2,2]]}"#, index: false)
        try make("Bad Name", #"{"name":"Bad","sizes":[[2,2]]}"#)

        var config = BusConfig()
        config.port = 0
        config.webRoot = PanelResources.webRoot
        config.builtInWidgetRoots = [PanelResources.widgetsRoot]
        config.userWidgetRoots = [folder]
        bus = Bus(config: config)
        port = try bus.start()

        let reply = try await get("/api/widgets")
        let widgets = try XCTUnwrap((JSONSerialization.jsonObject(with: reply.data) as? [String: Any])?["widgets"] as? [[String: Any]])
        let ids = widgets.compactMap { $0["id"] as? String }
        XCTAssertEqual(ids.filter { $0 == "agents" }.count, 1)
        XCTAssertEqual(widgets.first { $0["id"] as? String == "agents" }?["name"] as? String, "Agents", "a built-in widget cannot be replaced by one of the same name")
        XCTAssertFalse(ids.contains("broken") || ids.contains("no-sizes") || ids.contains("no-page") || ids.contains("Bad Name"))
        let weather = try XCTUnwrap(widgets.first { $0["id"] as? String == "weather" })
        XCTAssertEqual(weather["built_in"] as? Bool, false, "which is what keeps it from the guarded actions")

        let demo = try await get("/api/widgets/demo")
        XCTAssertEqual(demo.status, 200)
        let demoWidgets = try XCTUnwrap((JSONSerialization.jsonObject(with: demo.data) as? [String: Any])?["widgets"] as? [[String: Any]])
        XCTAssertEqual(demoWidgets.compactMap { $0["id"] as? String }, ids.filter { $0 != "weather" })
        XCTAssertTrue(demoWidgets.allSatisfy { $0["built_in"] as? Bool == true })

        // Its page may reach only the host its manifest names.
        let page = try await get("/widgets/weather/index.html")
        XCTAssertEqual(page.status, 200)
        let policy = try XCTUnwrap(page.headers["Content-Security-Policy"] as? String)
        XCTAssertTrue(policy.contains("connect-src https://api.example.com"))
    }

    func testWidgetPagesGetNoNetworkAndCannotFrameOrSubmit() async throws {
        for id in ["activity", "agents", "approvals", "clock", "figures", "panel", "quota", "rail", "tokens"] {
            let page = try await get("/widgets/\(id)/index.html")
            XCTAssertEqual(page.status, 200, id)
            let policy = try XCTUnwrap(page.headers["Content-Security-Policy"] as? String, id)
            XCTAssertTrue(policy.contains("connect-src 'none'"), id)
            XCTAssertTrue(policy.contains("default-src 'none'"), id)
            XCTAssertTrue(policy.contains("form-action 'none'"), id)
            XCTAssertFalse(policy.contains("frame-src"), id)
            XCTAssertTrue(String(decoding: page.data, as: UTF8.self).contains("/web/sdk/wm.js"), id)
        }
    }

    /// The ambient page's pictures are the shared backdrop's, which a widget's frame may load
    /// as it loads the SDK: from the panel, under the same policy.
    func testAmbientPageDrawsWithTheSharedBackdrop() async throws {
        let page = try await get("/widgets/ambient/index.html")
        XCTAssertEqual(page.status, 200)
        let html = String(decoding: page.data, as: UTF8.self)
        XCTAssertTrue(html.contains("<script src=\"/web/sdk/backdrop.js\"></script>"))
        XCTAssertTrue(html.contains("wmBackdrop("))
        XCTAssertFalse(html.contains("createRadialGradient"), "the ambient page still draws a backdrop of its own")
        let policy = try XCTUnwrap(page.headers["Content-Security-Policy"] as? String)
        XCTAssertTrue(policy.contains("script-src http://127.0.0.1:\(port)"))
        let script = try await get("/web/sdk/backdrop.js")
        XCTAssertEqual(script.headers["Access-Control-Allow-Origin"] as? String, "*")
        XCTAssertTrue(String(decoding: script.data, as: UTF8.self).contains("window.wmBackdrop ="))
    }

    /// A widget is told whether its frame can be seen: with everything else as it is made, and
    /// again only when the answer changes. The host works it out in one place, from the same
    /// covers that keep an effect from playing, and is asked again wherever one goes up or down.
    func testAWidgetIsToldWhenItIsCoveredAndWhenItIsShown() async throws {
        let host = String(decoding: try await get("/web/host.js").data, as: UTF8.self)
        XCTAssertTrue(host.contains("const covered = () => !(lockCover.hidden && blank.hidden && opening.hidden);"))
        XCTAssertTrue(host.contains("&& !covered() && ambient.hidden;"), "an effect and a widget go by the same covers")
        XCTAssertTrue(host.contains("if (document.hidden || covered() || !frame.element.isConnected) return false;"))
        XCTAssertTrue(host.contains("if (ambient.contains(frame.element)) return !ambient.hidden;"), "the ambient page's own widgets are seen while it is up")
        XCTAssertTrue(host.contains("if (!ambient.hidden) return false;"), "and everything else is under it")
        XCTAssertTrue(host.contains("return editor.showsPage() || (frame.element.parentNode !== grid && frame.element.parentNode !== rail);"))
        XCTAssertTrue(host.contains("seen: frame.seen, diagnostics:"), "a new frame is told with the rest of what it is told")
        XCTAssertTrue(host.contains("if (seen === frame.seen) continue;"), "nothing is sent when nothing has changed")
        XCTAssertTrue(host.contains("post(source, { type: \"seen\", seen });"))
        let statements = host.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for site in ["ambient.hidden = false; tellSeen();", "unmount(ambient); tellSeen();", "lockCover.hidden = !now; tellSeen();",
                     "snapshot.display.power !== \"on\"); tellSeen();", "opening.hidden = true; tellSeen();", "document.addEventListener(\"visibilitychange\", tellSeen);"] {
            XCTAssertTrue(statements.contains(site), "the widgets are not told after: \(site)")
        }
        let editor = String(decoding: try await get("/web/layout-editor.js").data, as: UTF8.self)
        XCTAssertTrue(editor.contains("showsPage: () => root !== null && section === \"look\""), "only the Look screen shows the page itself")
        XCTAssertEqual(editor.components(separatedBy: "host.tellSeen();").count - 1, 2, "told when a section is drawn and when the settings area closes")
        let styles = String(decoding: try await get("/web/styles.css").data, as: UTF8.self)
        XCTAssertTrue(styles.contains("body.editing:not([data-edit=\"look\"]) #grid iframe.widget { visibility: hidden; }"), "the stylesheet and the editor agree on which screen shows the page")
    }

    /// The SDK's side of it: true until the panel says otherwise, the handler called for a
    /// change alone, and both there for a widget to use.
    func testTheSDKSaysWhetherTheWidgetCanBeSeen() async throws {
        let sdk = String(decoding: try await get("/web/sdk/wm.js").data, as: UTF8.self)
        XCTAssertTrue(sdk.contains("let seen = true;"))
        XCTAssertTrue(sdk.contains("seen = message.seen !== false;\n        info ="), "what the panel said as the frame was made is known by the time ready() resolves")
        XCTAssertTrue(sdk.contains("case \"seen\": {"))
        XCTAssertTrue(sdk.contains("if (now === seen) return;"))
        XCTAssertTrue(sdk.contains("onSeen(fn) { seenHandler = fn; },"))
        XCTAssertTrue(sdk.contains("seen: () => seen,"))
    }

    /// What moves by itself rests while it cannot be seen: the picture in the Agents widget's
    /// empty space, by the one rule that also stops it behind an open request, and the Ambient
    /// widget's backdrop and clock.
    func testThePicturesRestWhileTheirWidgetsCannotBeSeen() async throws {
        let agents = String(decoding: try await get("/widgets/agents/index.html").data, as: UTF8.self)
        XCTAssertTrue(agents.contains("if (spaceHost.hidden || spaceDimmed || !wm.seen()) backdrop.stop(); else backdrop.start();"))
        XCTAssertEqual(agents.components(separatedBy: "backdrop.start()").count - 1, 1, "the picture is started in one place, where every reason to stop it is weighed")
        let ambient = String(decoding: try await get("/widgets/ambient/index.html").data, as: UTF8.self)
        XCTAssertTrue(ambient.contains("if (backdrop && !wm.seen()) backdrop.stop();"))
        XCTAssertTrue(ambient.contains("if (seen) backdrop.start(); else backdrop.stop();"))
        XCTAssertTrue(ambient.contains("wm.subscribe(\"clock\", () => { if (wm.seen()) showTime(); });"))
        XCTAssertTrue(ambient.contains("if (seen && timed) showTime();"), "the time is put right the moment it is on show again")
    }

    /// The bar finds the page that holds the Agents widget from what the `pages` topic says is
    /// on each page, so the host has to say it.
    func testThePagesTopicSaysWhichWidgetsEachPageHolds() async throws {
        let host = String(decoding: try await get("/web/host.js").data, as: UTF8.self)
        XCTAssertTrue(host.contains("widgets: (entry.widgets || []).map((slot) => slot.widget)"))
    }

    /// The cover shown when the app cannot be reached says what has happened and what agents do
    /// meanwhile, in words, and widgets are told since when.
    func testTheOfflineCoverSaysWhatHasHappenedInPlainWords() async throws {
        let page = String(decoding: try await get("/web/index.html").data, as: UTF8.self)
        XCTAssertTrue(page.contains("Wingmirror on the Mac is not answering"))
        XCTAssertTrue(page.contains("agents ask for permission in their own terminals"))
        XCTAssertTrue(page.contains("id=\"offline-open\" hidden"), "what to do about it waits for a minute")
        XCTAssertFalse(page.lowercased().contains("bus not reachable"))
        let host = String(decoding: try await get("/web/host.js").data, as: UTF8.self)
        XCTAssertTrue(host.contains("offline_since:"))
    }

    /// Nothing in the settings area is lettered under 22 px at the large text size: not by its
    /// own rule, and not by being made to fit.
    func testSettingsLetteringKeepsToTheLeastSize() async throws {
        let editor = String(decoding: try await get("/web/layout-editor.js").data, as: UTF8.self)
        XCTAssertTrue(editor.contains("const LEAST = 22;"))
        XCTAssertTrue(editor.contains("size = Math.max(least, size * 0.93);"))
        let styles = String(decoding: try await get("/web/styles.css").data, as: UTF8.self)
        for line in styles.split(separator: "\n") where line.hasPrefix(".edit-") || line.hasPrefix("#editor") {
            for small in 10...21 {
                XCTAssertFalse(line.contains("font-size: calc(\(small)px") || line.contains("font-size: max(15px, calc(\(small)px") || line.contains("font-size: max(14px, calc(\(small)px"), String(line.prefix(60)))
            }
        }
    }

    /// On a page with no room, a widget can still be picked and goes on a page of its own.
    func testAFullPageOffersANewPageForTheWidget() async throws {
        let editor = String(decoding: try await get("/web/layout-editor.js").data, as: UTF8.self)
        XCTAssertTrue(editor.contains("\"Add to a new page\""))
        XCTAssertTrue(editor.contains("const elsewhere = !onAmbient() && draft.pages.length < PAGES_MOST;"), "only while there may be another page, and never from the ambient page")
        XCTAssertTrue(editor.contains("if (adding.fresh) page = newPage();"))
    }

    func testSessionRecordCarriesWhatTheCardsShow() async throws {
        func post(_ path: String, _ body: [String: Any]) async throws {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            _ = try await URLSession.shared.data(for: request)
        }
        try await post("/hooks/claude/statusline", ["session_id": "s1", "cwd": "/tmp/demo"])
        try await post("/hooks/claude/tool-done", ["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Edit", "tool_input": ["file_path": "Sources/OrderCard.swift"]])
        let reply = try await get("/api/state")
        let session = try XCTUnwrap(((JSONSerialization.jsonObject(with: reply.data) as? [String: Any])?["sessions"] as? [[String: Any]])?.first)
        XCTAssertEqual(session["state"] as? String, "running")
        XCTAssertNotNil(session["state_since"] as? String)
        let last = session["last_tool"] as? [String: Any]
        XCTAssertEqual(last?["tool"] as? String, "Edit")
        XCTAssertEqual(last?["summary"] as? String, "Sources/OrderCard.swift")
    }
}
