import Foundation

/// Turns the `diag` lines of the app's log into a page of plain text that can be pasted into a
/// bug report: what the app is, then what the last day's touches and taps came to, then the
/// last few lines as they were written.
///
/// The lines are written to carry no command, path, project name or request text. What is
/// quoted from them is scrubbed all the same, and a widget's own notes are counted but never
/// quoted, since nothing here can vouch for what a widget someone else wrote put in them.
public enum DiagnosticsReport {
    /// What the app knows about itself and the Mac, each already in the words to print.
    public struct Facts {
        public var app: String
        public var system: String
        public var signed: String
        public var display: String
        public var look: String
        public var agents: String
        /// When diagnostics were switched on, if that is known.
        public var since: Date?

        public init(app: String, system: String, signed: String, display: String, look: String, agents: String, since: Date?) {
            self.app = app
            self.system = system
            self.signed = signed
            self.display = display
            self.look = look
            self.agents = agents
            self.since = since
        }
    }

    public struct Line: Equatable {
        public var date: Date
        /// `touch`, `tap`, `action`, and so on: the word after `diag`.
        public var kind: String
        /// The rest of the line.
        public var text: String
        /// The line as it is in the log.
        public var raw: String
    }

    /// What the lines add up to. The report prints it; the tests read it.
    public struct Summary: Equatable {
        public var touches = 0
        public var flagged = 0
        /// How many touches carried each flag.
        public var flags: [String: Int] = [:]
        /// Touches the panel never heard of, by why.
        public var dropped: [String: Int] = [:]
        /// Touches handed to the panel for which nothing came back.
        public var unanswered = 0
        public var taps = 0
        /// Taps that came to nothing, by why, with the figures in the reason taken out.
        public var nothing: [String: Int] = [:]
        /// And by what was tapped.
        public var nothingOn: [String: Int] = [:]
        /// Second tries, by what the first try came to.
        public var again: [String: Int] = [:]
        public var actions = 0
        public var outcomes: [String: Int] = [:]
        /// How long the bus took to answer, in milliseconds, in the order asked.
        public var times: [Int] = []
        public var errors: [String: Int] = [:]
        public var widgetNotes = 0
        public var linesDropped = 0
        public var health = 0
        public var web: ClosedRange<Int>?
        public var app: ClosedRange<Int>?
        public var streams: ClosedRange<Int>?
        public var hooksMost = 0
        public var refused = 0
        public var touchNotActive = 0
        public var locked = 0
        public var blanked = 0
        public var offTheEdge = 0

        public var nothingTotal: Int { nothing.values.reduce(0, +) }
        public var againTotal: Int { again.values.reduce(0, +) }
        public var median: Int? { times.isEmpty ? nil : times.sorted()[times.count / 2] }
        public var worst: Int? { times.max() }
    }

    private static func stamp(_ zone: TimeZone, _ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter
    }

    /// When a line of the log was written, whatever kind of line it is.
    private static func date(of line: Substring, _ formatter: DateFormatter) -> Date? {
        guard line.count > 24, line[line.index(line.startIndex, offsetBy: 23)] == " " else { return nil }
        return formatter.date(from: String(line.prefix(23)))
    }

    /// The `diag` lines of a log, oldest first. Lines of any other kind are passed over.
    public static func parse(_ log: String, timeZone: TimeZone = .current) -> [Line] {
        let formatter = stamp(timeZone, "yyyy-MM-dd HH:mm:ss.SSS")
        var out: [Line] = []
        for line in log.split(whereSeparator: \.isNewline) {
            guard let date = date(of: line, formatter) else { continue }
            let rest = line.dropFirst(24)
            guard rest.hasPrefix("diag ") else { continue }
            let words = rest.dropFirst(5)
            let kind = words.prefix { $0 != " " }
            out.append(Line(date: date, kind: String(kind), text: String(words.dropFirst(kind.count + 1)), raw: String(line)))
        }
        return out
    }

    /// The first and last moment anything at all was written to a log.
    public static func span(_ log: String, timeZone: TimeZone = .current) -> (from: Date, to: Date)? {
        let formatter = stamp(timeZone, "yyyy-MM-dd HH:mm:ss.SSS")
        let lines = log.split(whereSeparator: \.isNewline)
        guard let first = lines.lazy.compactMap({ date(of: $0, formatter) }).first,
              let last = lines.reversed().lazy.compactMap({ date(of: $0, formatter) }).first else { return nil }
        return (first, last)
    }

