import CryptoKit
import Foundation

/// Installs Grok Build's terminal status hooks on request. Grok loads each JSON file in
/// its personal hooks folder. A separate file lets us leave existing hooks untouched.
public struct GrokInstaller {
    public let hooksURL: URL
    private var folder: URL { hooksURL.deletingLastPathComponent() }
    private var home: URL { folder.deletingLastPathComponent() }
    var scriptURL: URL { folder.appendingPathComponent("wingmirror-grok-build.sh") }

    public init(hooksURL: URL) {
        self.hooksURL = hooksURL
    }

    public static func standard() -> GrokInstaller {
        GrokInstaller(hooksURL: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/hooks/wingmirror.json"))
    }

    /// Grok Bot can create ~/.grok on its own. Show the terminal connection only
    /// with evidence of Build, or if the user already has a Wingmirror hook file.
    public var grokPresent: Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: home.path) else { return false }
        if files.fileExists(atPath: hooksURL.path) || files.fileExists(atPath: home.appendingPathComponent("config.toml").path) { return true }
        let user = home.deletingLastPathComponent()
        let locations = [user.appendingPathComponent(".local/bin/grok").path, home.appendingPathComponent("bin/grok").path,
                         "/opt/homebrew/bin/grok", "/usr/local/bin/grok"]
        return locations.contains { files.isExecutableFile(atPath: $0) }
    }

    public enum Problem: Error, CustomStringConvertible {
        case missingHome, missingScript, redirectedFolder(URL), protected(URL), duplicate(URL)

        public var description: String {
            switch self {
            case .missingHome: return "Start Grok Build in Terminal once, then try again."
            case .missingScript: return "The Grok Build hook script is missing from this app."
            case .redirectedFolder(let url): return "Wingmirror cannot manage the linked folder at \(url.path). Use a local hooks folder."
            case .protected(let url): return "Wingmirror left \(url.path) untouched. Review that file and move it out of the hooks folder before reconnecting."
            case .duplicate(let url): return "\(url.path) already reports Grok sessions to Wingmirror. Remove the old bridge before connecting."
            }
        }
    }

    private static let firstPreviewEvents = ["SessionStart", "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure", "SessionEnd"]
    private static let firstPreviewSHA256 = "e5ad5f295c2193ef2897d46f5b5c2f5b5dff6bb5c5cc99131aade9e57dbb093a"
    static let events = firstPreviewEvents + ["StopCancelled", "Notification"]

    private func registration(_ events: [String] = GrokInstaller.events) throws -> Data {
        let command = "/bin/sh '" + scriptURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let item: [String: Any] = ["type": "command", "command": command, "timeout": 2]
        let hooks = Dictionary(uniqueKeysWithValues: events.map { event in
            var group: [String: Any] = ["hooks": [item]]
            if event == "Notification" { group["matcher"] = "idle_prompt" }
            return (event, [group])
        })
        var bytes = try JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        bytes.append(0x0a)
        return bytes
    }

    private func script() throws -> Data {
        guard let resource = HookResources.bundle.url(forResource: "grok-build-hook", withExtension: "sh", subdirectory: "Resources")
        else { throw Problem.missingScript }
        return try Data(contentsOf: resource)
    }

    /// A manual bridge from the original setup guide may already use this filename.
    /// Treat differing contents and symlinks as user files, even on disconnect.
    private func ownedBytes(_ url: URL, _ expected: Data) throws -> Data? {
        let files = FileManager.default
        // A redirected hooks folder may be shared with a different account or project.
        if (try? files.destinationOfSymbolicLink(atPath: folder.path)) != nil { throw Problem.redirectedFolder(folder) }
        if (try? files.destinationOfSymbolicLink(atPath: url.path)) != nil { throw Problem.protected(url) }
        guard files.fileExists(atPath: url.path) else { return nil }
        // URL resource values can retain a previous size after an edit or a restore.
        // Always inspect the current file before deciding whether we own it.
        let info = try files.attributesOfItem(atPath: url.path)
        guard info[.type] as? FileAttributeType == .typeRegular, let size = info[.size] as? Int,
              size <= max(expected.count, 1177) else { throw Problem.protected(url) }
        let bytes = try Data(contentsOf: url)
        if bytes == expected { return bytes }
        // Only the exact original preview files are eligible for migration. The
        // registration includes the user's own shell-quoted absolute helper path.
        if url == hooksURL {
            if bytes == (try registration(Self.firstPreviewEvents)) { return bytes }
        } else if bytes.count == 1177,
                  SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == Self.firstPreviewSHA256 {
            return bytes
        }
        throw Problem.protected(url)
    }

    public func status() -> (installed: Bool, current: Bool) {
        guard let hooks = try? registration(), let registered = try? ownedBytes(hooksURL, hooks) else { return (false, false) }
        guard registered == hooks, let helper = try? script() else { return (true, false) }
        return (true, (try? ownedBytes(scriptURL, helper)) == helper)
    }

    private func write(_ bytes: Data, to url: URL, replacing previous: Data?) throws {
        if bytes == previous { return }
        if let previous {
            // Recheck after duplicate detection in case a user edited the file.
            guard try ownedBytes(url, bytes) == previous else { throw Problem.protected(url) }
            try bytes.write(to: url, options: .atomic)
        } else {
            try bytes.write(to: url, options: .withoutOverwriting)
        }
    }

    private func checkForDuplicates() throws {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return }
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        for entry in entries where entry.pathExtension == "json" && entry.lastPathComponent != hooksURL.lastPathComponent {
            guard let info = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= 1_048_576,
                  let data = try? Data(contentsOf: entry), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let groups = json["hooks"] as? [String: [[String: Any]]] else { continue }
            for group in groups.values.joined() {
                for hook in group["hooks"] as? [[String: Any]] ?? [] {
                    let command = hook["command"] as? String ?? ""
                    let url = hook["url"] as? String ?? ""
                    if command.contains(scriptURL.lastPathComponent) || (command.contains("wingmirror-bridge") && command.contains("grok"))
                        || url.contains("/hooks/grok/status") || url.hasSuffix("/hooks/agent/grok") {
                        throw Problem.duplicate(entry)
                    }
                }
            }
        }
    }

    @discardableResult
    public func install() throws -> Bool {
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: home.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw Problem.missingHome }
        let hooks = try registration(), helper = try script()
        let registered = try ownedBytes(hooksURL, hooks), oldHelper = try ownedBytes(scriptURL, helper)
        if registered == hooks && oldHelper == helper { return false }
        try checkForDuplicates()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(helper, to: scriptURL, replacing: oldHelper)
        do {
            try write(hooks, to: hooksURL, replacing: registered)
        } catch {
            if oldHelper != helper, (try? ownedBytes(scriptURL, helper)) == helper {
                if let oldHelper { try? oldHelper.write(to: scriptURL, options: .atomic) }
                else { try? files.removeItem(at: scriptURL) }
            }
            throw error
        }
        return true
    }

    @discardableResult
    public func uninstall() throws -> Bool {
        guard try ownedBytes(hooksURL, registration()) != nil else { return false }
        let files = FileManager.default
        try files.removeItem(at: hooksURL)
        if (try? ownedBytes(scriptURL, script())) != nil { try files.removeItem(at: scriptURL) }
        return true
    }
}
