import Foundation

/// Adds Wingmirror's notify shim to Codex's `config.toml`, and takes it out again.
///
/// Codex has one `notify` program. The shim is put first in that list and whatever was there is
/// left after it; the shim forwards the event to the bus and then runs the rest, so an existing
/// notify program keeps working. Only the top-level `notify` key is touched, as text, and the
/// file is backed up first. Removing keeps any edits to the list made since installation. A file whose
/// top-level settings cannot be followed with certainty is refused rather than guessed at.
public struct CodexInstaller {
    public var configURL: URL
    public var supportDirectory: URL
    public var now: () -> Date = { Date() }

    public init(configURL: URL, supportDirectory: URL) {
        self.configURL = configURL
        self.supportDirectory = supportDirectory
    }

    public static func standard() -> CodexInstaller {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return CodexInstaller(configURL: home.appendingPathComponent(".codex/config.toml"),
                              supportDirectory: home.appendingPathComponent("Library/Application Support/Wingmirror/hooks"))
    }

    public enum CodexError: Error, CustomStringConvertible {
        case noConfig(URL)
        case unreadableNotify
        case unclearStructure(line: Int, String)
        case missingScript

        public var description: String {
            switch self {
            case .noConfig(let url): return "\(url.path) does not exist; Codex does not seem to be set up on this Mac"
            case .unreadableNotify: return "the notify setting in Codex's config is not a plain list of strings; nothing was changed"
            case .unclearStructure(let line, let reason): return "could not follow Codex's config at line \(line) (\(reason)), so it is not safe to say whether notify is already set; nothing was changed"
            case .missingScript: return "the notify script is missing from the build"
            }
        }
    }

    var scriptURL: URL { supportDirectory.appendingPathComponent("codex-notify.sh") }
    var stateURL: URL { supportDirectory.appendingPathComponent("codex-state.json") }

    public var isInstalled: Bool {
        guard let text = try? String(contentsOf: configURL, encoding: .utf8), let found = (try? CodexInstaller.findNotify(in: text)) ?? nil else { return false }
        return found.values.first == scriptURL.path
    }

    /// Whether Codex has a config to add to.
    public var codexPresent: Bool { FileManager.default.fileExists(atPath: configURL.path) }

    // MARK: install and uninstall

    @discardableResult
    public func install() throws -> URL? {
        guard codexPresent else { throw CodexError.noConfig(configURL) }
        let target = configURL.resolvingSymlinksInPath()
        let text = try String(contentsOf: target, encoding: .utf8)
        let found = try CodexInstaller.findNotify(in: text)
        if found?.values.first == scriptURL.path { return nil }   // already there

        try writeScript()
        let backup = try backUp(target)
        let original = found.map { String(text.unicodeScalars[$0.range]) }
        let state: [String: Any] = ["original_notify": original ?? NSNull()]
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: state).write(to: stateURL, options: .atomic)