    /// Anything that looks like an address, a path or a long identifier, taken out. The lines
    /// are written without any; this is for the one that slips through.
    public static func scrub(_ text: String) -> String {
        var out = text
        for (pattern, with) in [
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "(address)"),
            (#"(?:~|/(?:Users|home|private|var|tmp|Volumes|Applications|Library|opt|usr|etc))(?:/[^\s,;:'")]*)+"#, "(path)"),
            (#"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"#, "(id)"),
        ] {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return out
    }

    /// A reason with its figures taken out, so that the same reason counts as one.
    static func plain(_ reason: String) -> String {
        reason.replacingOccurrences(of: #"\b\d+(\.\d+)?\b"#, with: "N", options: .regularExpression)
            .replacingOccurrences(of: #"act_…[a-z0-9]+"#, with: "act_…", options: .regularExpression)
    }

    /// Whether what a tap came to is nothing at all.
    static func cameToNothing(_ outcome: String) -> Bool {
        outcome.hasPrefix("ignored:") || outcome.hasPrefix("no click") || outcome.contains("nothing there to press")
    }

    private static func number(_ text: String, before unit: String) -> Int? {
        guard let range = text.range(of: #"(\d+) "# + NSRegularExpression.escapedPattern(for: unit), options: .regularExpression) else { return nil }
        return Int(text[range].prefix { $0.isNumber })
    }

    private static func widen(_ range: ClosedRange<Int>?, _ value: Int?) -> ClosedRange<Int>? {
        guard let value else { return range }
        guard let range else { return value...value }
        return min(range.lowerBound, value)...max(range.upperBound, value)
    }

    public static func summarise(_ lines: [Line]) -> Summary {
        var summary = Summary()
        var handed: [String] = []           // touches given to the panel, by their short names
        var answered = Set<String>()        // and the ones a tap line names
        for line in lines {
            let text = line.text
            switch line.kind {
            case "touch":
                summary.touches += 1
                let id = String(text.prefix { $0 != " " })
                if let range = text.range(of: #"dropped \(([^)]*)\)"#, options: .regularExpression) {
                    summary.dropped[String(text[range].dropFirst(9).dropLast()), default: 0] += 1
                } else {
                    handed.append(id)
                }
                if let range = text.range(of: ", flagged: ") {
                    summary.flagged += 1
                    for flag in text[range.upperBound...].components(separatedBy: ", ") {
                        summary.flags[flag.hasPrefix("second try") ? "second try" : flag, default: 0] += 1
                    }
                }
            case "tap":
                summary.taps += 1
                answered.insert(String(text.prefix { $0 != " " }))
                guard let cut = text.range(of: "; ") else { break }
                let outcome = String(text[cut.upperBound...])
                guard cameToNothing(outcome) else { break }
                summary.nothing[plain(outcome), default: 0] += 1
                // What was tapped: after the touch's name, up to the first comma.
                let what = text.dropFirst(text.prefix { $0 != " " }.count + 1).prefix { $0 != "," }
                summary.nothingOn[String(what), default: 0] += 1
            case "again":
                // "…, second try 1656 ms after 80b (ignored: cards moved 449 ms ago)"
                var reason = "came to nothing"
                if let tries = text.range(of: ", second try "), let open = text.range(of: " (", range: tries.upperBound..<text.endIndex), text.hasSuffix(")") {
                    reason = String(text[open.upperBound...].dropLast())
                }
                summary.again[plain(reason), default: 0] += 1
            case "action":
                summary.actions += 1
                guard let comma = text.range(of: ", ") else { break }
                var outcome = String(text[comma.upperBound...])
                if let after = outcome.range(of: #" after \d+ ms$"#, options: .regularExpression) {
                    if let time = Int(outcome[after].dropFirst(7).prefix { $0.isNumber }) { summary.times.append(time) }
                    outcome.removeSubrange(after)
                }
                summary.outcomes[outcome, default: 0] += 1
            case "error":
                summary.errors[plain(scrub(text)), default: 0] += 1
            case "widget":
                summary.widgetNotes += 1
            case "dropped":
                summary.linesDropped += Int(text.prefix { $0.isNumber }) ?? 0
            case "health":
                summary.health += 1
                summary.web = widen(summary.web, text.range(of: #"web \d+ MB"#, options: .regularExpression).flatMap { Int(text[$0].dropFirst(4).prefix { $0.isNumber }) })
                summary.app = widen(summary.app, text.range(of: #"app \d+ MB"#, options: .regularExpression).flatMap { Int(text[$0].dropFirst(4).prefix { $0.isNumber }) })
                summary.streams = widen(summary.streams, number(text, before: "stream"))
                summary.hooksMost = max(summary.hooksMost, number(text, before: "hook requests") ?? 0)
                summary.refused += number(text, before: "refused") ?? 0
                if !text.hasPrefix("touch active") { summary.touchNotActive += 1 }
                if text.contains("; locked") { summary.locked += 1 }
                if text.contains(", blanked") { summary.blanked += 1 }
                if !text.hasSuffix("on the Edge") { summary.offTheEdge += 1 }
            default:
                break
            }
        }
        summary.unanswered = handed.filter { !answered.contains($0) }.count
        return summary
    }

    private static func counted(_ counts: [String: Int], indent: String = "    ") -> [String] {
        counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\(indent)\(String($0.value).leftPadded(to: 4))  \($0.key)" }
    }

    private static func long(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) m" : "\(minutes) m"
    }

    /// The whole report. `log` is the log as it stands, the older file's text first.
    public static func text(log: String, facts: Facts, now: Date, timeZone: TimeZone = .current, tail: Int = 40) -> String {
        let minute = stamp(timeZone, "yyyy-MM-dd HH:mm")
        let all = parse(log, timeZone: timeZone)
        let day = all.filter { $0.date > now.addingTimeInterval(-86_400) && $0.date <= now.addingTimeInterval(60) }
        let summary = summarise(day)
        var out: [String] = []
        out.append("Wingmirror diagnostics report")
        out.append("Made \(minute.string(from: now))")
        out.append("")
        out.append("\(facts.app), signed: \(facts.signed)")
        out.append(facts.system)
        out.append("Display: \(facts.display)")
        out.append("Look: \(facts.look)")
        out.append("Agents: \(facts.agents)")
        out.append("Diagnostics on since: \(facts.since.map { minute.string(from: $0) } ?? "not known")")
        if let span = span(log, timeZone: timeZone) {
            out.append("Log holds \(minute.string(from: span.from)) to \(minute.string(from: span.to)) (\(long(span.to.timeIntervalSince(span.from)))); \(day.count) diagnostic lines in the last 24 hours")
        } else {
            out.append("Log: nothing has been written yet")
        }

        out.append("")
        out.append("TOUCHES (the last 24 hours)")
        out.append("  \(summary.touches) touches, \(summary.flagged) flagged")
        out += counted(summary.flags)
        if !summary.dropped.isEmpty {
            out.append("  \(summary.dropped.values.reduce(0, +)) never reached the panel")
            out += counted(summary.dropped)
        }
        if summary.unanswered > 0 { out.append("  \(summary.unanswered) reached the panel and nothing was reported for them") }

        out.append("")
        out.append("TAPS THAT CAME TO NOTHING")
        out.append("  \(summary.nothingTotal) of \(summary.taps) taps")
        out += counted(summary.nothing)
        if !summary.nothingOn.isEmpty {
            out.append("  on")
            out += counted(summary.nothingOn)
        }

        out.append("")
        out.append("SECOND TRIES (the same control within 3 s of a tap that came to nothing)")
        out.append("  \(summary.againTotal)")
        out += counted(summary.again)

        out.append("")
        out.append("ACTIONS ASKED OF THE BUS")
        out.append("  \(summary.actions)")
        out += counted(summary.outcomes)
        if let median = summary.median, let worst = summary.worst { out.append("  time to answer: median \(median) ms, worst \(worst) ms") }

        out.append("")
        out.append("ERRORS")
        if summary.errors.isEmpty { out.append("  none") } else { out += counted(summary.errors, indent: "  ") }
        if summary.linesDropped > 0 { out.append("  \(summary.linesDropped) lines from the panel were not written: they came too fast") }
        if summary.widgetNotes > 0 { out.append("  \(summary.widgetNotes) notes from widgets (counted, not shown)") }

        out.append("")
        out.append("HEALTH (one line a minute)")
        if summary.health == 0 {
            out.append("  no lines yet")
        } else {
            func range(_ value: ClosedRange<Int>?, _ unit: String) -> String {
                guard let value else { return "not known" }
                return value.lowerBound == value.upperBound ? "\(value.lowerBound)\(unit)" : "\(value.lowerBound) to \(value.upperBound)\(unit)"
            }
            out.append("  \(summary.health) lines")
            out.append("  web content \(range(summary.web, " MB")), app \(range(summary.app, " MB"))")
            out.append("  streams \(range(summary.streams, "")), most hook requests in a minute \(summary.hooksMost), requests refused \(summary.refused)")
            out.append("  touch controller not active in \(summary.touchNotActive), locked in \(summary.locked), blanked in \(summary.blanked), not on the Edge in \(summary.offTheEdge)")
        }

        out.append("")
        let last = all.filter { $0.kind != "widget" }.suffix(tail)
        out.append("LAST \(last.count) LINES")
        out += last.map { "  " + scrub($0.raw) }
        return out.joined(separator: "\n") + "\n"
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
