import WingmirrorWidgets
import Foundation

/// One installed widget: a folder holding `manifest.json` and `index.html`.
/// A published bundle is immutable. Manifest values come only from
/// JSONSerialization with no mutable-container options, alongside verified Data.
struct WidgetInfo: @unchecked Sendable {
    let id: String
    let manifest: [String: Any]
    let folder: URL
    let verified: WidgetFiles?
    var builtIn: Bool { verified == nil }

    var json: [String: Any] {
        var out = manifest
        out["id"] = id
        out["built_in"] = builtIn
        return out
    }

    /// Hosts the widget may connect to, from its manifest. Empty means no network at all.
    var network: [String] { (manifest["network"] as? [String]) ?? [] }

}

/// Serves the built-in panel assets and a verified snapshot of each custom widget.
struct StaticFiles {
    let webRoot: URL?
    let builtIns: [WidgetInfo]
    var custom: [WidgetInfo] = []
    var widgets: [WidgetInfo] { builtIns + custom }

    init(webRoot: URL? = nil, builtInRoots: [URL] = []) {
        self.webRoot = webRoot
        self.builtIns = Self.read(builtInRoots, builtIn: true)
    }

    static func isStaticPath(_ path: String) -> Bool {
        path == "/" || path.hasPrefix("/web/") || path.hasPrefix("/widgets/")
    }

    private static let types: [String: String] = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
        "json": "application/json", "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "webp": "image/webp",
        "ttf": "font/ttf", "woff2": "font/woff2", "txt": "text/plain; charset=utf-8",
    ]

    /// Built-ins ship with the app and are checked in the package tests. Other
    /// folders must pass the command-line validator on every complete scan.
    static func read(_ roots: [URL], builtIn: Bool, excluding: Set<String> = []) -> [WidgetInfo] {
        var seen = excluding
        var out: [WidgetInfo] = []
        for root in roots {
            let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let id = folder.lastPathComponent
                guard WidgetKit.isValidID(id), !seen.contains(id),
                      (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                let verified: WidgetFiles?
                let data: Data
                if builtIn {
                    guard let manifest = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")) else { continue }
                    data = manifest
                    verified = nil
                } else {
                    guard let files = try? WidgetFiles(folder), !WidgetKit.validate(files, id: id).contains(where: { $0.level == .error }),
                          let manifest = files.contents["manifest.json"] else { continue }
                    data = manifest
                    verified = files
                }
                guard let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let sizes = manifest["sizes"] as? [[Int]], !sizes.isEmpty, sizes.allSatisfy({ $0.count == 2 }) else { continue }
                seen.insert(id)
                out.append(WidgetInfo(id: id, manifest: manifest, folder: folder, verified: verified))
            }
        }
        return out
    }

    private func relativePath(_ parts: [String]) -> String? {
        var decoded: [String] = []
        for part in parts {
            guard let name = part.removingPercentEncoding, !name.isEmpty, name != ".", name != "..",
                  !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return nil }
            decoded.append(name)
        }
        return decoded.isEmpty ? nil : decoded.joined(separator: "/")
    }

    private func builtInData(in root: URL, _ path: String) -> Data? {
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let target = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(base.path + "/") else { return nil }
        return try? Data(contentsOf: target)
    }

    func response(for path: String, port: UInt16) -> HTTPResponse {
        let origin = "http://127.0.0.1:\(port)"
        let resource: String
        let content: Data?
        var policy: String

        if path == "/" || path.hasPrefix("/web/") {
            guard let webRoot else { return .error(404, "not_found") }
            let parts = path == "/" ? ["index.html"] : path.dropFirst("/web/".count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard let relative = relativePath(parts) else { return .error(404, "not_found") }
            resource = relative
            content = builtInData(in: webRoot, relative)
            // The host page talks to the bus and frames the widgets; nothing else.
            policy = "default-src 'none'; script-src \(origin); style-src \(origin) 'unsafe-inline'; img-src \(origin) data:; font-src \(origin); connect-src \(origin) ws://127.0.0.1:\(port); frame-src \(origin); base-uri 'none'; form-action 'none'"
        } else {
            let parts = path.dropFirst("/widgets/".count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard let id = parts.first, let widget = widgets.first(where: { $0.id == id }),
                  let relative = relativePath(Array(parts.dropFirst())) else { return .error(404, "not_found") }
            resource = relative
            if let verified = widget.verified { content = verified.contents[relative] }
            else { content = builtInData(in: widget.folder, relative) }
            // A widget reaches the network only through the hosts its manifest lists, and the bus only through the SDK.
            let connect = widget.network.isEmpty ? "'none'" : widget.network.map { "https://\($0)" }.joined(separator: " ")
            policy = "default-src 'none'; script-src \(origin) 'unsafe-inline'; style-src \(origin) 'unsafe-inline'; img-src \(origin) data:; font-src \(origin); connect-src \(connect); base-uri 'none'; form-action 'none'"
        }

        guard let data = content else { return .error(404, "not_found") }
        let type = StaticFiles.types[(resource as NSString).pathExtension.lowercased()] ?? "application/octet-stream"
        var headers = [
            "Content-Type": type,
            // Always fresh: the panel is one long-lived page and must never run a stale script.
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
            // Widget frames have an opaque origin, so their font and script fetches are cross-origin.
            // These files are not secret; the API and the stream stay closed to other origins.
            "Access-Control-Allow-Origin": "*",
        ]
        // On every file, not only pages: a frame can be pointed at an SVG, which runs scripts too.
        headers["Content-Security-Policy"] = policy
        return HTTPResponse(status: 200, headers: headers, body: data)
    }
}
