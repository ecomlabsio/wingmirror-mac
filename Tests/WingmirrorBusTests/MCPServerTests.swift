import XCTest
@testable import WingmirrorBus

/// `Wingmirror mcp` from the outside: the built program is started against this test's bus and
/// spoken to on its standard input and output, as a client would.
extension ContractTests {
    /// One running `Wingmirror mcp`, with its replies collected by request id.
    private final class Client {
        let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private let lock = NSLock()
        private var pendingText = Data()
        private var replies: [Int: [String: Any]] = [:]

        init(program: URL, port: UInt16) throws {
            process.executableURL = program
            process.arguments = ["mcp"]
            var environment = ProcessInfo.processInfo.environment
            environment["WINGMIRROR_PORT"] = String(port)
            environment["WINGMIRROR_AGENT"] = "tester"
            process.environment = environment
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard let self, !data.isEmpty else { return }
                self.lock.lock()
                defer { self.lock.unlock() }
                self.pendingText.append(data)
                // One message a line.
                while let end = self.pendingText.firstIndex(of: 0x0A) {
                    let line = self.pendingText[self.pendingText.startIndex..<end]
                    self.pendingText.removeSubrange(self.pendingText.startIndex...end)
                    guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let id = message["id"] as? Int else { continue }
                    self.replies[id] = message
                }
            }
            try process.run()
        }

        func write(_ message: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(0x0A)
            try input.fileHandleForWriting.write(contentsOf: data)
        }

        func request(_ id: Int, _ method: String, _ params: [String: Any] = [:]) throws {
            try write(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        }

        /// The reply to a request, waited for.
        func reply(_ id: Int, within seconds: Double = 5) async throws -> [String: Any] {
            for _ in 0..<Int(seconds / 0.02) {
                if let found = taken(id) { return found }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            throw NSError(domain: "MCPServerTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No reply to request \(id) within \(seconds) seconds"])
        }

        private func taken(_ id: Int) -> [String: Any]? {
            lock.withLock { replies[id] }
        }

        func stop() {
            output.fileHandleForReading.readabilityHandler = nil
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
    }

    /// The program built beside this test bundle. A run that built only the tests has none.
    private func builtProgram() throws -> URL {
        let program = Bundle(for: ContractTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Wingmirror")
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw XCTSkip("the Wingmirror program is not built beside the tests") }
        return program
    }

    private func text(of reply: [String: Any]) -> String {
        let content = (reply["result"] as? [String: Any])?["content"] as? [[String: Any]]
        return (content?.first?["text"] as? String) ?? ""
    }

    func testTheToolServerShakesHandsAndListsItsTools() async throws {
        let client = try Client(program: builtProgram(), port: port)
        defer { client.stop() }

        try client.request(1, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [String: Any](), "clientInfo": ["name": "a client", "version": "1"]])
        let hello = try await client.reply(1)
        let result = try XCTUnwrap(hello["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-11-25")
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "wingmirror")
        try client.write(["jsonrpc": "2.0", "method": "notifications/initialized"])

        // A revision it does not know is answered with the newest it does.
        try client.request(2, "initialize", ["protocolVersion": "1999-01-01", "capabilities": [String: Any]()])
        let other = try await client.reply(2)
        XCTAssertEqual((other["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-11-25")

        try client.request(3, "tools/list")
        let listed = try await client.reply(3)
        let tools = try XCTUnwrap((listed["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }), ["show_card", "remove_card", "ask_owner"])
        XCTAssertTrue(tools.allSatisfy { $0["inputSchema"] is [String: Any] })

        try client.request(4, "no/such/method")
        let unknown = try await client.reply(4)
        XCTAssertEqual((unknown["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testACardShownThroughTheToolServerReachesThePanelAndCanBeTakenAway() async throws {
        let client = try Client(program: builtProgram(), port: port)
        defer { client.stop() }
        try client.request(1, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [String: Any]()])
        _ = try await client.reply(1)

        try client.request(2, "tools/call", ["name": "show_card", "arguments": ["id": "deploy", "title": "Deploying", "text": "Uploading assets.", "progress": 40]])
        let shown = try await client.reply(2)
        XCTAssertNotEqual((shown["result"] as? [String: Any])?["isError"] as? Bool, true, text(of: shown))
        let cards = try await state()["cards"] as? [[String: Any]]
        let card = try XCTUnwrap(cards?.first)
        XCTAssertEqual(card["title"] as? String, "Deploying")
        XCTAssertEqual(card["agent"] as? String, "tester", "the name the environment gave")
        XCTAssertEqual(card["progress"] as? Int, 40)

        // A call the bus refuses comes back as a tool error, not a protocol one.
        try client.request(3, "tools/call", ["name": "show_card", "arguments": ["text": "no title"]])
        let refused = try await client.reply(3)
        XCTAssertEqual((refused["result"] as? [String: Any])?["isError"] as? Bool, true)
        XCTAssertNil(refused["error"])

        try client.request(4, "tools/call", ["name": "remove_card", "arguments": ["id": "deploy"]])
        _ = try await client.reply(4)
        let after = try await state()["cards"] as? [[String: Any]]
        XCTAssertEqual(after?.count, 0)
    }

    func testAQuestionAskedThroughTheToolServerIsAnsweredByATap() async throws {
        let client = try Client(program: builtProgram(), port: port)
        defer { client.stop() }
        try client.request(1, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [String: Any]()])
        _ = try await client.reply(1)

        try client.request(2, "tools/call", ["name": "ask_owner", "arguments": ["question": "Which environment first?", "choices": ["Staging", "Production"], "wait_seconds": 5]])
        let asked = try await waitForPending()
        XCTAssertEqual(asked.first?["summary"] as? String, "Which environment first?")
        XCTAssertEqual(asked.first?["choices"] as? [String], ["Staging", "Production"])

        // A ping is answered while the question waits.
        try client.request(3, "ping")
        _ = try await client.reply(3)

        let tap = try await send("POST", "/api/actions/\(asked[0]["id"] as! String)", ["choice": 1])
        XCTAssertEqual(tap.status, 200)
        let answer = try await client.reply(2)
        XCTAssertTrue(text(of: answer).contains("Production"), text(of: answer))
        XCTAssertNotEqual((answer["result"] as? [String: Any])?["isError"] as? Bool, true)
    }
}
