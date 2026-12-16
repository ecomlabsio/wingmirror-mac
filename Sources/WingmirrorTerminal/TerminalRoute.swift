import Foundation

/// A reported tty that is a pseudo-terminal device by name (`/dev/ttys012`) and nothing else.
/// Whatever passes goes into a script, so the check is strict.
public struct TerminalDevice: Equatable {
    public let path: String

    public init?(_ tty: String?) {
        guard let tty, tty.hasPrefix("/dev/ttys") else { return nil }
        let number = tty.dropFirst("/dev/ttys".count)
        guard (1...6).contains(number.count), number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        path = tty
    }
}

/// iTerm's unique id for a session, from `ITERM_SESSION_ID` (`w0t1p0:` and then the id, a UUID).
public struct ITermSession: Equatable {
    public let id: String

    public init?(_ session: String?) {
        guard let session, let id = session.split(separator: ":", omittingEmptySubsequences: false).last else { return nil }
        let characters = Array(id)
        guard characters.count == 36 else { return nil }
        for (index, character) in characters.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                guard character == "-" else { return nil }
            } else {
                guard character.isASCII, character.isHexDigit else { return nil }
            }
        }
        self.id = String(id)
    }
}

/// One way of bringing a session's terminal to the front. `routes` gives them in the order they
/// are tried; the app works down the list until one of them does it.
public enum TerminalRoute: Equatable {
    /// Ask Terminal for the tab on a tty.
    case terminalTab(TerminalDevice)
    /// Ask iTerm for the session with an id.
    case iTermSession(ITermSession)
    /// Ask iTerm for the session on a tty.
    case iTermTab(TerminalDevice)
    /// Bring forward the app that owns the tty, whatever it is.
    case owner(TerminalDevice)
    /// Nothing usable was reported: find the app some other way.
    case search

    public static let terminalApp = "com.apple.Terminal"
    public static let iTermApp = "com.googlecode.iterm2"

    /// What to try for a session, given the terminal program, tty and session id its status line
    /// reported. Anything that is not a plain tty name or a plain session id is treated as absent,
    /// so it can never reach a script.
    public static func routes(program: String?, tty: String?, session: String?) -> [TerminalRoute] {
        let device = TerminalDevice(tty)
        var routes: [TerminalRoute] = []
        if program == "Apple_Terminal" {
            if let device { routes.append(.terminalTab(device)) }
        } else if program == "iTerm.app" {
            if let id = ITermSession(session) { routes.append(.iTermSession(id)) }
            if let device { routes.append(.iTermTab(device)) }
        }
        // Any other terminal, or a script that failed: the app that owns the tty. This tells two
        // sessions in the same folder apart, which the working directory cannot.
        if let device { routes.append(.owner(device)) }
        routes.append(.search)
        return routes
    }

    /// The app to ask and the AppleScript to ask it with, for the routes that are scripted.
    public var script: (app: String, source: String)? {
        switch self {
        case .terminalTab(let device): return (TerminalRoute.terminalApp, TerminalRoute.terminalScript(device: device))
        case .iTermSession(let session): return (TerminalRoute.iTermApp, TerminalRoute.iTermScript(property: "unique ID", value: session.id))
        case .iTermTab(let device): return (TerminalRoute.iTermApp, TerminalRoute.iTermScript(property: "tty", value: device.path))
        case .owner, .search: return nil
        }
    }

    /// Selects the Terminal tab on a tty and raises its window. The window is held by id, because
    /// taking it out of the Dock or raising it renumbers the others. Ends in an error when no tab
    /// has the tty, which is how the caller knows to fall back.
    static func terminalScript(device: TerminalDevice) -> String {
        """
        with timeout of 5 seconds
            tell application id "\(terminalApp)"
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            if (tty of t) is "\(device.path)" then
                                set found to window id (id of w)
                                set selected of t to true
                                if miniaturized of found then set miniaturized of found to false
                                set index of found to 1
                                activate
                                return
                            end if
                        end repeat
                    end try
                end repeat
            end tell
        end timeout
        error "no tab on \(device.path)"
        """
    }

    /// Selects the iTerm session whose `property` (`unique ID` or `tty`) has a value, then its tab,
    /// then its window. The window goes last: raising it renumbers the windows. Private so that
    /// only a checked id or tty can be given as the value.
    private static func iTermScript(property: String, value: String) -> String {
        """
        with timeout of 5 seconds
            tell application id "\(iTermApp)"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if (\(property) of s) is "\(value)" then
                                tell s to select
                                tell t to select
                                tell w to select
                                activate
                                return
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
        end timeout
        error "no session with \(property) \(value)"
        """
    }
}
