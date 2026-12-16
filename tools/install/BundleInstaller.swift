import AppKit
import Darwin

/// Replaces a signed build on the same volume, with an optional restart of the menu app.
enum BundleInstaller {
    static let identifier = "app.wingmirror.Wingmirror"

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    /// The GUI registers with AppKit as an accessory. Command-line helpers share its
    /// executable, but do not register as menu apps.
    static func isMenuApp(at destination: URL, bundle: URL?, id: String?, policy: NSApplication.ActivationPolicy) -> Bool {
        policy == .accessory && id == identifier && bundle?.standardizedFileURL.path == destination.standardizedFileURL.path
    }

    static func running(at destination: URL) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            !$0.isTerminated && isMenuApp(at: destination, bundle: $0.bundleURL, id: $0.bundleIdentifier, policy: $0.activationPolicy)
        }
    }

    /// Ask the selected menu app to quit and let it finish its own shutdown.
    static func quit(_ apps: [NSRunningApplication], at destination: URL) throws {
        for app in apps where !app.isTerminated {
            guard app.terminate() else { throw Failure("Could not quit the menu app. Quit it from its menu and retry.") }
        }
        let deadline = Date().addingTimeInterval(10)
        while apps.contains(where: { !$0.isTerminated }) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        guard apps.allSatisfy(\.isTerminated), running(at: destination).isEmpty else {
            throw Failure("Wingmirror is still running. Quit it from its menu and retry.")
        }
    }

    static func verify(_ app: URL) throws {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        check.arguments = ["--verify", "--deep", "--strict", app.path]
        try check.run()
        check.waitUntilExit()
        guard check.terminationStatus == 0 else { throw Failure("Signature check failed for \(app.path).") }
    }

    /// Use one atomic filesystem operation. An unsupported swap or a first-install race
    /// leaves the destination untouched. The previous app stays at the staging path
    /// until the installed signature has been verified.
    static func install(_ staged: URL, at destination: URL, verify: (URL) throws -> Void = verify,
                        beforeExchange: () throws -> Void = {}) throws {
        let exists = FileManager.default.fileExists(atPath: destination.path)
        for app in exists ? [staged, destination] : [staged] {
            guard try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                  let info = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
                  let plist = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
                  plist["CFBundleIdentifier"] as? String == identifier else {
                throw Failure("Expected a Wingmirror app at \(app.path).")
            }
        }
        try verify(staged)
        try beforeExchange()
        let options = UInt32(exists ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(staged.path, destination.path, options) == 0 else {
            throw Failure("Could not install Wingmirror. The destination was left in place. \(String(cString: strerror(errno)))")
        }
        do {
            try verify(destination)
        } catch {
            guard renamex_np(destination.path, staged.path, options) == 0 else {
                throw Failure("Verification and rollback failed. Keep \(staged.deletingLastPathComponent().path) for recovery.")
            }
            throw error
        }
    }
}
