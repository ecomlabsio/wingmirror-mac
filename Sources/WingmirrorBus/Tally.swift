import Foundation

/// A count, day by day, of what was asked of the owner and how it ended, and of the sessions
/// that were heard from. Today and the thirteen days before it are kept; a day is the local
/// calendar day. Figures only: no command, no path, and no session's id ever leaves here
/// except into the file the tally is saved in.
struct Tally {
    /// How many days are kept and reported, today among them.
    static let daysKept = 14
    /// The most times to answer kept for one day, for each of the two ways of answering. The
    /// count and the total stay exact beyond it; the median is then that of the first this many.
    static let durationsKept = 500
    /// The most sessions told apart in one day, and the most agents they are split among.
    static let sessionsKept = 1000
    static let agentsKept = 32

    /// How a held request ended, where that is known.
    enum Outcome: String {
        case approved, denied, answered
        case answeredElsewhere = "answered_elsewhere"
        case lapsed

        /// The owner answered on the panel.
        var onPanel: Bool { self == .approved || self == .denied || self == .answered }
    }

    /// How long requests answered one way took, from being held to being answered.
    struct Answers {
        var count = 0
        var total: TimeInterval = 0
        var durations: [TimeInterval] = []

        mutating func add(_ seconds: TimeInterval) {
            // To the millisecond, which is finer than anyone taps.
            let seconds = (max(0, seconds) * 1000).rounded() / 1000
            count += 1
            total += seconds
            if durations.count < Tally.durationsKept { durations.append(seconds) }
        }

        var median: TimeInterval? {
            guard !durations.isEmpty else { return nil }
            let sorted = durations.sorted()
            let middle = sorted.count / 2
            let median = sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
            return (median * 1000).rounded() / 1000
        }

        var json: [String: Any] {
            ["count": count, "total_seconds": (total * 1000).rounded() / 1000, "median_seconds": median.map { $0 as Any } ?? NSNull()]
        }

        var saved: [String: Any] { ["count": count, "total": total, "durations": durations] }

        init() {}

        init(saved: Any?) {
            guard let saved = saved as? [String: Any] else { return }
            durations = Array(((saved["durations"] as? [Any]) ?? []).compactMap { Tally.number($0) }.filter { $0 >= 0 }.prefix(Tally.durationsKept))
            // Never fewer than the times that are there to show for them.
            count = max(Tally.whole(saved["count"]) ?? 0, durations.count)
            total = max(Tally.number(saved["total"]) ?? 0, 0)
        }
    }

    struct Day {
        var held = 0
        var outcomes: [Outcome: Int] = [:]
        var panel = Answers()
        var elsewhere = Answers()
        /// The sessions heard from, by agent.
        var sessions: [String: Set<String>] = [:]

        static let outcomeOrder: [Outcome] = [.approved, .denied, .answered, .answeredElsewhere, .lapsed]

        func json(_ day: String) -> [String: Any] {
            var counts: [String: Any] = [:]
            for outcome in Day.outcomeOrder { counts[outcome.rawValue] = outcomes[outcome] ?? 0 }
            return [
                "day": day,
                "held": held,
                "outcomes": counts,
                "panel": panel.json,
                "elsewhere": elsewhere.json,
                "sessions": ["total": sessions.values.reduce(0) { $0 + $1.count }, "by_agent": sessions.mapValues(\.count)] as [String: Any],
            ]
        }

        var saved: [String: Any] {
            var counts: [String: Any] = [:]
            for (outcome, count) in outcomes { counts[outcome.rawValue] = count }
            return ["held": held, "outcomes": counts, "panel": panel.saved, "elsewhere": elsewhere.saved, "sessions": sessions.mapValues { $0.sorted() }]
        }

        init() {}

        init(saved: [String: Any]) {
            held = Tally.whole(saved["held"]) ?? 0
            for (name, count) in (saved["outcomes"] as? [String: Any]) ?? [:] {
                if let outcome = Outcome(rawValue: name), let count = Tally.whole(count) { outcomes[outcome] = count }
            }
            panel = Answers(saved: saved["panel"])
            elsewhere = Answers(saved: saved["elsewhere"])
            for (agent, ids) in (saved["sessions"] as? [String: Any]) ?? [:] where sessions.count < Tally.agentsKept {
                let ids = Set(((ids as? [Any]) ?? []).compactMap { $0 as? String }.prefix(Tally.sessionsKept))
                if !ids.isEmpty { sessions[agent] = ids }
            }
        }
    }

