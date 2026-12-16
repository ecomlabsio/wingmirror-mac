import JavaScriptCore
import XCTest
@testable import WingmirrorPanel

/// The Agents widget keeps each card in its place. The rule for where cards go is one function
/// in the widget, written to stand alone; these tests take it out of the page and run it, with
/// made-up sessions, and hold the page to the rest in its text.
final class AgentsPlacesTests: XCTestCase {
    private var page = ""
    private var script: JSContext!

    override func setUpWithError() throws {
        page = try String(contentsOf: PanelResources.widgetsRoot.appendingPathComponent("agents/index.html"), encoding: .utf8)
        let parts = page.components(separatedBy: "/* places:begin */")
        XCTAssertEqual(parts.count, 2, "the rule is marked once")
        let rule = try XCTUnwrap(parts.last?.components(separatedBy: "/* places:end */").first)
        script = try XCTUnwrap(JSContext())
        script.exceptionHandler = { _, error in XCTFail("the rule threw: \(error?.toString() ?? "an error")") }
        script.evaluateScript(rule)
        // A panel to drive: sessions come, go and ask, and each step answers with every card's
        // place as "id@place", the list of the rest, and the grid.
        script.evaluateScript("""
        var plan = { seats: new Map(), across: 0, rows: 0, memory: [] };
        var room = { columns: 6, tall: true, fill: true };
        function step(ids, asking, calm) {
          plan = settle(plan, { sessions: ids.map(function (id) { return { id: id, key: "codex:" + id.split("/")[0], asking: (asking || []).indexOf(id) >= 0 }; }),
            columns: room.columns, tall: room.tall, fill: room.fill, calm: calm !== false && !(asking || []).length });
          return Array.from(plan.seats).sort(function (a, b) { return a[1] - b[1]; }).map(function (e) { return e[0] + "@" + e[1]; }).join(" ")
            + " | " + plan.rest.join(",") + " | " + plan.across + "x" + plan.rows + (plan.moved ? " moved" : "") + (plan.owed ? " owed" : "");
        }
        function reset(columns, fill, memory) { plan = { seats: new Map(), across: 0, rows: 0, memory: memory || [] }; room = { columns: columns, tall: true, fill: fill !== false }; }
        """)
    }

    private func step(_ ids: [String], asking: [String] = [], calm: Bool = true) -> String {
        script.objectForKeyedSubscript("step").call(withArguments: [ids, asking, calm]).toString()
    }

    private func reset(columns: Int, fill: Bool = true, memory: [String] = []) {
        script.objectForKeyedSubscript("reset").call(withArguments: [columns, fill, memory])
    }

    func testRecentIdleSessionsReachTheVisibleCardsWithoutDisplacingRequestsOrActiveWork() {
        let order = script.evaluateScript("""
        (() => {
          const time = day => "2026-12-" + String(day).padStart(2, "0") + "T12:00:00Z";
          const cards = Array.from({length: 8}, (_, i) => ({
            id: "rest" + i, state: "idle", started_at: time(1), last_active: time(i + 1), updated_at: time(25)
          }));
          cards.push({id: "fresh", state: "idle", started_at: time(11), state_since: time(11)},
                     {id: "resumed", state: "idle", started_at: time(1), last_active: time(10)},
                     {id: "busy", state: "running", started_at: time(2)},
                     {id: "ask", state: "needs_input", state_since: time(9)},
                     {id: "approve", state: "waiting_permission", pending_action: {created_at: time(10)}});
          return cards.sort(byAttention).slice(0, 6).map(s => s.id).join(" ");
        })()
        """)
        XCTAssertEqual(order?.toString(), "approve ask busy fresh resumed rest7")
        XCTAssertTrue(page.contains("if (!pinned) list.sort(byAttention)"))
    }

    private func names(_ count: Int) -> [String] { (1...count).map { "s\($0)" } }

    /// The bug: with two rows, a request arriving and being answered moved the cards around it.
    /// Whatever asks, alone or together, at every count and every number of columns, the
    /// places are the ones the cards had, and nothing is said to have moved.
    func testARequestChangesNoPlace() {
        for columns in [3, 4, 5, 6, 8] {
            for count in [2, 4, 6, 7, 9, 13, 17] {
                reset(columns: columns)
                let all = names(count)
                let before = step(all)
                XCTAssertFalse(before.contains("moved"))
                for asking in [[all[0]], [all[count / 2]], [all[count - 1]], [all[0], all[count / 2], all[count - 1]], all] {
                    XCTAssertEqual(step(all, asking: asking), before, "\(count) sessions in \(columns) columns, \(asking) asking")
                    XCTAssertEqual(step(all, calm: false), before, "\(count) sessions in \(columns) columns, \(asking) answered")
                }
                XCTAssertEqual(step(all), before)
            }
        }
    }

