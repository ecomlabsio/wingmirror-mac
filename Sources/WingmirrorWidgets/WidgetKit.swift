import Foundation

/// Making a widget: a starting folder, a check that a folder is a well-formed widget, and a
/// single file to hand to someone else.
public enum WidgetKit {
    public struct Problem: Equatable, CustomStringConvertible, Sendable {
        public enum Level: String, Sendable { case error, warning }
        public var level: Level
        public var message: String
        public var description: String { "\(level.rawValue): \(message)" }
    }

    public enum KitError: Error, CustomStringConvertible {
        case exists(URL)
        case badID(String)
        case invalid([Problem])
        case packFailed(String)

        public var description: String {
            switch self {
            case .exists(let url): return "\(url.path) already exists"
            case .badID(let id): return "\"\(id)\" is not a usable widget id: use lower-case letters, digits and hyphens, not starting with a hyphen, up to 40 characters"
            case .invalid(let problems): return "the widget has errors:\n" + problems.map { "  \($0)" }.joined(separator: "\n")
            case .packFailed(let reason): return "could not pack the widget: \(reason)"
            }
        }
    }

    public static let topics = ["sessions", "pending", "usage", "activity", "display", "clock", "pages", "status", "cards", "system", "git", "grid", "shopify", "connections", "tally", "hidden"]
    public static let actions = ["resolve_pending", "open_terminal", "set_display", "show_page", "edit_layout", "show_ambient", "run_action", "answer_pending", "dismiss_card", "remember", "hide_session", "end_session", "show_hidden"]
    /// Actions the panel carries out only for the widgets that come with the app. A widget of
    /// the owner's own may list one without that being a mistake, but it will be refused.
    public static let builtInActions = ["play_effect"]
    /// Actions that reach outside the panel. The panel's page and the bus keep the same list
    /// (`GUARDED` in host.js, `Bus.guardedActions`); a test holds the three to one another.
    public static let guardedActions = ["resolve_pending", "answer_pending", "open_terminal", "set_display", "run_action", "hide_session", "end_session"]
    public static let settingTypes = ["toggle", "slider", "select", "colour", "text"]
    public static let gridColumns = 12
    public static let gridRows = 4

    public static func isValidID(_ id: String) -> Bool {
        // A leading hyphen would make the folder name read as an option to the tools it is handed to.
        !id.isEmpty && id.count <= 40 && !id.hasPrefix("-") && id.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" }
    }

    // MARK: validate

