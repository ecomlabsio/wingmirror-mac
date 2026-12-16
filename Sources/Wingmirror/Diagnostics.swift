import AppKit
import Darwin
import Security
import WebKit
import WingmirrorDiagnostics

/// What the app can say about itself for the diagnostics: how it is signed, what it runs on,
/// how much memory it and the page are using, and where its log is.
enum Diagnostics {
    /// The switch, as the owner left it. A run can be told otherwise with WINGMIRROR_DIAGNOSTICS.
    static let key = "recordDiagnostics"
    static let sinceKey = "diagnosticsSince"

    static func wanted(_ environment: [String: String]) -> Bool {
        if let asked = environment["WINGMIRROR_DIAGNOSTICS"] { return asked == "1" }
        return UserDefaults.standard.bool(forKey: key)
    }

    static var appLine: String {
        let info = Bundle.main.infoDictionary
        let build = info?["CFBundleVersion"] as? String
        return "Wingmirror \(AppDelegate.version)" + (build.map { " (build \($0))" } ?? " (run from the command line)")
    }

    static var systemLine: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// How this copy of the app is signed, in a word. Read from its own code signature; the
    /// name on the certificate is looked at only to tell the kinds apart, and never kept.
    static var signing: String {
        var me: SecCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me else { return "not known" }
        var fixed: SecStaticCode?
        guard SecCodeCopyStaticCode(me, [], &fixed) == errSecSuccess, let fixed else { return "not known" }
        var copied: CFDictionary?
        guard SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &copied) == errSecSuccess,
              let info = copied as? [String: Any] else { return "not known" }
        guard info[kSecCodeInfoIdentifier as String] != nil else { return "unsigned" }
        if let flags = info[kSecCodeInfoFlags as String] as? UInt32, flags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return "ad hoc" }
        guard let leaf = (info[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else { return "ad hoc" }
        var name: CFString?
        SecCertificateCopyCommonName(leaf, &name)
        let common = (name as String?) ?? ""
        if common.hasPrefix("Developer ID") { return "Developer ID" }
        if common.hasPrefix("Apple Development") || common.hasPrefix("Mac Developer") { return "development" }
        if common.hasPrefix("Apple Distribution") || common.hasPrefix("3rd Party Mac Developer") { return "distribution" }
        return "other"
    }

    /// The memory a process is charged with, in megabytes, or nil if macOS will not say.
    static func megabytes(of pid: pid_t) -> Int? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Int(usage.ri_phys_footprint / 1_048_576) : nil
    }

    /// The process drawing the panel's page, when the web view will name it.
    static func contentProcess(of view: WKWebView) -> pid_t? {
        guard view.responds(to: NSSelectorFromString("_webProcessIdentifier")),
              let number = view.value(forKey: "_webProcessIdentifier") as? NSNumber, number.int32Value > 0 else { return nil }
        return number.int32Value
    }

    /// The log as it stands: the file put aside when the current one filled, then the current one.
    static func log(at file: URL) -> String {
        let read = { (url: URL) in (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        return read(file.appendingPathExtension("1")) + read(file)
    }

    static func since() -> Date? {
        let stored = UserDefaults.standard.double(forKey: sinceKey)
        return stored > 0 ? Date(timeIntervalSince1970: stored) : nil
    }
}