    func testCardsFillTheRowsInOrderAndTheLastPlaceListsTheRest() {
        reset(columns: 6)
        XCTAssertEqual(step(names(2)), "s1@0 s2@1 |  | 3x1", "few cards share the width, never fewer than three across")
        XCTAssertEqual(step(names(5)), "s1@0 s2@1 s3@2 s4@3 s5@4 |  | 5x1 moved", "a column more is the grid changing, said so that Approve waits a moment")
        XCTAssertEqual(step(names(7)), "s1@0 s2@1 s3@2 s4@3 s5@4 s6@5 s7@6 |  | 6x2 moved")
        XCTAssertEqual(step(names(12)), "s1@0 s2@1 s3@2 s4@3 s5@4 s6@5 s7@6 s8@7 s9@8 s10@9 s11@10 s12@11 |  | 6x2")
        XCTAssertEqual(step(names(13)), "s1@0 s2@1 s3@2 s4@3 s5@4 s6@5 s7@6 s8@7 s9@8 s10@9 s11@10 | s12,s13 | 6x2", "the card in the last place gives it to the list")
        XCTAssertEqual(script.evaluateScript("plan.more").toInt32(), 11)
    }

    /// A place left empty stays empty until a session with no card takes it. No card slides along.
    func testAPlaceLeftEmptyIsTakenOnlyByASessionWithNoCard() {
        reset(columns: 6)
        _ = step(names(9))
        var here = names(9).filter { $0 != "s3" }
        XCTAssertEqual(step(here), "s1@0 s2@1 s4@3 s5@4 s6@5 s7@6 s8@7 s9@8 |  | 6x2")
        here.append("s10")
        XCTAssertEqual(step(here), "s1@0 s2@1 s10@2 s4@3 s5@4 s6@5 s7@6 s8@7 s9@8 |  | 6x2")
        // Hidden and brought back: its own place, though an earlier one is free.
        here.removeAll { $0 == "s1" || $0 == "s5" }
        _ = step(here)
        here.append("s5")
        XCTAssertEqual(step(here), "s2@1 s10@2 s4@3 s5@4 s6@5 s7@6 s8@7 s9@8 |  | 6x2")
    }

    /// A session in the list of the rest that needs the owner is answered from the list. It is
    /// given a card only when a place comes free, and then before the others listed.
    func testAListedSessionThatAsksTakesNoCardsPlace() {
        reset(columns: 6)
        let before = step(names(14))
        XCTAssertEqual(before, "s1@0 s2@1 s3@2 s4@3 s5@4 s6@5 s7@6 s8@7 s9@8 s10@9 s11@10 | s12,s13,s14 | 6x2")
        XCTAssertEqual(step(names(14), asking: ["s14"]), before)
        XCTAssertEqual(step(names(14).filter { $0 != "s4" }, asking: ["s14"]), "s1@0 s2@1 s3@2 s14@3 s5@4 s6@5 s7@6 s8@7 s9@8 s10@9 s11@10 | s12,s13 | 6x2")
    }

    /// The second row goes only in a calm moment, never while something needs the owner and
    /// never as it is answered; then a card from it takes the free place nearest its column.
    func testTheGridClosesUpOnlyInACalmMoment() {
        reset(columns: 6)
        _ = step(names(8))
        let six = names(8).filter { $0 != "s2" && $0 != "s5" }
        XCTAssertEqual(step(six, asking: ["s8"]), "s1@0 s3@2 s4@3 s6@5 s7@6 s8@7 |  | 6x2 owed")
        XCTAssertEqual(step(six, calm: false), "s1@0 s3@2 s4@3 s6@5 s7@6 s8@7 |  | 6x2 owed", "just answered is not calm")
        XCTAssertEqual(step(six), "s1@0 s7@1 s3@2 s4@3 s8@4 s6@5 |  | 6x1 moved")
        // Few sharing the width: the columns after the last card go, in a calm moment too.
        XCTAssertEqual(step(["s1", "s7", "s3"], asking: ["s1"]), "s1@0 s7@1 s3@2 |  | 6x1 owed")
        XCTAssertEqual(step(["s1", "s7", "s3"]), "s1@0 s7@1 s3@2 |  | 3x1 moved")
    }

    /// Two sessions of one agent in one project are two cards with a place each.
    func testTwoSessionsInOneProjectEachKeepAPlace() {
        reset(columns: 6)
        let all = ["shop/1", "s2", "shop/2", "s4", "s5", "s6", "shop/3", "s8"]
        let before = step(all)
        XCTAssertEqual(before, "shop/1@0 s2@1 shop/2@2 s4@3 s5@4 s6@5 shop/3@6 s8@7 |  | 6x2")
        XCTAssertEqual(step(all, asking: ["shop/2"]), before)
        XCTAssertEqual(step(all.filter { $0 != "shop/1" }), "s2@1 shop/2@2 s4@3 s5@4 s6@5 shop/3@6 s8@7 |  | 6x2")
        XCTAssertEqual(script.evaluateScript("plan.memory.join(',')").toString(), ",codex:s2,codex:shop,codex:s4,codex:s5,codex:s6,codex:shop,codex:s8")
    }

