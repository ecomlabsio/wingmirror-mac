import Foundation

/// `Wingmirror mcp`: a Model Context Protocol server on standard input and output, so an agent
/// that can call tools can put a card on the panel and ask the owner a question. It holds no
/// state of its own: each tool call is one request to the bus on this Mac.
///
/// Written against revision 2025-11-25 of the specification (the stdio transport, lifecycle and
/// tools pages). Revision 2026-07-28 drops the `initialize` handshake; a client that speaks both
/// asks `server/discover` first and falls back to the handshake on the "method not found" it
/// gets here.
enum MCPServer {
    /// Reads requests until standard input closes. Never returns.
    static func run(port: UInt16) -> Never {
        // A client that has gone away must not kill the process halfway through a line.
        signal(SIGPIPE, SIG_IGN)
        let connection = MCPConnection(port: port)
        while let line = readLine(strippingNewline: true) {
            if line.allSatisfy(\.isWhitespace) { continue }
            connection.receive(line)
        }
        connection.close()
    }
}

/// One client on standard input and output. Everything but a tool call is answered where it is
/// read; a tool call is answered when the bus does, so a question waiting for the owner never
/// keeps a ping or another call waiting.
/// Standard input owns the agent identity. Network completions see only the
/// immutable request ID, result parser and the lock-protected reply path.
private final class MCPConnection: @unchecked Sendable {
    /// The revisions this server answers `initialize` with, newest first. Tools with text
    /// results are the same in all three. 2025-03-26 is left out: it alone requires taking
    /// several messages on a line, so a client asking for it is offered the newest instead.
    private static let versions = ["2025-11-25", "2025-06-18", "2024-11-05"]
    private static let version = AppDelegate.version

    private let bus: MCPBus
    /// Guards the two things more than one thread touches: standard output and `running`.
    private let lock = NSLock()
    /// The agent's name on the panel, and whether the environment fixed it.
    private var agent: String
    private let agentIsFixed: Bool
    /// Tool calls the bus has not answered yet, by request id, so the client can cancel one.
    private var running: [String: URLSessionTask] = [:]

    init(port: UInt16) {
        bus = MCPBus(port: port)
        let named = ProcessInfo.processInfo.environment["WINGMIRROR_AGENT"].flatMap(MCPConnection.agentName)
        agent = named ?? "mcp"
        agentIsFixed = named != nil
    }

    /// A name the bus accepts: lower-case letters, digits and hyphens, 32 at most.
    static func agentName(_ raw: String) -> String? {
        let mapped = raw.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let name = String(String(mapped.prefix(32)).drop { $0 == "-" })
        let trimmed = String(name.reversed().drop { $0 == "-" }.reversed())
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Standard input closed: let a reply that is being written finish, then go. A question
    /// still waiting is withdrawn by the bus when its connection drops.
    func close() -> Never {
        lock.lock()
        exit(0)
    }

    // MARK: messages

    func receive(_ line: String) {
        guard let value = try? JSONSerialization.jsonObject(with: Data(line.utf8), options: [.fragmentsAllowed]) else {
            return fail(NSNull(), -32700, "Parse error")
        }
        // One message a line: no revision this server answers with has batches.
        guard let message = value as? [String: Any] else { return fail(NSNull(), -32600, "Invalid request") }
        guard let method = message["method"] as? String else {
            // A reply to something this server never asked is dropped.
            if message["result"] != nil || message["error"] != nil { return }
            return fail(MCPConnection.requestID(message["id"]) ?? NSNull(), -32600, "Invalid request")
        }
        guard let raw = message["id"] else { return notified(method, message["params"] as? [String: Any] ?? [:]) }
        guard let id = MCPConnection.requestID(raw) else { return fail(NSNull(), -32600, "Invalid request") }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize": succeed(id, initialize(params))
        case "ping": succeed(id, [:])
        case "tools/list": succeed(id, ["tools": MCPTools.list])
        case "tools/call": call(id, params)
        default: fail(id, -32601, "Method not found: \(method)")
        }
    }

