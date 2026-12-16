import XCTest
@testable import WingmirrorDiagnostics

final class DiagnosticsReportTests: XCTestCase {
    let zone = TimeZone(identifier: "UTC")!

    /// A made-up log in the shapes the app writes: its ordinary lines, and the `diag` ones.
    let log = """
    2026-03-01 08:00:00.000 diag touch 001 at 10,10 to 10,10, 80 ms, 0 px in 0 moves, lifted, delivered, first
    2026-03-01 08:00:00.200 diag tap 001 agents: Approve (Bash), 80 ms; asked: allow
    2026-03-02 09:00:00.000 diag on Wingmirror 0.1.0 (build 7), macOS 27.2.0, switched on
    2026-03-02 09:00:05.000 diag health touch active, 0 reports, 0 unread; bus 1 stream, 12 hook requests, 0 refused, 3 sessions, 0 waiting; page rail+agents, 2 of 2 ready, online; web 120 MB, app 40 MB; unlocked, lit, on the Edge
    2026-03-02 09:00:10.000 request Bash held for claude …ab12
    2026-03-02 09:00:11.000 diag touch 07f at 2225,431 to 2225,431, 84 ms, 0 px in 0 moves, lifted, delivered, 2140 ms after the last
    2026-03-02 09:00:11.200 diag tap 07f agents: Approve (Bash), 82 ms; ignored: cards moved 240 ms ago
    2026-03-02 09:00:12.600 diag touch 080 at 2226,430 to 2226,430, 90 ms, 0 px in 0 moves, lifted, delivered, 1500 ms after the last
    2026-03-02 09:00:12.610 request Bash of …ab12 cleared: allow, still held, after 2s
    2026-03-02 09:00:12.800 diag action 080 agents: allow act_…3f2a, taken after 38 ms
    2026-03-02 09:00:12.800 diag tap 080 agents: Approve (Bash), 88 ms; asked: allow
    2026-03-02 09:00:12.800 diag again 080 agents: Approve (Bash), second try 1600 ms after 07f (ignored: cards moved 240 ms ago)
    2026-03-02 09:01:05.000 diag health touch waiting for the Edge, 412 reports, 3 unread; bus 2 streams, 44 hook requests, 1 refused, 3 sessions, 1 waiting; page rail+agents, 2 of 2 ready, online; web 188 MB, app 41 MB; locked, blanked, hidden
    2026-03-02 09:02:00.000 diag touch 081 at 400,300 to 460,300, 900 ms, 60 px in 9 moves, lifted, delivered, 9000 ms after the last, flagged: long, travelled
    2026-03-02 09:02:00.900 diag tap 081 agents: Approve (Edit) to Deny (Edit), 900 ms, moved 60 px; no click: down and up on different controls
    2026-03-02 09:02:30.000 diag touch 082 at 400,300 to 400,300, 12 ms, 0 px in 0 moves, lifted, dropped (Mac locked), 29000 ms after the last, flagged: short, dropped
    2026-03-02 09:02:40.000 diag touch 083 at 400,300 to 400,300, 70 ms, 0 px in 0 moves, lost, delivered, 9000 ms after the last, flagged: lost, second try after 082
    2026-03-02 09:03:00.000 diag touch 084 at 900,300 to 900,300, 70 ms, 0 px in 0 moves, lifted, delivered, 20000 ms after the last
    2026-03-02 09:03:00.200 diag tap 084 agents: card, 70 ms; opened the session instead
    2026-03-02 09:03:10.000 diag touch 085 at 2225,431 to 2225,431, 70 ms, 0 px in 0 moves, lifted, delivered, 9000 ms after the last
    2026-03-02 09:03:10.200 diag action 085 agents: allow act_…77aa, refused: already answered after 12 ms
    2026-03-02 09:03:10.200 diag tap 085 agents: Approve (Bash), 70 ms; asked: allow
    2026-03-02 09:03:20.000 diag action 086 approvals: deny act_…9c01, taken after 210 ms
    2026-03-02 09:03:30.000 diag tap 087 agents: Approve (Bash), 75 ms; ignored: cards moved 411 ms ago
    2026-03-02 09:04:00.000 diag error agents: TypeError: undefined is not an object (evaluating …) at index.html:1240
    2026-03-02 09:04:01.000 diag error agents: TypeError: undefined is not an object (evaluating …) at index.html:1240
    2026-03-02 09:04:02.000 diag error app: the panel's web content process ended; loading the page again
    2026-03-02 09:04:03.000 diag widget weather: sync: wrote /Users/someone/secret/plan.txt for someone@example.com
    2026-03-02 09:04:04.000 diag dropped 12 lines from the panel: they came too fast
    2026-03-02 09:04:05.000 diag device touch controller refused: could not open the touch controller (0xe00002c5)
    """