    /// Places are remembered by name, so a widget drawn afresh puts every card back, holes and all.
    func testPlacesComeBackFromWhatWasRemembered() {
        reset(columns: 6, fill: false, memory: ["codex:s3", "", "codex:s1", "", "", "codex:s2"])
        XCTAssertEqual(step(names(4)), "s3@0 s4@1 s1@2 s2@5 |  | 6x1")
    }

    /// The widget is made anew every time its page is shown. Whatever the cards had come to,
    /// gaps and all, a new one puts each exactly where it was.
    func testAWidgetMadeAnewPutsEveryCardWhereItWas() {
        for fill in [true, false] {
            reset(columns: 6, fill: fill)
            _ = step(names(5))
            let left = step(["s1", "s2", "s4", "s5"])
            XCTAssertEqual(left, "s1@0 s2@1 s4@3 s5@4 |  | \(fill ? 5 : 6)x1")
            script.evaluateScript("plan = { seats: new Map(), across: 0, rows: 0, memory: plan.memory }")
            XCTAssertEqual(step(["s5", "s4", "s2", "s1"]), left, "whatever order they are heard of in")
            XCTAssertEqual(step(["s5"]), "s5@4 |  | \(fill ? 5 : 6)x1")
            // Two rows, a gap in each, and a list of the rest.
            reset(columns: 6, fill: fill)
            _ = step(names(14))
            let many = step(names(14).filter { $0 != "s2" && $0 != "s9" })
            XCTAssertEqual(many, "s1@0 s12@1 s3@2 s4@3 s5@4 s6@5 s7@6 s8@7 s13@8 s10@9 s11@10 s14@11 |  | 6x2")
            let fewer = step(names(14).filter { $0 != "s2" && $0 != "s9" && $0 != "s4" && $0 != "s11" })
            script.evaluateScript("plan = { seats: new Map(), across: 0, rows: 0, memory: plan.memory }")
            XCTAssertEqual(step(names(14).filter { $0 != "s2" && $0 != "s9" && $0 != "s4" && $0 != "s11" }), fewer)
        }
    }

    /// A change of columns is the owner's doing: the cards keep their order along the rows.
    func testAChangeOfColumnsKeepsTheOrder() {
        reset(columns: 6)
        _ = step(names(7))
        script.evaluateScript("room.columns = 4")
        XCTAssertEqual(step(names(7)), "s1@0 s2@1 s3@2 s4@3 s5@4 s6@5 s7@6 |  | 4x2 moved")
        script.evaluateScript("room.columns = 3")
        XCTAssertEqual(step(names(7)), "s1@0 s2@1 s3@2 s4@3 s5@4 | s6,s7 | 3x2 moved")
    }

    /// The page's side of the rule: every card kept in place is given its cell, no card kept in
    /// place is ever two rows tall, and a listed request opens across the widget.
    func testThePagePutsEveryCardInItsCell() throws {
        XCTAssertTrue(page.contains("#root.dense:not(.kept) .col.ask { grid-row: span 2; }"), "two rows tall only while the cards order themselves")
        XCTAssertEqual(page.components(separatedBy: "span 2").count - 1, 1)
        XCTAssertFalse(page.contains("1 / span 2"))
        XCTAssertTrue(page.contains("node.style.gridColumn = String((seat % plan.across) + 1);"))
        XCTAssertTrue(page.contains("node.style.gridRow = String(Math.floor(seat / plan.across) + 1);"))
        XCTAssertTrue(page.contains("shown.forEach((s, index) => put(columns[index], plan.seats.get(s.id)));"))
        XCTAssertTrue(page.contains("if (rest.length) put(columns[columns.length - 1], plan.more);"))
        XCTAssertTrue(page.contains("root.classList.toggle(\"kept\", pinned);"))
        XCTAssertTrue(page.contains("askingColumn(s, pinned && dense)"), "a request among two rows is answered from a card the size of its cell")
        XCTAssertTrue(page.contains("read(s.pending_action ? s.pending_action.id : inputOf(s));"), "a listed request is opened, not given another card's place")
        XCTAssertTrue(page.contains("if (next.moved) placedAt = Date.now();"), "Approve waits a moment whenever the grid itself changes")
        XCTAssertTrue(page.contains("if (event.target.closest && event.target.closest(\"button\")) return;"), "a tap on a brief card opens its request, and a tap on a button is that button's")
        XCTAssertTrue(page.contains("\"data-key\": s.id"), "a card is known by its session")
        XCTAssertFalse(page.contains("\"data-key\": keyOf(s)"))
        // On the brief card no button is under 64 px on the glass, whatever the type size.
        XCTAssertTrue(page.contains("height: calc(72px * var(--wm-unzoom, 1) / var(--wm-button-zoom, 1)); min-width: calc(64px * var(--wm-unzoom, 1) / var(--wm-button-zoom, 1));"))
        let manifest = try String(contentsOf: PanelResources.widgetsRoot.appendingPathComponent("agents/manifest.json"), encoding: .utf8)
        XCTAssertTrue(manifest.contains("Off: cards order themselves, and one that needs you moves to the front"))
    }
}