        // The file is edited as scalars: a CRLF line break is one Character but two scalars.
        let lineEnding = CodexInstaller.lineEnding(of: text)
        var next = text.unicodeScalars
        if let found {
            // Keep the owner's argument list, comments and formatting in place.
            let prefix = CodexInstaller.quoted(scriptURL.path) + ","
            next.insert(contentsOf: prefix.unicodeScalars, at: found.arrayStart)
        } else {
            // Top-level keys must come before the first table, so the start of the file is the safe place.
            let entry = CodexInstaller.render([scriptURL.path], lineEnding: lineEnding)
            next.insert(contentsOf: (entry + lineEnding).unicodeScalars, at: next.startIndex)
        }
        try write(String(next), to: target)
        return backup
    }

    @discardableResult
    public func uninstall() throws -> URL? {
        guard codexPresent else { return nil }
        let target = configURL.resolvingSymlinksInPath()
        let text = try String(contentsOf: target, encoding: .utf8)
        guard let found = try CodexInstaller.findNotify(in: text), found.values.first == scriptURL.path else { return nil }

        let backup = try backUp(target)
        let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))) as? [String: Any]
        var next = text.unicodeScalars
        let original = state?["original_notify"] as? String
        let previous = original.flatMap { try? Self.findNotify(in: $0) }
        if let original, let previous, previous.range == original.startIndex..<original.endIndex,
           Self.render([scriptURL.path] + previous.values, lineEnding: Self.lineEnding(of: text)) == String(next[found.range]) {
            // Earlier versions rewrote the entire key. Restore its original spelling only
            // when the installed text is still exactly what that version wrote.
            next.replaceSubrange(found.range, with: original.unicodeScalars)
        } else if found.values.count > 1 || previous?.values.isEmpty == true {
            // Remove only the shim and the comma after it, even if the owner re-formatted
            // the line or changed the program while Wingmirror was connected.
            var start = found.arrayStart
            Self.skipBlank(next, &start, acrossLines: true)
            var end = start
            try Self.skipString(next, &end)
            var comma = end
            Self.skipBlank(next, &comma, acrossLines: true)
            if comma < next.endIndex, next[comma] == "," { next.remove(at: comma) }
            next.removeSubrange(start..<end)
        } else {
            // Only the shim remains. Take the line out, with its line break.
            var end = found.range.upperBound
            if end < next.endIndex, next[end] == "\r" { end = next.index(after: end) }
            if end < next.endIndex, next[end] == "\n" {
                end = next.index(after: end)
            } else {
                end = found.range.upperBound
            }
            next.removeSubrange(found.range.lowerBound..<end)
        }
        try write(String(next), to: target)
        try? FileManager.default.removeItem(at: stateURL)
        return backup
    }

    // MARK: the notify key, as text

    struct Notify {
        /// From the start of the key to the closing bracket, as positions in the text's scalars.
        let range: Range<String.Index>
        /// The position just after the opening bracket.
        let arrayStart: String.Index
        let values: [String]
    }

    private typealias Scalars = String.UnicodeScalarView

    /// The top-level `notify = [ … ]`, or nil if there is none. Throws if it is there but is not a
    /// list of strings, or if the settings above it cannot be followed. A `notify` inside a table
    /// belongs to something else and is ignored.
    ///
    /// The top level ends at the first table header, and a line starting with `[` is only a header
    /// where a setting could start: the same line inside a multi-line list or string is part of
    /// that value. So every value on the way is read through to its end, strings and brackets
    /// included. The text is read as scalars because a CRLF line break is a single Character.
    static func findNotify(in text: String) throws -> Notify? {
        let scalars = text.unicodeScalars
        var position = scalars.startIndex
        while true {
            skipBlank(scalars, &position, acrossLines: true)
            guard position < scalars.endIndex else { return nil }
            if scalars[position] == "[" { return nil }   // the first table: top-level keys are over
            let start = position
            let key = try readKey(scalars, &position)
            if key.first == "notify" {
                // `notify.program = …` makes notify a table, and a list cannot be put beside that.
                guard key.count == 1 else { throw CodexError.unreadableNotify }
                skipBlank(scalars, &position, acrossLines: true)
                guard position < scalars.endIndex, scalars[position] == "[" else { throw CodexError.unreadableNotify }
                position = scalars.index(after: position)
                let arrayStart = position
                let values = try parseArray(scalars, from: &position)
                return Notify(range: start..<position, arrayStart: arrayStart, values: values)
            }
            try skipValue(scalars, &position)
        }
    }

    /// The line break the file uses, taken from its first one, so added lines match the rest.
    static func lineEnding(of text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(of: "\n"), first > scalars.startIndex else { return "\n" }
        return scalars[scalars.index(before: first)] == "\r" ? "\r\n" : "\n"
    }

    private static func unclear(_ text: Scalars, at index: String.Index, _ reason: String) -> CodexError {
        .unclearStructure(line: 1 + text[..<index].filter { $0 == "\n" }.count, reason)
    }

    /// Skips spaces and tabs, and with `acrossLines` also line breaks and comments.
    private static func skipBlank(_ text: Scalars, _ position: inout String.Index, acrossLines: Bool) {
        while position < text.endIndex {
            let scalar = text[position]
            if scalar == " " || scalar == "\t" {
                position = text.index(after: position)
            } else if acrossLines, scalar == "\n" || scalar == "\r" {
                position = text.index(after: position)
            } else if acrossLines, scalar == "#" {
                position = text[position...].firstIndex(of: "\n") ?? text.endIndex
            } else {
                return
            }
        }
    }

    /// Reads a key, dotted or not, up to and including its `=`. A quoted part is returned as written.
    private static func readKey(_ text: Scalars, _ position: inout String.Index) throws -> [String] {
        let start = position
        var parts: [String] = []
        while true {
            skipBlank(text, &position, acrossLines: false)
            var part = Scalars()
            if position < text.endIndex, text[position] == "\"" || text[position] == "'" {
                let quote = text[position]
                position = text.index(after: position)
                while true {
                    guard position < text.endIndex, text[position] != "\n" else { throw unclear(text, at: start, "a quoted key is not closed") }
                    let scalar = text[position]
                    position = text.index(after: position)
                    if scalar == quote { break }
                    part.append(scalar)
                    if scalar == "\\", quote == "\"", position < text.endIndex, text[position] != "\n" {
                        part.append(text[position])
                        position = text.index(after: position)
                    }
                }
            } else {
                while position < text.endIndex, isBareKey(text[position]) {
                    part.append(text[position])
                    position = text.index(after: position)
                }
                guard !part.isEmpty else { throw unclear(text, at: start, "the line is not a setting") }
            }
            parts.append(String(part))
            skipBlank(text, &position, acrossLines: false)
            guard position < text.endIndex, text[position] == "=" || text[position] == "." else { throw unclear(text, at: start, "the line is not a setting") }
            let separator = text[position]
            position = text.index(after: position)
            if separator == "=" { return parts }
        }
    }

    private static func isBareKey(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "_", "-": return true
        default: return false
        }
    }

    /// Moves `position` from just after a `=` to the end of the value's last line. Lists and inline
    /// tables are followed across lines until every bracket is closed.
    private static func skipValue(_ text: Scalars, _ position: inout String.Index) throws {
        let start = position
        var closers: [Unicode.Scalar] = []
        var empty = true
        scan: while position < text.endIndex {
            let scalar = text[position]
            switch scalar {
            case "\n":
                if closers.isEmpty { break scan }
                position = text.index(after: position)
            case "#":
                // A comment runs to the end of the line, and a quote inside it opens nothing.
                position = text[position...].firstIndex(of: "\n") ?? text.endIndex
            case " ", "\t", "\r":
                position = text.index(after: position)
            case "\"", "'":
                try skipString(text, &position)
                empty = false
            case "[", "{":
                closers.append(scalar == "[" ? "]" : "}")
                position = text.index(after: position)
                empty = false
            case "]", "}":
                guard closers.popLast() == scalar else { throw unclear(text, at: position, "a closing bracket has nothing to close") }
                position = text.index(after: position)
            default:
                position = text.index(after: position)
                empty = false
            }
        }
        guard closers.isEmpty else { throw unclear(text, at: start, "a list or inline table is not closed") }
        guard !empty else { throw unclear(text, at: start, "a key has no value") }
    }

    /// Moves `position` past the string that starts at it: basic or literal, on one line or many.
    private static func skipString(_ text: Scalars, _ position: inout String.Index) throws {
        let start = position
        let quote = text[position]
        func quotes() -> Int { text[position...].prefix { $0 == quote }.count }

        let opening = quotes()
        if opening == 2 {   // an empty string
            position = text.index(position, offsetBy: 2)
            return
        }
        let multiline = opening >= 3
        position = text.index(position, offsetBy: multiline ? 3 : 1)
        while position < text.endIndex {
            let scalar = text[position]
            if scalar == "\\", quote == "\"" {
                // An escape: whatever follows is not a closing quote.
                position = text.index(after: position)
                if position < text.endIndex, multiline || text[position] != "\n" { position = text.index(after: position) }
            } else if scalar == quote {
                let run = quotes()
                if !multiline {
                    position = text.index(after: position)
                    return
                }
                if run >= 3 {
                    // Up to two quotes may sit directly inside the closing three.
                    position = text.index(position, offsetBy: min(run, 5))
                    return
                }
                position = text.index(position, offsetBy: run)
            } else if scalar == "\n", !multiline {
                break
            } else {
                position = text.index(after: position)
            }
        }
        throw unclear(text, at: start, multiline ? "a multi-line string is not closed" : "a string is not closed")
    }

    /// Reads the remainder of a TOML array of strings, including the closing bracket.
    private static func parseArray(_ text: Scalars, from position: inout String.Index) throws -> [String] {
        var values: [String] = []
        var needsComma = false
        while true {
            skipBlank(text, &position, acrossLines: true)
            guard position < text.endIndex else { throw CodexError.unreadableNotify }
            let quote = text[position]
            if quote == "]" {
                position = text.index(after: position)
                return values
            }
            if needsComma {
                guard quote == "," else { throw CodexError.unreadableNotify }
                needsComma = false
                position = text.index(after: position)
                continue
            }
            guard quote == "\"" || quote == "'" else { throw CodexError.unreadableNotify }
            // Three quotes open a multi-line string, which a program path has no use for.
            if text[position...].prefix(3).elementsEqual([quote, quote, quote]) { throw CodexError.unreadableNotify }
            position = text.index(after: position)
            var value = Scalars()
            var closed = false
            while position < text.endIndex {
                let next = text[position]
                position = text.index(after: position)
                if next == quote {
                    closed = true
                    break
                }
                if next == "\n" { throw CodexError.unreadableNotify }
                if next == "\\", quote == "\"", position < text.endIndex {
                    let escaped = text[position]
                    position = text.index(after: position)
                    switch escaped {
                    case "n": value.append("\n")
                    case "t": value.append("\t")
                    case "\"", "\\": value.append(escaped)
                    default: throw CodexError.unreadableNotify   // an escape this does not handle
                    }
                } else {
                    value.append(next)
                }
            }
            guard closed else { throw CodexError.unreadableNotify }
            values.append(String(value))
            needsComma = true
        }
    }

    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    static func render(_ values: [String], lineEnding: String = "\n") -> String {
        let lines = values.map { "    " + quoted($0) + "," }
        return "notify = [" + lineEnding + lines.joined(separator: lineEnding) + lineEnding + "]"
    }

    // MARK: files

    private func backUp(_ url: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = "\(url.lastPathComponent).wingmirror-backup-\(formatter.string(from: now()))"
        var copy = url.deletingLastPathComponent().appendingPathComponent(stem)
        var suffix = 1
        while FileManager.default.fileExists(atPath: copy.path) {
            suffix += 1
            copy = url.deletingLastPathComponent().appendingPathComponent("\(stem)-\(suffix)")
        }
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func write(_ text: String, to url: URL) throws {
        let permissions = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
        try Data(text.utf8).write(to: url, options: .atomic)
        if let permissions { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path) }
    }

    private func writeScript() throws {
        guard let source = HookResources.bundle.url(forResource: "codex-notify", withExtension: "sh", subdirectory: "Resources") else { throw CodexError.missingScript }
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try Data(contentsOf: source).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }
}
