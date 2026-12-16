import Foundation

/// Today's token totals for one agent.
public struct TokenTotals: Equatable, Sendable {
    public var input = 0
    public var output = 0
    public var cacheRead = 0
    public var cacheCreation = 0
    public var messages = 0

    public init() {}

    var json: [String: Any] {
        ["input": input, "output": output, "cache_read": cacheRead, "cache_creation": cacheCreation, "messages": messages]
    }
}

/// Adds up the tokens Claude Code used today by reading its transcripts (`~/.claude/projects/**/*.jsonl`).
///
/// Each assistant message is written to the transcript several times, once per content block, with
/// the same usage, so messages are counted once, by message id and request id. Only what was
/// appended since the last scan is read. The result is an estimate: it covers this machine's
/// transcripts only, and a day's boundary is local midnight.
///
/// Not thread-safe; call `scan()` from one queue.
public final class TranscriptUsage {
    private let root: URL
    private let now: () -> Date
    private let calendar: Calendar

    private struct Usage { var input, output, cacheRead, cacheCreation: Int }
    private var day: Date?
    private var offsets: [String: UInt64] = [:]
    private var messages: [String: Usage] = [:]

    private static let marker = Data("\"usage\"".utf8)
    private static let newline = UInt8(ascii: "\n")
    private let stamps: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    public init(root: URL, now: @escaping () -> Date = { Date() }, calendar: Calendar = .current) {
        self.root = root
        self.now = now
        self.calendar = calendar
    }

    /// Reads whatever was appended since the last call and returns the totals for today.
    public func scan() -> TokenTotals {
        let start = calendar.startOfDay(for: now())
        if day != start {
            // A new day: forget yesterday.
            day = start
            offsets = [:]
            messages = [:]
        }

        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        if let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let file as URL in files where file.pathExtension == "jsonl" {
                guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                      let modified = values.contentModificationDate, modified >= start else { continue }
                read(file, since: start)
            }
        }

        var totals = TokenTotals()
        for usage in messages.values {
            totals.input += usage.input
            totals.output += usage.output
            totals.cacheRead += usage.cacheRead
            totals.cacheCreation += usage.cacheCreation
        }
        totals.messages = messages.count
        return totals
    }

    private func read(_ file: URL, since start: Date) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        var offset = offsets[file.path] ?? 0
        let size = (try? handle.seekToEnd()) ?? 0
        if size < offset { offset = 0 }   // the file was replaced
        guard size > offset, (try? handle.seek(toOffset: offset)) != nil else { return }

        var carry = Data()
        while let chunk = try? handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            carry.append(chunk)
            // Only whole lines are consumed; a line still being written is left for next time.
            while let end = carry.firstIndex(of: TranscriptUsage.newline) {
                let line = carry[carry.startIndex..<end]
                offset += UInt64(line.count + 1)
                if line.range(of: TranscriptUsage.marker) != nil { count(line, since: start) }
                carry = carry[(end + 1)...]
            }
            if carry.startIndex > 8 * 1024 * 1024 { carry = Data(carry) }   // drop the consumed prefix
        }
        offsets[file.path] = offset
    }

    private func count(_ line: Data, since start: Date) {
        guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              entry["type"] as? String == "assistant",
              let message = entry["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              // Messages Claude Code writes itself (errors, interruptions) cost nothing.
              message["model"] as? String != "<synthetic>",
              let stamp = entry["timestamp"] as? String, let date = stamps.date(from: stamp), date >= start else { return }
        func number(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        let key = "\((message["id"] as? String) ?? "")|\((entry["requestId"] as? String) ?? "")"
        guard key != "|" else { return }
        // Later copies of the same message replace earlier ones, so a count is never doubled.
        messages[key] = Usage(input: number("input_tokens"), output: number("output_tokens"),
                              cacheRead: number("cache_read_input_tokens"), cacheCreation: number("cache_creation_input_tokens"))
    }
}