    /// A request id is a string or a whole number, and goes back exactly as it came.
    private static func requestID(_ raw: Any?) -> (any Sendable)? {
        if let text = raw as? String { return text }
        if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number }
        return nil
    }

    private static func key(_ id: Any) -> String {
        id is String ? "s:\(id)" : "n:\(id)"
    }

    private func notified(_ method: String, _ params: [String: Any]) {
        // The only notification that asks for anything: stop a call, and say nothing more of it.
        guard method == "notifications/cancelled", let id = MCPConnection.requestID(params["requestId"]) else { return }
        lock.lock()
        let task = running.removeValue(forKey: MCPConnection.key(id))
        lock.unlock()
        task?.cancel()
    }

    private func initialize(_ params: [String: Any]) -> [String: Any] {
        if !agentIsFixed, let client = params["clientInfo"] as? [String: Any], let name = (client["name"] as? String).flatMap(MCPConnection.agentName) {
            agent = name
        }
        // The client's revision if this server has it, otherwise the newest one it does have.
        let asked = params["protocolVersion"] as? String
        let version = asked.flatMap { MCPConnection.versions.contains($0) ? $0 : nil } ?? MCPConnection.versions[0]
        return [
            "protocolVersion": version,
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "wingmirror", "version": MCPConnection.version],
        ]
    }

    // MARK: tool calls

    private func call(_ id: any Sendable, _ params: [String: Any]) {
        guard let name = params["name"] as? String else { return fail(id, -32602, "tools/call needs the name of a tool") }
        guard MCPTools.names.contains(name) else { return fail(id, -32602, "Unknown tool: \(name)") }
        if let given = params["arguments"], !(given is NSNull), !(given is [String: Any]) { return fail(id, -32602, "arguments must be an object") }
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        let request: MCPTools.Request
        do {
            request = try MCPTools.request(name, arguments, agent: agent)
        } catch let problem as MCPTools.Problem {
            return finish(id, problem.text, isError: true)
        } catch {
            return fail(id, -32603, "Internal error")
        }
        let key = MCPConnection.key(id)
        let task = bus.post(request.path, request.body, timeout: request.timeout) { [weak self, outcome = request.outcome] reply in
            guard let self else { return }
            self.lock.lock()
            let wanted = self.running.removeValue(forKey: key) != nil
            self.lock.unlock()
            // A cancelled call gets no reply.
            guard wanted, let outcome = outcome(reply) else { return }
            self.finish(id, outcome.text, isError: outcome.isError)
        }
        lock.lock()
        running[key] = task
        lock.unlock()
        task.resume()
    }

    // MARK: replies

    private func finish(_ id: Any, _ text: String, isError: Bool) {
        succeed(id, ["content": [["type": "text", "text": text]], "isError": isError])
    }

    private func succeed(_ id: Any, _ result: [String: Any]) {
        write(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func fail(_ id: Any, _ code: Int, _ message: String) {
        write(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    /// One message, one line, and never two at once. Line breaks inside strings are escaped by
    /// the encoder, so the line break added here is the only one.
    private func write(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        lock.lock()
        try? FileHandle.standardOutput.write(contentsOf: data)
        lock.unlock()
    }
}

/// The three tools: what an agent is told about them, and how a call becomes a request to the
/// bus and the bus's answer becomes the call's result.
private enum MCPTools {
    struct Problem: Error { let text: String }
    typealias Outcome = (text: String, isError: Bool)

    struct Request {
        let path: String
        let body: [String: Any]
        let timeout: TimeInterval
        /// The call's result from the bus's answer; nil when the call was cancelled.
        let outcome: @Sendable (MCPBus.Reply) -> Outcome?
    }

    static let names: Set<String> = ["show_card", "remove_card", "ask_owner"]

    /// In the same order every time, so a client can keep the list.
    static var list: [[String: Any]] { [
        [
            "name": "show_card",
            "description": "Put a short note on the owner's Wingmirror panel, a small touchscreen beside their keyboard, or change a note you put there earlier. Use it for something worth a glance while they are not watching the terminal: what a long task is doing and how far along it is, or that it has finished. Nothing can be tapped on a note; to get a decision use ask_owner. Returns the note's id: pass it as id to change the note, or to remove_card to take it away. A note leaves the panel by itself when its time is up.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "description": "The headline, on one line. Up to 80 characters; anything longer is cut."],
                    "text": ["type": "string", "description": "A few words more under the title. May have line breaks. Up to 400 characters; anything longer is cut."],
                    "progress": ["type": "number", "minimum": 0, "maximum": 100, "description": "How far along the work is, as a percentage, drawn as a bar. Leave it out for a note with no bar."],
                    "id": ["type": "string", "pattern": "^[A-Za-z0-9._-]{1,64}$", "description": "The id of a note shown earlier, to change that note in place. Leave it out for a new note."],
                    "minutes": ["type": "number", "minimum": 1, "maximum": 1440, "default": 15, "description": "How long the note stays on the panel, counted from this call."],
                ] as [String: Any],
                "required": ["title"],
                "additionalProperties": false,
            ] as [String: Any],
        ],
        [
            "name": "remove_card",
            "description": "Take a note off the owner's Wingmirror panel before its time is up, by the id show_card returned. Use it when the note is no longer true, for instance when the work it described has stopped.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "pattern": "^[A-Za-z0-9._-]{1,64}$", "description": "The id show_card returned for the note."],
                ] as [String: Any],
                "required": ["id"],
                "additionalProperties": false,
            ] as [String: Any],
        ],
        [
            "name": "ask_owner",
            "description": "Ask the owner a question on their Wingmirror panel, a small touchscreen beside their keyboard, with two to four answers as buttons, and wait for a tap. Returns the answer they tapped. The owner may not be at the panel: when nobody taps within the wait, the result says there was no answer, which is not a refusal, so carry on with your best judgement or ask in the terminal. Keep it for decisions worth interrupting them for, such as a choice between approaches that only they can make. It is NOT a way to get permission to run a command or change a file: your own permission prompts already appear on the panel, and an answer here permits nothing. One question at a time.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "question": ["type": "string", "description": "The question, complete enough to answer without seeing the terminal. Up to 300 characters; anything longer is cut."],
                    "choices": [
                        "type": "array",
                        "items": ["type": "string", "minLength": 1, "maxLength": 40] as [String: Any],
                        "minItems": 2,
                        "maxItems": 4,
                        "uniqueItems": true,
                        "description": "Two to four different answers, each a few words that fit on a button (up to 40 characters).",
                    ] as [String: Any],
                    "wait_seconds": ["type": "number", "minimum": 1, "maximum": 590, "default": 300, "description": "How long to wait for a tap before giving up."],
                ] as [String: Any],
                "required": ["question", "choices"],
                "additionalProperties": false,
            ] as [String: Any],
        ],
    ] }

    /// Checks a call's arguments and turns it into the request the bus takes. What is wrong
    /// with the arguments goes back to the agent as the call's result, so it can try again.
    static func request(_ name: String, _ arguments: [String: Any], agent: String) throws -> Request {
        switch name {
        case "show_card":
            guard let title = try string("title", in: arguments), !title.allSatisfy(\.isWhitespace) else { throw Problem(text: "show_card needs a title.") }
            var body: [String: Any] = ["title": title]
            if let text = try string("text", in: arguments) { body["text"] = text }
            if let id = try string("id", in: arguments) { body["id"] = id }
            // The bus says what is wrong with a progress it cannot use.
            if let progress = arguments["progress"], !(progress is NSNull) { body["progress"] = progress }
            body["ttl_seconds"] = Int((min(max(try number("minutes", in: arguments) ?? 15, 1), 1440) * 60).rounded())
            return Request(path: "/hooks/agent/\(agent)/card", body: body, timeout: 10) { reply in
                answered(reply) { object in
                    guard let id = object?["id"] as? String else { return nil }
                    return ("The note is on the panel. Its id is \(id)", false)
                }
            }
        case "remove_card":
            guard let id = try string("id", in: arguments) else { throw Problem(text: "remove_card needs the id show_card returned.") }
            return Request(path: "/hooks/agent/\(agent)/card", body: ["id": id, "remove": true], timeout: 10) { reply in
                answered(reply) { object in object?["removed"] as? Bool == true ? ("The note is off the panel.", false) : nil }
            }
        case "ask_owner":
            guard let question = try string("question", in: arguments), !question.allSatisfy(\.isWhitespace) else { throw Problem(text: "ask_owner needs a question.") }
            guard let given = arguments["choices"] as? [Any], let choices = given as? [String] else { throw Problem(text: "choices must be a list of two to four answers.") }
            // The bus would cut a long answer to fit its button, and the owner would be choosing
            // something other than what was offered.
            if let long = choices.first(where: { $0.count > 40 }) { throw Problem(text: "Each choice must fit on a button, 40 characters at most. Shorten \"\(long)\".") }
            let wait = min(max(try number("wait_seconds", in: arguments) ?? 300, 1), 590).rounded()
            let body: [String: Any] = [
                "question": question,
                "choices": choices,
                "hold_seconds": Int(wait),
                // One session for every question from this process, so the panel keeps them together.
                "session_id": "\(agent)-\(ProcessInfo.processInfo.processIdentifier)",
                "cwd": FileManager.default.currentDirectoryPath,
            ]
            // The bus answers when the wait is up; the extra is for the trip there and back.
            return Request(path: "/hooks/agent/\(agent)/ask", body: body, timeout: wait + 15) { reply in
                answered(reply) { object in
                    if let choice = object?["choice"] as? String { return ("The owner chose: \(choice)", false) }
                    guard object == nil else { return nil }
                    return ("No answer: nobody tapped the panel within \(Int(wait)) seconds. The owner may be away from it. This is not a refusal; carry on without an answer, or ask in the terminal.", false)
                }
            }
        default:
            throw Problem(text: "Unknown tool: \(name)")
        }
    }

    private static func string(_ name: String, in arguments: [String: Any]) throws -> String? {
        guard let value = arguments[name], !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw Problem(text: "\(name) must be a string.") }
        return text.isEmpty ? nil : text
    }

    private static func number(_ name: String, in arguments: [String: Any]) throws -> Double? {
        guard let value = arguments[name], !(value is NSNull) else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { throw Problem(text: "\(name) must be a number.") }
        return number.doubleValue
    }

    /// The part every tool shares: no panel, a refusal from the bus, or an answer for `read`,
    /// which gets the answer's JSON object, or nil for an empty one.
    private static func answered(_ reply: MCPBus.Reply, _ read: ([String: Any]?) -> Outcome?) -> Outcome? {
        switch reply {
        case .cancelled:
            return nil
        case .notRunning:
            return ("The Wingmirror panel is not running on this Mac, so nothing reached the owner. Carry on without it.", true)
        case .failed(let reason):
            return ("The Wingmirror panel could not be reached: \(reason)", true)
        case .answered(let status, let data):
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if status == 200, let outcome = read(object) { return outcome }
            if let reason = object?["error"] as? String { return (plain(reason), true) }
            return ("The Wingmirror panel gave an answer this tool does not understand (HTTP \(status)). The app may be older than this tool.", true)
        }
    }

    /// The bus's reasons are single words joined by underscores; these are the ones worth
    /// saying better.
    private static func plain(_ reason: String) -> String {
        switch reason {
        case "card_needs_a_title": return "A note needs a title."
        case "progress_is_0_to_100": return "progress must be a number from 0 to 100."
        case "id_must_be_letters_digits_dots_dashes": return "A note's id may only have letters, digits, dots, underscores and hyphens, 64 at most. Use the id show_card returned, or leave it out for a new note."
        case "remove_needs_an_id": return "remove_card needs the id show_card returned."
        case "too_many_cards": return "Too many notes in the last minute. Wait a little before showing another."
        case "ask_needs_a_question": return "ask_owner needs a question."
        case "ask_needs_two_to_four_different_choices": return "ask_owner needs two to four choices, all different."
        case "already_asking": return "A question from this agent is still waiting on the panel. Wait for its answer before asking another."
        default: return "The Wingmirror panel refused: " + reason.replacingOccurrences(of: "_", with: " ") + "."
        }
    }
}

