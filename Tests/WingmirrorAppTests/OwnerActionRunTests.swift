import XCTest
import WingmirrorBus
@testable import Wingmirror

final class OwnerActionRunTests: XCTestCase {
    /// Exercise the pipe, process exit and queue handoff using printf with fixed arguments.
    /// Nothing from an action file is executed.
    func testOutputAndRunningFlagBelongToOneRun() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = #"{"actions":[{"id":"fixture","label":"Test","shell":":"}]}"#
        try Data(fixture.utf8).write(to: folder.appendingPathComponent("actions.json"))
        let actions = OwnerActions(folder: folder) { process in
            process.executableURL = URL(fileURLWithPath: "/usr/bin/printf")
            process.arguments = ["test output"]
            try process.run()
        }
        var config = BusConfig()
        config.port = 0
        let bus = Bus(config: config)
        let port = try bus.start()
        defer { bus.stop() }
        guard port != 7317 else { return XCTFail("test bus should use a spare port") }
        actions.attach(to: bus)
        let url = URL(string: "http://127.0.0.1:\(port)/api/state")!
        var previous: String?
        for _ in 0..<2 {
            XCTAssertNil(actions.run("fixture"))
            XCTAssertEqual(actions.run("fixture"), "already_running")
            let start = previous
            for _ in 0..<200 {
                let (data, _) = try await OwnRequests.session.data(from: url)
                let state = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                if let grid = (state?["extras"] as? [String: Any])?["grid"] as? [String: Any],
                   let last = grid["last"] as? [String: Any], let stamp = last["at"] as? String, stamp != start {
                    XCTAssertEqual(grid["running"] as? [String], [])
                    XCTAssertEqual(last["message"] as? String, "test output")
                    XCTAssertEqual(last["ok"] as? Bool, true)
                    previous = stamp
                    break
                }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertNotEqual(previous, start)
        }
    }
}
