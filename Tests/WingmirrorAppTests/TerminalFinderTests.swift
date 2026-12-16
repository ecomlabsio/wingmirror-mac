import XCTest
@testable import Wingmirror

final class TerminalFinderTests: XCTestCase {
    /// Claude Code is installed under a folder for each version, so the system names its process
    /// for the version. It is still found, by the name it was started under.
    func testAProcessIsFoundByTheNameItWasStartedUnder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-finder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let here = folder.resolvingSymlinksInPath().path
        XCTAssertFalse(TerminalFinder.running(tty: nil, cwd: here), "nothing is running there yet")

        // The program is sleep, which is what the system calls it; it is started as "claude".
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", "exec -a claude /bin/sleep 30"]
        process.currentDirectoryURL = folder
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }

        var found = false
        for _ in 0..<40 where !found {
            found = TerminalFinder.running(tty: nil, cwd: here)
            if !found { Thread.sleep(forTimeInterval: 0.05) }
        }
        XCTAssertTrue(found)
    }
}