    /// Everything wrong with a widget folder. Errors keep the widget off the panel; warnings do not.
    public static func validate(_ folder: URL) -> [Problem] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [Problem(level: .error, message: "manifest.json is missing")] }
        do { return validate(try WidgetFiles(folder), id: folder.lastPathComponent) }
        catch { return [Problem(level: .error, message: String(describing: error))] }
    }

    package static func validate(_ files: WidgetFiles, id: String) -> [Problem] {
        var problems: [Problem] = []
        func error(_ message: String) { problems.append(Problem(level: .error, message: message)) }
        func warning(_ message: String) { problems.append(Problem(level: .warning, message: message)) }

        if !isValidID(id) { error("the folder name \"\(id)\" is the widget's id and must be lower-case letters, digits and hyphens, not starting with a hyphen, up to 40 characters") }

        guard let data = files.contents["manifest.json"] else {
            error("manifest.json is missing")
            return problems
        }
        guard let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            error("manifest.json is not a JSON object")
            return problems
        }

        if let declared = manifest["id"] as? String, declared != id { error("manifest id \"\(declared)\" does not match the folder name \"\(id)\"") }
        if (manifest["name"] as? String)?.isEmpty != false { error("manifest needs a name") }
        if manifest["version"] as? String == nil { warning("manifest has no version") }

        if let sizes = manifest["sizes"] as? [[Int]], !sizes.isEmpty {
            for size in sizes {
                guard size.count == 2 else { error("each size is [columns, rows]"); continue }
                if !(1...gridColumns).contains(size[0]) || !(1...gridRows).contains(size[1]) {
                    error("size \(size[0]) × \(size[1]) does not fit the \(gridColumns) × \(gridRows) grid")
                }
            }
        } else {
            error("manifest needs sizes, a list of [columns, rows] the widget can be drawn at")
        }
        // Optional: the least and most the widget can be, for one that copes with any size
        // between. Counted like sizes, and halves are allowed.
        for key in ["min_size", "max_size"] {
            guard let value = manifest[key] else { continue }
            guard let pair = value as? [Double], pair.count == 2 else { error("\(key) is [columns, rows]"); continue }
            let halves = pair.allSatisfy { ($0 * 2).rounded() == $0 * 2 }
            if !halves || !(0.5...Double(gridColumns)).contains(pair[0]) || !(0.5...Double(gridRows)).contains(pair[1]) {
                error("\(key) \(pair[0]) × \(pair[1]) must be in half cells within the \(gridColumns) × \(gridRows) grid")
            }
        }

        for topic in manifest["data"] as? [String] ?? [] where !topics.contains(topic) { error("unknown data topic \"\(topic)\"; the topics are \(topics.joined(separator: ", "))") }
        if let data = manifest["data"], !(data is [String]) { error("data must be a list of topic names") }

        for action in manifest["actions"] as? [String] ?? [] {
            if builtInActions.contains(action) {
                warning("\"\(action)\" is carried out only for the widgets that come with the app; for any other it is refused")
            } else if !actions.contains(action) {
                error("unknown action \"\(action)\"; the actions are \(actions.joined(separator: ", "))")
            } else if guardedActions.contains(action) {
                warning("\"\(action)\" reaches outside the panel; it works only after the owner grants it from the menubar, and any change to the widget cancels the grant")
            }
        }
        if let listed = manifest["actions"], !(listed is [String]) { error("actions must be a list of action names") }

        if let network = manifest["network"] {
            if let hosts = network as? [String] {
                for host in hosts where !validHost(host) {
                    error("network entry \"\(host)\" must be a bare host name such as api.example.com")
                }
            } else {
                error("network must be a list of host names")
            }
        }

        var keys = Set<String>()
        for entry in manifest["settings"] as? [[String: Any]] ?? [] {
            guard let key = entry["key"] as? String, !key.isEmpty else { error("every setting needs a key"); continue }
            if !keys.insert(key).inserted { error("setting \"\(key)\" is listed twice") }
            guard let type = entry["type"] as? String, settingTypes.contains(type) else {
                error("setting \"\(key)\" needs a type: \(settingTypes.joined(separator: ", "))")
                continue
            }
            if entry["default"] == nil { warning("setting \"\(key)\" has no default") }
            if type == "select", (entry["options"] as? [Any])?.isEmpty != false { error("setting \"\(key)\" is a select and needs options") }
            // Optional: a line under the setting saying what it changes.
            if let said = entry["description"] {
                if let line = said as? String {
                    if line.count > 70 { warning("setting \"\(key)\" has a description of \(line.count) characters; the panel has room for about 60 on one line") }
                } else {
                    error("setting \"\(key)\" has a description that is not text")
                }
            }
        }
        if let settings = manifest["settings"], !(settings is [[String: Any]]) { error("settings must be a list of objects") }

        if let page = files.contents["index.html"], let html = String(data: page, encoding: .utf8) {
            if !html.contains("/web/sdk/wm.js") { error("index.html must load the SDK: <script src=\"/web/sdk/wm.js\"></script>") }
            if !html.contains("/web/tokens.css") { warning("index.html does not load /web/tokens.css, so it will not have the panel's fonts and colours") }
            // Anything loaded from another site is blocked by the page's security policy.
            for marker in ["src=\"http", "src='http", "href=\"http", "href='http", "@import url(http", "url(http"] where html.contains(marker) {
                warning("index.html loads something from another site (\(marker)…); the panel blocks that, so ship the file in the widget's folder")
                break
            }
        } else {
            error("index.html is missing or not text")
        }
        return problems
    }

    private static func validHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253 else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-") &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    // MARK: new

    /// Writes a small working widget into `parent/<id>` and returns its folder.
    @discardableResult
    public static func scaffold(id: String, name: String, in parent: URL) throws -> URL {
        guard isValidID(id) else { throw KitError.badID(id) }
        let folder = parent.appendingPathComponent(id, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw KitError.exists(folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let manifest: [String: Any] = [
            "id": id, "name": name, "version": "0.1.0",
            "sizes": [[2, 2], [4, 2]],
            "data": ["sessions"], "actions": [], "network": [],
            "settings": [["key": "title", "type": "text", "label": "Title", "default": name]],
        ]
        var data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        data.append(0x0A)
        try data.write(to: folder.appendingPathComponent("manifest.json"))
        try Data(template.replacingOccurrences(of: "{{NAME}}", with: name.replacingOccurrences(of: "<", with: "&lt;")).utf8)
            .write(to: folder.appendingPathComponent("index.html"))
        return folder
    }

    private static let template = """
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <title>{{NAME}}</title>
    <!-- The panel's fonts, colours and shared classes. -->
    <link rel="stylesheet" href="/web/tokens.css">
    <style>
      #root { position: absolute; inset: 0; box-sizing: border-box; border: 1px solid var(--wm-line); border-radius: var(--wm-radius);
              padding: 20px 24px; display: flex; flex-direction: column; justify-content: space-between; }
      .big { font-size: 96px; font-weight: 500; line-height: 1; }
    </style>
    </head>
    <body>
    <div id="root">
      <span id="title" class="wm-label"></span>
      <span id="count" class="big wm-mono">–</span>
    </div>
    <!-- The only way a widget talks to the panel. -->
    <script src="/web/sdk/wm.js"></script>
    <script>
    (async () => {
      const { size, settings } = await wm.ready();
      const title = document.getElementById("title");
      title.textContent = settings.title;

      // Called with the current value straight away, then again whenever it changes.
      wm.subscribe("sessions", (sessions) => {
        document.getElementById("count").textContent = String(sessions.filter((s) => s.state === "running").length);
      });

      wm.onSettings((next) => { title.textContent = next.title; });
      wm.onResize((next) => { /* next.cols, next.rows, next.width, next.height */ });
    })();
    </script>
    </body>
    </html>

    """

    // MARK: pack

    /// Zips a valid widget as `<id>.wmwidget` beside its folder (or into `output`) and returns the file.
    @discardableResult
    public static func pack(_ folder: URL, into output: URL? = nil) throws -> URL {
        let errors = validate(folder).filter { $0.level == .error }
        guard errors.isEmpty else { throw KitError.invalid(errors) }
        let target = (output ?? folder.deletingLastPathComponent()).appendingPathComponent("\(folder.lastPathComponent).wmwidget")
        try? FileManager.default.removeItem(at: target)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = folder.deletingLastPathComponent()
        // -y stores a link as a link, never the file it points at. Validation refuses links anyway.
        process.arguments = ["-r", "-y", "-q", "-X", target.path, folder.lastPathComponent, "-x", "*.DS_Store"]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { throw KitError.packFailed(error.localizedDescription) }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw KitError.packFailed(String(decoding: errorPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        return target
    }
}
