import XCTest
@testable import WingmirrorBus

/// The daily tally by itself: what it counts, what it keeps, and what it makes of a bad file.
/// How the bus feeds it is in ContractTests.
final class TallyTests: XCTestCase {
    let morning = Date(timeIntervalSince1970: 1_800_000_000)
    let aDay: TimeInterval = 86_400

    func today(_ tally: Tally, _ now: Date) -> [String: Any] {
        ((tally.json(now)["days"] as? [[String: Any]]) ?? []).last ?? [:]
    }

    func testAnEmptyTallyStillListsEveryDay() {
        let days = (Tally().json(morning)["days"] as? [[String: Any]]) ?? []
        XCTAssertEqual(days.count, 14)
        XCTAssertEqual(days.last?["day"] as? String, Tally.day(morning))
        XCTAssertEqual(days.first?["day"] as? String, Tally.day(morning.addingTimeInterval(-13 * aDay)))
        XCTAssertEqual(days.compactMap { $0["day"] as? String }, days.compactMap { $0["day"] as? String }.sorted(), "oldest first")
        for day in days {
            XCTAssertEqual(day["held"] as? Int, 0)
            XCTAssertEqual(day["outcomes"] as? [String: Int], ["approved": 0, "denied": 0, "answered": 0, "answered_elsewhere": 0, "lapsed": 0])
            XCTAssertEqual((day["panel"] as? [String: Any])?["count"] as? Int, 0)
            XCTAssertTrue((day["panel"] as? [String: Any])?["median_seconds"] is NSNull, "no answers, so no median")
            XCTAssertEqual((day["sessions"] as? [String: Any])?["total"] as? Int, 0)
        }
    }

    func testTheMedianIsOfTheTimesKeptAndTheTotalOfAllOfThem() throws {
        var tally = Tally()
        for seconds in [9.0, 2, 30] {
            tally.held(at: morning)
            tally.ended(.approved, heldAt: morning, at: morning.addingTimeInterval(seconds))
        }
        var panel = today(tally, morning)["panel"] as? [String: Any]
        XCTAssertEqual(panel?["count"] as? Int, 3)
        XCTAssertEqual(panel?["total_seconds"] as? Double, 41)
        XCTAssertEqual(panel?["median_seconds"] as? Double, 9)

        // With an even number, half way between the middle two.
        tally.ended(.denied, heldAt: morning, at: morning.addingTimeInterval(4.5))
        panel = today(tally, morning)["panel"] as? [String: Any]
        XCTAssertEqual(panel?["median_seconds"] as? Double, 6.75)
        XCTAssertEqual(panel?["total_seconds"] as? Double, 45.5)

        // To the millisecond, like the total, however the halving falls.
        var fine = Tally()
        fine.ended(.approved, heldAt: morning, at: morning.addingTimeInterval(1.111))
        fine.ended(.approved, heldAt: morning, at: morning.addingTimeInterval(3.032))
        let median = try XCTUnwrap((today(fine, morning)["panel"] as? [String: Any])?["median_seconds"] as? Double)
        XCTAssertEqual(median, 2.0715, accuracy: 0.00051)
        XCTAssertLessThanOrEqual("\(median)".count, 5, "\(median)")

        // Past the limit the count and the total go on; the median is of the times that were kept.
        var busy = Tally()
        for index in 0..<(Tally.durationsKept + 100) {
            busy.ended(.answeredElsewhere, heldAt: morning, at: morning.addingTimeInterval(index < Tally.durationsKept ? 10 : 1000))
        }
        let elsewhere = today(busy, morning)["elsewhere"] as? [String: Any]
        XCTAssertEqual(elsewhere?["count"] as? Int, Tally.durationsKept + 100)
        XCTAssertEqual(elsewhere?["total_seconds"] as? Double, Double(Tally.durationsKept) * 10 + 100 * 1000)
        XCTAssertEqual(elsewhere?["median_seconds"] as? Double, 10)
        XCTAssertEqual((today(busy, morning)["panel"] as? [String: Any])?["count"] as? Int, 0, "answered elsewhere is not answered on the panel")
    }

    func testALapseHasNoTimeToAnswer() {
        var tally = Tally()
        tally.held(at: morning)
        tally.ended(.lapsed, heldAt: morning, at: morning.addingTimeInterval(590))
        let day = today(tally, morning)
        XCTAssertEqual((day["outcomes"] as? [String: Int])?["lapsed"], 1)
        XCTAssertEqual((day["panel"] as? [String: Any])?["count"] as? Int, 0)
        XCTAssertEqual((day["elsewhere"] as? [String: Any])?["count"] as? Int, 0)
    }

    func testARequestIsCountedOnTheDayItWasHeld() {
        var tally = Tally()
        // Held on one day and answered on the next: it is the first day's request and outcome.
        let yesterday = morning.addingTimeInterval(-aDay)
        tally.held(at: yesterday)
        tally.ended(.approved, heldAt: yesterday, at: morning)
        let days = (tally.json(morning)["days"] as? [[String: Any]]) ?? []
        XCTAssertEqual(days[12]["held"] as? Int, 1)
        XCTAssertEqual((days[12]["outcomes"] as? [String: Int])?["approved"], 1)
        XCTAssertEqual(days[13]["held"] as? Int, 0)
    }

