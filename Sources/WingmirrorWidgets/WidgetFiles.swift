import CryptoKit
import Foundation

/// The files that were checked are the only bytes served. A later write cannot
/// substitute a new script between checking the manifest and loading a frame.
package struct WidgetFiles: Sendable {
    package let contents: [String: Data]
    package let revision: String
    static let fileLimit = 500
    static let byteLimit = 32 * 1024 * 1024

    struct Invalid: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    package init(_ folder: URL) throws {
        let root = folder.resolvingSymlinksInPath()
        var failed = false
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in
            failed = true
            return false
        }) else { throw Invalid("the widget folder could not be read") }

        var files: [String: Data] = [:]
        var remaining = Self.byteLimit
        var directories = 0
        for case let item as URL in walker {
            // macOS may enumerate /private/var as /var (and likewise /tmp).
            // Resolve the parent only so the file itself can still be a rejected link.
            let parent = item.deletingLastPathComponent().resolvingSymlinksInPath()
            let absolute = parent.appendingPathComponent(item.lastPathComponent).path
            guard absolute.hasPrefix(root.path + "/") else { throw Invalid("a file is outside this widget") }
            let path = String(absolute.dropFirst(root.path.count + 1))
            let info = try item.resourceValues(forKeys: keys)
            guard info.isSymbolicLink == false else { throw Invalid("\(path) is a symbolic link; a widget's files must be in its own folder") }
            if info.isDirectory == true {
                directories += 1
                guard directories <= Self.fileLimit else { throw Invalid("a widget may have at most 500 subfolders") }
                continue
            }
            guard info.isRegularFile == true, let size = info.fileSize else { throw Invalid("\(path) is not a regular file") }
            guard files.count < Self.fileLimit else { throw Invalid("a widget may have at most 500 files") }
            guard size <= remaining else { throw Invalid("a widget may contain at most 32 MiB of files") }
            guard item.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"), files[path] == nil else {
                throw Invalid("the widget contains an ambiguous file path")
            }
            let data = try Data(contentsOf: item)
            guard data.count == size else { throw Invalid("\(path) changed while being read") }
            remaining -= data.count
            files[path] = data
        }
        guard !failed else { throw Invalid("the widget folder could not be read completely") }
        var hash = SHA256()
        for path in files.keys.sorted() {
            guard let data = files[path] else { continue }
            // Prefix lengths so file boundaries and path boundaries cannot be confused.
            hash.update(data: Data("\(path.utf8.count):\(path)\(data.count):".utf8))
            hash.update(data: data)
        }
        revision = hash.finalize().map { String(format: "%02x", $0) }.joined()
        contents = files
    }
}
