import XCTest
@testable import Wingmirror

final class RunModeTests: XCTestCase {
    func testOnlyALiveInteractivePanelCanChangeAgentConnectionsAndLogin() {
        var options = AppOptions(port: RunMode.livePort)
        XCTAssertTrue(options.canManageConnections)
        options.preferWindow = true
        XCTAssertTrue(options.canManageConnections)
        for port: UInt16 in [RunMode.testPort, 7401] {
            XCTAssertFalse(AppOptions(port: port).canManageConnections)
            XCTAssertFalse(AppOptions(port: port, preferWindow: true).canManageConnections)
        }
        let output = URL(fileURLWithPath: "/tmp/example.png")
        XCTAssertFalse(AppOptions(port: RunMode.livePort, demo: true).canManageConnections)
        XCTAssertFalse(AppOptions(port: RunMode.livePort, snapshot: output).canManageConnections)
        XCTAssertFalse(AppOptions(port: RunMode.livePort, setupSnapshot: output).canManageConnections)
        XCTAssertFalse(AppOptions(port: RunMode.livePort, shopifySnapshot: output).canManageConnections)
    }

    func testNormalAndWindowedLaunchUseTheLiveConfigurationOnlyOnTheLivePort() throws {
        var options = AppOptions(port: 7317)
        options.preferWindow = true
        let live = try RunMode(options: options, headless: false, configuredPort: nil, realDisplay: false)
        XCTAssertTrue(live.isLive)
        XCTAssertTrue(live.ownsPanel)
        let spare = try RunMode(options: options, headless: false, configuredPort: 7401, realDisplay: false)
        XCTAssertFalse(spare.isLive)
        XCTAssertFalse(spare.ownsPanel)
        XCTAssertEqual(spare.port, 7401)
    }

    func testEveryAutomatedModeDefaultsToIsolationAndRefusesLiveSettings() throws {
        for kind in ["headless", "panel", "demo", "setup", "shopify"] {
            var options = AppOptions(port: 7317)
            let output = URL(fileURLWithPath: "/tmp/example.png")
            if kind == "panel" || kind == "demo" { options.snapshot = output }
            options.demo = kind == "demo"
            if kind == "setup" { options.setupSnapshot = output }
            if kind == "shopify" { options.shopifySnapshot = output }
            func mode(_ port: UInt16? = nil, display: Bool = false) throws -> RunMode {
                try RunMode(options: options, headless: kind == "headless", configuredPort: port, realDisplay: display)
            }
            let sample = try mode()
            XCTAssertTrue(sample.isAutomated)
            XCTAssertFalse(sample.ownsPanel)
            XCTAssertFalse(sample.isLive)
            XCTAssertEqual(sample.port, 7399)
            XCTAssertThrowsError(try mode(7317))
            XCTAssertThrowsError(try mode(7401, display: true))
        }
    }

    func testAmbientLaunchIsInteractiveOnly() throws {
        var options = AppOptions(port: 7317)
        XCTAssertFalse(options.startAmbient)
        options.startAmbient = true
        XCTAssertTrue(try RunMode(options: options, headless: false, configuredPort: nil, realDisplay: false).isLive)
        XCTAssertThrowsError(try RunMode(options: options, headless: true, configuredPort: nil, realDisplay: false))
        options.snapshot = URL(fileURLWithPath: "/tmp/example.png")
        XCTAssertThrowsError(try RunMode(options: options, headless: false, configuredPort: nil, realDisplay: false))
    }

    func testMalformedPortAndMixedModesAreRejectedBeforeStartup() {
        for value in ["", "wrong", "0", "67000", "-1"] { XCTAssertThrowsError(try RunMode.configuredPort(value)) }
        var options = AppOptions(port: 7317)
        options.demo = true
        XCTAssertThrowsError(try RunMode(options: options, headless: false, configuredPort: nil, realDisplay: false))
        options.demo = false
        options.evaluate = "1"
        XCTAssertThrowsError(try RunMode(options: options, headless: false, configuredPort: nil, realDisplay: false))
        options.snapshot = URL(fileURLWithPath: "/tmp/example.png")
        XCTAssertThrowsError(try RunMode(options: options, headless: true, configuredPort: 7399, realDisplay: false))
        options.setupSnapshot = options.snapshot
        XCTAssertThrowsError(try RunMode(options: options, headless: false, configuredPort: 7399, realDisplay: false))
    }

    /// Exercise the real dispatchMain signal handler. Calling bus.stop() directly
    /// would miss shutdown code that only works on AppKit's main actor.
    func testHeadlessTerminationFlushesTheFirstBatchOfSessions() async throws {
        let program = Bundle(for: RunModeTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Wingmirror")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sessions.json")
        let port = Int.random(in: 20000...48000)
        let process = Process()
        let output = Pipe()
        process.executableURL = program
        process.arguments = ["--headless"]
        process.environment = ["WINGMIRROR_PORT": String(port), "WINGMIRROR_SESSIONS_FILE": file.path,
                               "WINGMIRROR_SUPPORT_DIR": folder.path, "WINGMIRROR_WIDGETS_DIR": folder.appendingPathComponent("widgets").path]
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let reader = output.fileHandleForReading
        var startup = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&startup, 1, 10_000) == 1,
              String(decoding: reader.availableData, as: UTF8.self).contains("listening on 127.0.0.1:\(port)\n") else {
            return XCTFail("The isolated headless app did not start")
        }
        for id in ["first", "second"] {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hooks/claude/statusline")!, timeoutInterval: 5)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["session_id": id, "workspace": ["current_dir": "/example/\(id)"]])
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        }
        process.terminate()
        for _ in 0..<250 where process.isRunning { try await Task.sleep(nanoseconds: 20_000_000) }
        guard !process.isRunning else { return XCTFail("The headless app did not quit") }
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 0)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let sessions = try XCTUnwrap(saved["sessions"] as? [[String: Any]])
        XCTAssertEqual(Set(sessions.compactMap { $0["id"] as? String }), ["first", "second"])
    }
}