    func testASessionCountsOnceADayUnderItsAgent() {
        var tally = Tally()
        tally.saw(session: "a", agent: "claude", at: morning)
        tally.saw(session: "a", agent: "claude", at: morning.addingTimeInterval(60))
        tally.saw(session: "b", agent: "claude", at: morning)
        tally.saw(session: "c", agent: "codex", at: morning)
        var sessions = today(tally, morning)["sessions"] as? [String: Any]
        XCTAssertEqual(sessions?["total"] as? Int, 3)
        XCTAssertEqual(sessions?["by_agent"] as? [String: Int], ["claude": 2, "codex": 1])

        // Still open the next day, it is one of that day's sessions too.
        let next = morning.addingTimeInterval(aDay)
        tally.saw(session: "a", agent: "claude", at: next)
        sessions = today(tally, next)["sessions"] as? [String: Any]
        XCTAssertEqual(sessions?["by_agent"] as? [String: Int], ["claude": 1])
        let before = ((tally.json(next)["days"] as? [[String: Any]]) ?? [])[12]["sessions"] as? [String: Any]
        XCTAssertEqual(before?["total"] as? Int, 3)

        // Nothing changed, so there is nothing to save.
        tally.unsaved = false
        tally.saw(session: "a", agent: "claude", at: next)
        XCTAssertFalse(tally.unsaved)
        tally.saw(session: "d", agent: "claude", at: next)
        XCTAssertTrue(tally.unsaved)
    }

    func testDaysOlderThanTwoWeeksAreDropped() {
        var tally = Tally()
        tally.held(at: morning)
        tally.saw(session: "a", agent: "claude", at: morning)
        let lastDayKept = morning.addingTimeInterval(13 * aDay)
        XCTAssertEqual(((tally.json(lastDayKept)["days"] as? [[String: Any]]) ?? []).first?["held"] as? Int, 1)
        tally.prune(lastDayKept)
        XCTAssertEqual(tally.days.count, 1)

        let dayAfter = morning.addingTimeInterval(14 * aDay)
        XCTAssertEqual(((tally.json(dayAfter)["days"] as? [[String: Any]]) ?? []).map { $0["held"] as? Int }, Array(repeating: 0, count: 14), "not shown, even before it is dropped")
        tally.held(at: dayAfter)
        XCTAssertEqual(Array(tally.days.keys), [Tally.day(dayAfter)], "and dropped the next time anything is counted")
    }

    func testWhatIsSavedReadsBackTheSame() throws {
        var tally = Tally()
        tally.held(at: morning)
        tally.held(at: morning)
        tally.held(at: morning)
        tally.ended(.approved, heldAt: morning, at: morning.addingTimeInterval(3))
        tally.ended(.answeredElsewhere, heldAt: morning, at: morning.addingTimeInterval(20))
        tally.ended(.lapsed, heldAt: morning, at: morning.addingTimeInterval(590))
        tally.saw(session: "a", agent: "claude", at: morning)
        tally.saw(session: "b", agent: "grok", at: morning.addingTimeInterval(-aDay))

        var back = Tally(data: try XCTUnwrap(tally.data()))
        XCTAssertFalse(back.unsaved)
        XCTAssertEqual(NSDictionary(dictionary: back.json(morning)), NSDictionary(dictionary: tally.json(morning)))

        // It carries on from where it was: the same session is not counted again, and the
        // median takes in the times from before.
        back.saw(session: "a", agent: "claude", at: morning)
        back.ended(.denied, heldAt: morning, at: morning.addingTimeInterval(7))
        let day = today(back, morning)
        XCTAssertEqual((day["sessions"] as? [String: Any])?["total"] as? Int, 1)
        XCTAssertEqual((day["panel"] as? [String: Any])?["median_seconds"] as? Double, 5)
    }

    func testAFileThatIsNotATallyGivesAnEmptyOne() throws {
        let key = Tally.day(morning)
        let empty = NSDictionary(dictionary: Tally().json(morning))
        for text in ["", "{ nope", "[1, 2, 3]", "\"tally\"", "{}", #"{"days": 7}"#, #"{"days": {"not-a-day": {"held": 4}, "2027-13-45": {"held": 4}}}"#] {
            XCTAssertEqual(NSDictionary(dictionary: Tally(data: Data(text.utf8)).json(morning)), empty, text)
        }
        XCTAssertEqual(NSDictionary(dictionary: Tally(data: nil).json(morning)), empty)

        // What can be read of a day is kept and the rest of it is left out.
        let odd = #"{"days": {"\#(key)": {"held": 2, "outcomes": {"approved": "many", "denied": 1, "exploded": 3}, "panel": {"count": -4, "total": "x", "durations": [5, "six", -1, true]}, "elsewhere": [], "sessions": {"claude": ["a", 7], "codex": "b"}}}}"#
        let day = today(Tally(data: Data(odd.utf8)), morning)
        XCTAssertEqual(day["held"] as? Int, 2)
        XCTAssertEqual(day["outcomes"] as? [String: Int], ["approved": 0, "denied": 1, "answered": 0, "answered_elsewhere": 0, "lapsed": 0])
        XCTAssertEqual((day["panel"] as? [String: Any])?["count"] as? Int, 1)
        XCTAssertEqual((day["panel"] as? [String: Any])?["median_seconds"] as? Double, 5)
        XCTAssertEqual((day["elsewhere"] as? [String: Any])?["count"] as? Int, 0)
        XCTAssertEqual((day["sessions"] as? [String: Any])?["by_agent"] as? [String: Int], ["claude": 1])
    }
}
