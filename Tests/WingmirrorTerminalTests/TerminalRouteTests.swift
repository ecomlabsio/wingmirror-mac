import XCTest
@testable import WingmirrorTerminal

/// What a session reports about its terminal ends up inside an AppleScript, so these are mostly
/// about what is refused. Nothing here runs a script or brings an app forward.
final class TerminalRouteTests: XCTestCase {
    let id = "6F2C1A9E-3B47-4D10-9C5E-0A1B2C3D4E5F"

    /// Things a status line should never report, each of which would break out of a quoted string
    /// or add a line to a script if it were pasted in.
    let hostile = [
        "\" & (do shell script \"id\") & \"",
        "\"\nactivate application \"Finder\"\n\"",
        "\\\"",
        "\\",
        "\"",
        "\n",
        "\r\n",
        "'; rm -rf ~; '",
        "\u{201D}",
        "\u{0}",
    ]

    // MARK: ttys

    func testAcceptsPseudoTerminalsByName() {
        for tty in ["/dev/ttys0", "/dev/ttys012", "/dev/ttys000", "/dev/ttys123456"] {
            XCTAssertEqual(TerminalDevice(tty)?.path, tty)
        }
    }

    func testRejectsAnythingThatIsNotAPseudoTerminalName() {
        let wrong = [
            nil, "", "ttys012", "/dev/ttys", "/dev/ttys1234567", "/dev/tty", "/dev/ttyp1", "/dev/console", "/dev/ttys01a", "/dev/ttys-1",
            "/dev/ttys 1", " /dev/ttys012", "/dev/ttys012 ", "/dev/ttys012/", "/dev/../dev/ttys012", "/DEV/TTYS012", "not a tty",
        ]
        for tty in wrong { XCTAssertNil(TerminalDevice(tty), "\(String(describing: tty))") }
    }

    func testRejectsDigitsThatOnlyLookLikeDigits() {
        // Arabic-Indic and full-width digits count as numbers, and a mark can ride on an ASCII one.
        for tty in ["/dev/ttys\u{0663}", "/dev/ttys\u{FF11}\u{FF12}", "/dev/ttys1\u{0301}", "/dev/ttys\u{0301}1", "/dev/ttys\u{00B2}"] {
            XCTAssertNil(TerminalDevice(tty), tty)
        }
    }

    func testRejectsATtyWithAnythingSmuggledIn() {
        for extra in hostile {
            XCTAssertNil(TerminalDevice("/dev/ttys012" + extra), "after: \(extra.debugDescription)")
            XCTAssertNil(TerminalDevice(extra + "/dev/ttys012"), "before: \(extra.debugDescription)")
            XCTAssertNil(TerminalDevice("/dev/ttys" + extra + "012"), "inside: \(extra.debugDescription)")
            XCTAssertNil(TerminalDevice(extra))
        }
    }

    // MARK: iTerm session ids

    func testAcceptsAnITermSessionIdWithOrWithoutItsPrefix() {
        XCTAssertEqual(ITermSession("w0t1p0:\(id)")?.id, id)
        XCTAssertEqual(ITermSession(id)?.id, id)
        XCTAssertEqual(ITermSession(id.lowercased())?.id, id.lowercased())
    }

    func testOnlyTheIdIsKeptFromAnITermSession() {
        // Whatever comes before the last colon is dropped, so it cannot matter what it says.
        for extra in hostile {
            XCTAssertEqual(ITermSession(extra + ":" + id)?.id, id, extra.debugDescription)
        }
    }

    func testRejectsAnythingThatIsNotASessionId() {
        let wrong = [
            nil, "", "w0t1p0", "w0t1p0:", "\(id):", ":", String(id.dropLast()), id + "0", id.replacingOccurrences(of: "-", with: ""),
            id.replacingOccurrences(of: "-", with: "_"), "G" + id.dropFirst(), "{\(id)}", " " + id, id + " ",
            "6F2C1A9E3-B47-4D10-9C5E-0A1B2C3D4E5F",
        ]
        for session in wrong { XCTAssertNil(ITermSession(session), "\(String(describing: session))") }
    }