    private(set) var days: [String: Day] = [:]
    /// Something has changed since the tally was last saved.
    var unsaved = false

    // MARK: days

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// The local calendar day a moment falls on, as `2026-11-24`.
    static func day(_ date: Date) -> String { dayFormat.string(from: date) }

    /// The days that are kept as of a moment, oldest first and ending with its own.
    static func keptDays(asOf now: Date) -> [String] {
        let calendar = Calendar(identifier: .gregorian)
        return (0..<daysKept).reversed().map { back in day(calendar.date(byAdding: .day, value: -back, to: now) ?? now) }
    }

    /// Drops the days that have grown too old to keep. A day later than today is left alone:
    /// it is there because the clock was put back, or the Mac carried west, and it will be
    /// today again.
    mutating func prune(_ now: Date) {
        guard let oldest = Tally.keptDays(asOf: now).first else { return }
        let before = days.count
        // Days written this way sort as they fall.
        days = days.filter { $0.key >= oldest }
        if days.count != before { unsaved = true }
    }

    // MARK: counting

    /// A request has been held for the owner.
    mutating func held(at now: Date) {
        prune(now)
        days[Tally.day(now), default: Day()].held += 1
        unsaved = true
    }

    /// A held request has ended. It is counted on the day it was held, so that a day's
    /// outcomes are the outcomes of that day's requests, whichever side of midnight they came.
    mutating func ended(_ outcome: Outcome, heldAt: Date, at now: Date) {
        prune(now)
        let key = Tally.day(heldAt)
        var day = days[key] ?? Day()
        day.outcomes[outcome, default: 0] += 1
        if outcome.onPanel { day.panel.add(now.timeIntervalSince(heldAt)) }
        if outcome == .answeredElsewhere { day.elsewhere.add(now.timeIntervalSince(heldAt)) }
        days[key] = day
        unsaved = true
        // A request cannot be held for anything like two weeks, but a clock can be moved.
        prune(now)
    }

    /// A session has been heard from. It counts once for each day it is heard from on.
    mutating func saw(session id: String, agent: String, at now: Date) {
        let key = Tally.day(now)
        if days[key]?.sessions[agent]?.contains(id) == true { return }
        prune(now)
        var day = days[key] ?? Day()
        guard day.sessions.values.reduce(0, { $0 + $1.count }) < Tally.sessionsKept else { return }
        // Past the limit on names, the rest are counted together.
        let name = day.sessions[agent] != nil || day.sessions.count < Tally.agentsKept ? agent : "other"
        guard day.sessions[name, default: []].insert(id).inserted else { return }
        days[key] = day
        unsaved = true
    }

    // MARK: reading and saving

    /// What widgets are given: every kept day, oldest first and ending with today, a day on
    /// which nothing happened included. No ids, and no list of times.
    func json(_ now: Date) -> [String: Any] {
        ["days": Tally.keptDays(asOf: now).map { (days[$0] ?? Day()).json($0) }]
    }

    /// The tally as it is kept on disk, with what is needed to carry on counting after a
    /// restart: the times behind each median, and which sessions have been counted already.
    func data() -> Data? {
        try? JSONSerialization.data(withJSONObject: ["version": 1, "days": days.mapValues(\.saved)] as [String: Any], options: [.prettyPrinted, .sortedKeys])
    }

    /// A tally read back. Anything that is not what `data` writes is left out, so a file that
    /// is damaged, or is something else altogether, gives an empty tally and never a failure.
    init(data: Data?) {
        guard let data, let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kept = saved["days"] as? [String: Any] else { return }
        for (key, value) in kept {
            guard let value = value as? [String: Any], Tally.dayFormat.date(from: key).map(Tally.day) == key else { continue }
            days[key] = Day(saved: value)
        }
    }

    init() {}

    fileprivate static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    /// A count: a whole number that is not negative.
    fileprivate static func whole(_ value: Any?) -> Int? {
        guard let double = number(value), double >= 0, double == double.rounded(), double < 1e12 else { return nil }
        return Int(double)
    }
}