    var facts: DiagnosticsReport.Facts {
        DiagnosticsReport.Facts(app: "Wingmirror 0.1.0 (build 7)", system: "macOS 27.2.0", signed: "ad hoc", display: "Xeneon Edge 2560 × 720, touch active",
                                look: "Classic theme, large text", agents: "Claude Code connected", since: date("2026-03-02 09:00:00.000"))
    }

    func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.date(from: text)!
    }

    func testReadsOnlyTheDiagnosticLines() {
        let lines = DiagnosticsReport.parse(log, timeZone: zone)
        XCTAssertEqual(lines.count, 28)
        XCTAssertEqual(lines[2].kind, "on")
        XCTAssertEqual(lines[4].kind, "touch")
        XCTAssertEqual(lines[4].text, "07f at 2225,431 to 2225,431, 84 ms, 0 px in 0 moves, lifted, delivered, 2140 ms after the last")
        XCTAssertEqual(lines[4].date, date("2026-03-02 09:00:11.000"))
        XCTAssertFalse(lines.contains { $0.raw.contains("request Bash") })
        XCTAssertTrue(DiagnosticsReport.parse("not a log line\n\ndiag tap with no time\n", timeZone: zone).isEmpty)
    }

    func testAddsUpTheLastDay() {
        let now = date("2026-03-02 10:00:00.000")
        let day = DiagnosticsReport.parse(log, timeZone: zone).filter { $0.date > now.addingTimeInterval(-86_400) }
        let summary = DiagnosticsReport.summarise(day)
        XCTAssertEqual(summary.touches, 7, "the one from the day before is left out")
        XCTAssertEqual(summary.flagged, 3)
        XCTAssertEqual(summary.flags, ["long": 1, "travelled": 1, "short": 1, "dropped": 1, "lost": 1, "second try": 1])
        XCTAssertEqual(summary.dropped, ["Mac locked": 1])
        XCTAssertEqual(summary.unanswered, 1, "083 reached the panel and no tap line names it")
        XCTAssertEqual(summary.taps, 6)
        XCTAssertEqual(summary.nothing, ["ignored: cards moved N ms ago": 2, "no click: down and up on different controls": 1])
        XCTAssertEqual(summary.nothingOn, ["agents: Approve (Bash)": 2, "agents: Approve (Edit) to Deny (Edit)": 1])
        XCTAssertEqual(summary.again, ["ignored: cards moved N ms ago": 1])
        XCTAssertEqual(summary.actions, 3)
        XCTAssertEqual(summary.outcomes, ["taken": 2, "refused: already answered": 1])
        XCTAssertEqual(summary.times, [38, 12, 210])
        XCTAssertEqual(summary.median, 38)
        XCTAssertEqual(summary.worst, 210)
        XCTAssertEqual(summary.errors.count, 2)
        XCTAssertEqual(summary.errors["agents: TypeError: undefined is not an object (evaluating …) at index.html:N"], 2)
        XCTAssertEqual(summary.widgetNotes, 1)
        XCTAssertEqual(summary.linesDropped, 12)
        XCTAssertEqual(summary.health, 2)
        XCTAssertEqual(summary.web, 120...188)
        XCTAssertEqual(summary.app, 40...41)
        XCTAssertEqual(summary.streams, 1...2)
        XCTAssertEqual(summary.hooksMost, 44)
        XCTAssertEqual(summary.refused, 1)
        XCTAssertEqual(summary.touchNotActive, 1)
        XCTAssertEqual(summary.locked, 1)
        XCTAssertEqual(summary.blanked, 1)
        XCTAssertEqual(summary.offTheEdge, 1)
    }

    func testTheReportSaysWhatTheAppIsAndWhatTheDayCameTo() {
        let text = DiagnosticsReport.text(log: log, facts: facts, now: date("2026-03-02 10:00:00.000"), timeZone: zone)
        for expected in [
            "Wingmirror 0.1.0 (build 7), signed: ad hoc", "macOS 27.2.0", "Display: Xeneon Edge 2560 × 720, touch active", "Look: Classic theme, large text",
            "Agents: Claude Code connected", "Diagnostics on since: 2026-03-02 09:00",
            "Log holds 2026-03-01 08:00 to 2026-03-02 09:04 (25 h 4 m); 26 diagnostic lines in the last 24 hours",
            "  7 touches, 3 flagged", "  1 never reached the panel", "  1 reached the panel and nothing was reported for them",
            "  3 of 6 taps", "       2  ignored: cards moved N ms ago", "       1  no click: down and up on different controls",
            "  time to answer: median 38 ms, worst 210 ms", "  12 lines from the panel were not written: they came too fast",
            "  1 notes from widgets (counted, not shown)", "  web content 120 to 188 MB, app 40 to 41 MB",
            "  touch controller not active in 1, locked in 1, blanked in 1, not on the Edge in 1",
        ] {
            XCTAssertTrue(text.contains(expected), "missing: \(expected)\n\(text)")
        }
    }

    func testTheLastLinesAreQuotedButAWidgetsOwnWordsNeverAre() {
        let text = DiagnosticsReport.text(log: log, facts: facts, now: date("2026-03-02 10:00:00.000"), timeZone: zone, tail: 5)
        XCTAssertTrue(text.contains("LAST 5 LINES"))
        XCTAssertTrue(text.contains("  2026-03-02 09:04:05.000 diag device touch controller refused"))
        XCTAssertFalse(text.contains("weather"))
        XCTAssertFalse(text.contains("someone"))
        XCTAssertFalse(text.contains("request Bash"), "only the diagnostics' own lines are quoted")
    }

    func testAnythingLikeAPathOrAnAddressIsTakenOut() {
        XCTAssertEqual(DiagnosticsReport.scrub("error panel: could not read /Users/someone/Documents/client-x/notes.md today"), "error panel: could not read (path) today")
        XCTAssertEqual(DiagnosticsReport.scrub("sent to first.last@example.co.uk, twice"), "sent to (address), twice")
        XCTAssertEqual(DiagnosticsReport.scrub("session 0f8fad5b-d9cb-469f-a165-70867728950e ended"), "session (id) ended")
        XCTAssertEqual(DiagnosticsReport.scrub("~/Library/Application Support/Wingmirror"), "(path) Support/Wingmirror")
        let plain = "diag tap 07f agents: Approve (Bash), 82 ms; ignored: cards moved 240 ms ago"
        XCTAssertEqual(DiagnosticsReport.scrub(plain), plain)
    }

    func testAnEmptyLogStillMakesAReport() {
        let text = DiagnosticsReport.text(log: "", facts: facts, now: date("2026-03-02 10:00:00.000"), timeZone: zone)
        XCTAssertTrue(text.contains("Log: nothing has been written yet"))
        XCTAssertTrue(text.contains("  0 touches, 0 flagged"))
        XCTAssertTrue(text.contains("LAST 0 LINES"))
    }
}