    func testRejectsAnIdWithAnythingSmuggledIn() {
        for extra in hostile {
            XCTAssertNil(ITermSession(id + extra), "after: \(extra.debugDescription)")
            XCTAssertNil(ITermSession("w0t1p0:" + extra + id), "before: \(extra.debugDescription)")
            // The same length as an id, so only the character check can refuse it.
            let padded = extra + id.dropFirst(extra.count)
            XCTAssertEqual(padded.count, 36)
            XCTAssertNil(ITermSession(padded), "in place: \(extra.debugDescription)")
            let tail = id.dropLast(extra.count) + extra
            XCTAssertNil(ITermSession(String(tail)), "at the end: \(extra.debugDescription)")
        }
        // Full-width hex digits are hex digits to Unicode, and not to iTerm.
        XCTAssertNil(ITermSession("\u{FF16}" + id.dropFirst()))
        XCTAssertNil(ITermSession("6\u{0301}" + id.dropFirst()))
    }

    // MARK: scripts

    /// The script with every copy of a value taken out, to compare against the same script built
    /// for a different value: what is left must not depend on what was reported.
    func frame(_ script: String, without value: String) -> String {
        script.replacingOccurrences(of: value, with: "<value>")
    }

    func testTheTerminalScriptAsksForTheTabOnTheTty() throws {
        let device = try XCTUnwrap(TerminalDevice("/dev/ttys012"))
        let script = try XCTUnwrap(TerminalRoute.terminalTab(device).script)
        XCTAssertEqual(script.app, "com.apple.Terminal")
        XCTAssertTrue(script.source.contains("tell application id \"com.apple.Terminal\""))
        XCTAssertTrue(script.source.contains("if (tty of t) is \"/dev/ttys012\" then"))
        XCTAssertTrue(script.source.hasSuffix("error \"no tab on /dev/ttys012\""), "ends in an error when no tab matched, so the caller falls back")
        XCTAssertEqual(script.source.components(separatedBy: "/dev/ttys012").count - 1, 2)
        XCTAssertEqual(script.source.filter { $0 == "\"" }.count, 6, "three quoted strings, all closed")
    }

    func testTheTtyIsTheOnlyPartOfTheTerminalScriptThatVaries() throws {
        let one = try XCTUnwrap(TerminalRoute.routes(program: "Apple_Terminal", tty: "/dev/ttys012", session: "ignored\" & quit").first?.script)
        let other = try XCTUnwrap(TerminalRoute.routes(program: "Apple_Terminal", tty: "/dev/ttys7", session: nil).first?.script)
        XCTAssertEqual(frame(one.source, without: "/dev/ttys012"), frame(other.source, without: "/dev/ttys7"))
        XCTAssertFalse(one.source.contains("ignored"))
    }

    func testTheITermScriptsAskBySessionIdAndByTty() throws {
        let session = try XCTUnwrap(ITermSession("w0t1p0:\(id)"))
        let byId = try XCTUnwrap(TerminalRoute.iTermSession(session).script)
        XCTAssertEqual(byId.app, "com.googlecode.iterm2")
        XCTAssertTrue(byId.source.contains("tell application id \"com.googlecode.iterm2\""))
        XCTAssertTrue(byId.source.contains("if (unique ID of s) is \"\(id)\" then"))
        XCTAssertTrue(byId.source.hasSuffix("error \"no session with unique ID \(id)\""))
        XCTAssertFalse(byId.source.contains("w0t1p0"), "the prefix is not part of the id")

        let device = try XCTUnwrap(TerminalDevice("/dev/ttys004"))
        let byTty = try XCTUnwrap(TerminalRoute.iTermTab(device).script)
        XCTAssertEqual(byTty.app, "com.googlecode.iterm2")
        XCTAssertTrue(byTty.source.contains("if (tty of s) is \"/dev/ttys004\" then"))
        XCTAssertTrue(byTty.source.hasSuffix("error \"no session with tty /dev/ttys004\""))
        // Apart from what is matched on, the two are the same script.
        XCTAssertEqual(frame(byId.source, without: id).replacingOccurrences(of: "unique ID", with: "tty"), frame(byTty.source, without: "/dev/ttys004"))
    }

    func testTheOtherRoutesHaveNoScript() throws {
        let device = try XCTUnwrap(TerminalDevice("/dev/ttys012"))
        XCTAssertNil(TerminalRoute.owner(device).script)
        XCTAssertNil(TerminalRoute.search.script)
    }

