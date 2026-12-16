import Foundation

/// What the Claude desktop app says of one of the Claude Code sessions it runs on this Mac.
public struct DesktopSession: Equatable, Sendable {
    /// The owner has archived it in the desktop app.
    public var archived: Bool
    /// When the desktop app last saw it do anything, where it says.
    public var lastActive: Date?

    public init(archived: Bool, lastActive: Date? = nil) {
        self.archived = archived
        self.lastActive = lastActive
    }
}

/// Reads the records the Claude desktop app keeps of its local Claude Code sessions, one file
/// to a session: `<folder>/<id>/<id>/local_<id>.json`. They are another program's own files,
/// in a shape nobody has promised to keep, so they are only ever read, and taken as a hint: a
/// folder that is not there, a file that cannot be read and a record that is not laid out as
/// expected all mean that nothing is known, which leaves a session treated as any other.
///
/// Three keys are read and the rest are never looked at: `cliSessionId` (the id Claude Code's
/// hooks carry), `isArchived` and `lastActivityAt` (milliseconds). A record also holds the
/// session's title, which is the owner's words; it is not among the keys decoded, so it is
/// neither kept nor passed on.
///
/// The files are a few hundred kilobytes each, so one that has not changed since it was last
/// read is not read again. One that was read before and cannot be read now keeps its last
/// answer for as long as the file is there: it is most likely being written at this moment.
public final class DesktopSessions {
    /// No more files than this are looked at, and none larger than this is read.
    static let filesMost = 500
    static let sizeLimit = 8 * 1024 * 1024

    private struct Record: Decodable {
        let cliSessionId: String
        let isArchived: Bool
        let lastActivityAt: Double?
    }

    private let folder: URL
    private let lock = NSLock()
    /// A file as last seen: what it was (its size and when it was changed) and what it said, if anything.
    private struct Entry {
        var stamp: String
        var id: String?
        var session: DesktopSession?
    }

    private var seen: [String: Entry] = [:]

    public init(folder: URL) {
        self.folder = folder
    }

    /// Every session the desktop app lists, by the id its hooks carry. Safe to call from any thread.
    public func read() -> [String: DesktopSession] {
        lock.lock()
        defer { lock.unlock() }
        var next: [String: Entry] = [:]
        for (path, stamp) in recordFiles() {
            if let known = seen[path], known.stamp == stamp {
                next[path] = known
            } else if let fresh = DesktopSessions.record(at: path) {
                next[path] = Entry(stamp: stamp, id: fresh.id, session: fresh.session)
            } else {
                // Unreadable this time. What it said before stands; if it never said anything, nothing does.
                next[path] = Entry(stamp: stamp, id: seen[path]?.id, session: seen[path]?.session)
            }
        }
        seen = next
        var found: [String: DesktopSession] = [:]
        for entry in seen.values {
            guard let id = entry.id, let session = entry.session else { continue }
            // Two records for one session: it is archived only if both say so.
            if let other = found[id] {
                found[id] = DesktopSession(archived: other.archived && session.archived, lastActive: [other.lastActive, session.lastActive].compactMap { $0 }.max())
            } else {
                found[id] = session
            }
        }
        return found
    }

    /// The record files there are, each with its size and when it was last changed.
    private func recordFiles() -> [(path: String, stamp: String)] {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        func children(_ url: URL) -> [URL] {
            ((try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])) ?? []).sorted { $0.path < $1.path }
        }
        func isFolder(_ url: URL) -> Bool {
            let values = try? url.resourceValues(forKeys: Set(keys))
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
        var files: [(String, String)] = []
        for outer in children(folder) where isFolder(outer) {
            for inner in children(outer) where isFolder(inner) {
                for file in children(inner) where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
                    guard files.count < DesktopSessions.filesMost, let values = try? file.resourceValues(forKeys: Set(keys)),
                          values.isRegularFile == true, values.isSymbolicLink != true,
                          let size = values.fileSize, size > 0, size <= DesktopSessions.sizeLimit else { continue }
                    files.append((file.path, "\(size)-\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"))
                }
            }
        }
        return files
    }

    /// One record, if the file is one: an object with the session's id as text that is not
    /// empty, and whether it is archived as true or false. Anything else is not a record.
    static func record(at path: String) -> (id: String, session: DesktopSession)? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              !record.cliSessionId.isEmpty, record.cliSessionId.count <= 200 else { return nil }
        let active = record.lastActivityAt.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        return (record.cliSessionId, DesktopSession(archived: record.isArchived, lastActive: active))
    }
}