/// Requests to the bus on this Mac, and nowhere else: the address is always 127.0.0.1, no proxy
/// is used, and a redirect is not followed.
private final class MCPBus: Sendable {
    enum Reply: Sendable {
        case answered(status: Int, body: Data)
        /// Nothing is listening on the port.
        case notRunning
        /// The client withdrew the call.
        case cancelled
        case failed(String)
    }

    private let port: UInt16
    private let session: URLSession

    init(port: UInt16) {
        self.port = port
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        // Callbacks arrive on the session's own background queue.
        session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }

    /// The task is returned suspended, so the caller can note it before it can finish.
    func post(_ path: String, _ body: [String: Any], timeout: TimeInterval, then: @escaping @Sendable (Reply) -> Void) -> URLSessionTask {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.path = path
        var request = URLRequest(url: components.url ?? URL(fileURLWithPath: "/"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        // A held question sends nothing until it is answered, so this is the whole wait.
        request.timeoutInterval = timeout
        return session.dataTask(with: request) { data, response, error in
            if let http = response as? HTTPURLResponse, error == nil { return then(.answered(status: http.statusCode, body: data ?? Data())) }
            switch (error as? URLError)?.code {
            case .cancelled: then(.cancelled)
            case .cannotConnectToHost: then(.notRunning)
            case .timedOut: then(.failed("it did not answer in time."))
            case .networkConnectionLost: then(.failed("it closed before answering."))
            default: then(.failed((error?.localizedDescription ?? "no answer") + "."))
            }
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