    func testNothingHostileReachesAScriptByAnyRoute() {
        let programs = ["Apple_Terminal", "iTerm.app", "ghostty", nil]
        var scripts = 0
        for program in programs {
            for extra in hostile {
                let reports: [(tty: String?, session: String?)] = [
                    (extra, extra), ("/dev/ttys012" + extra, id + extra), (extra + "/dev/ttys012", extra + id),
                    ("/dev/ttys012", extra), (extra, id), ("/dev/ttys012", extra + ":" + id),
                ]
                for report in reports {
                    for route in TerminalRoute.routes(program: program, tty: report.tty, session: report.session) {
                        guard let script = route.script else { continue }
                        scripts += 1
                        // Take out the only two values that may appear; what is left is the fixed text.
                        let rest = script.source.replacingOccurrences(of: "/dev/ttys012", with: "").replacingOccurrences(of: id, with: "")
                        for line in extra.split(whereSeparator: \.isNewline) where line.count > 1 {
                            XCTAssertFalse(rest.contains(line), "\(line.debugDescription) reached a script")
                        }
                        XCTAssertFalse(rest.contains("\\"))
                        XCTAssertFalse(rest.contains("do shell script"))
                        XCTAssertFalse(rest.contains("Finder"))
                        XCTAssertEqual(script.source.filter { $0 == "\"" }.count, 6, "no extra quote in: \(script.source)")
                        XCTAssertEqual(script.source.split(whereSeparator: \.isNewline).count, script.app == TerminalRoute.terminalApp ? 19 : 18, "no extra line")
                    }
                }
            }
        }
        XCTAssertGreaterThan(scripts, 0, "some of these reports do lead to a script, built from the part that was valid")
    }

    // MARK: which way to go

    func testTerminalWithATtyAsksTerminalThenFallsBackToTheTtysOwner() throws {
        let device = try XCTUnwrap(TerminalDevice("/dev/ttys012"))
        XCTAssertEqual(TerminalRoute.routes(program: "Apple_Terminal", tty: "/dev/ttys012", session: nil), [.terminalTab(device), .owner(device), .search])
    }

    func testTerminalWithoutATtyCanOnlySearch() {
        XCTAssertEqual(TerminalRoute.routes(program: "Apple_Terminal", tty: nil, session: nil), [.search])
        XCTAssertEqual(TerminalRoute.routes(program: "Apple_Terminal", tty: "/dev/console", session: id), [.search], "a session id means nothing to Terminal")
    }

    func testITermIsAskedBySessionIdFirstThenByTty() throws {
        let device = try XCTUnwrap(TerminalDevice("/dev/ttys004"))
        let session = try XCTUnwrap(ITermSession(id))
        XCTAssertEqual(TerminalRoute.routes(program: "iTerm.app", tty: "/dev/ttys004", session: "w0t1p0:\(id)"),
                       [.iTermSession(session), .iTermTab(device), .owner(device), .search])
        XCTAssertEqual(TerminalRoute.routes(program: "iTerm.app", tty: nil, session: id), [.iTermSession(session), .search])
    }

    func testITermWithOnlyATtyIsAskedByTty() throws {
        let device = try XCTUnwrap(TerminalDevice("/dev/ttys004"))
        XCTAssertEqual(TerminalRoute.routes(program: "iTerm.app", tty: "/dev/ttys004", session: nil), [.iTermTab(device), .owner(device), .search])
        XCTAssertEqual(TerminalRoute.routes(program: "iTerm.app", tty: "/dev/ttys004", session: "w0t1p0:not-an-id"), [.iTermTab(device), .owner(device), .search])
    }

    func testITermWithNeitherCanOnlySearch() {
        XCTAssertEqual(TerminalRoute.routes(program: "iTerm.app", tty: nil, session: nil), [.search])
        XCTAssertEqual(TerminalRoute.routes(program: "iTerm.app", tty: "", session: ""), [.search])
    }

    func testOtherTerminalsAreFoundFromTheTtyAndNeverScripted() throws {
        let device = try XCTUnwrap(TerminalDevice("/dev/ttys012"))
        for program in ["ghostty", "WezTerm", "vscode", "tmux", "apple_terminal", "iTerm", "", nil] {
            let routes = TerminalRoute.routes(program: program, tty: "/dev/ttys012", session: id)
            XCTAssertEqual(routes, [.owner(device), .search], "\(String(describing: program))")
            XCTAssertTrue(routes.allSatisfy { $0.script == nil })
            XCTAssertEqual(TerminalRoute.routes(program: program, tty: nil, session: id), [.search])
        }
    }

    func testEveryListEndsWithTheSearch() {
        for program in ["Apple_Terminal", "iTerm.app", "kitty", nil] {
            for tty in ["/dev/ttys012", "bad", nil] {
                for session in [id, "bad", nil] {
                    XCTAssertEqual(TerminalRoute.routes(program: program, tty: tty, session: session).last, .search)
                }
            }
        }
    }
}
