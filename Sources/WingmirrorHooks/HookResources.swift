import Foundation

/// SwiftPM may embed an absolute build path in its generated bundle accessor.
/// A copied app must keep working after the original build directory is gone.
enum HookResources {
    static let bundle: Bundle = {
        if let path = Bundle.main.resourceURL?.appendingPathComponent("Wingmirror_WingmirrorHooks.bundle"),
           let packaged = Bundle(url: path) { return packaged }
        return Bundle.module
    }()
}
