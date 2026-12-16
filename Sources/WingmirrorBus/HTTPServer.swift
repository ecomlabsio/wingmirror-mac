import CryptoKit
import Foundation
import Network
import os

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

struct HTTPResponse {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()

    static func empty(_ status: Int) -> HTTPResponse { HTTPResponse(status: status) }

    /// Never to be kept by whoever asked: an answer can carry what the agents are asking to run,
    /// and a caller with a cache of its own would otherwise write each one to disk.
    static func json(_ status: Int, _ object: Any) -> HTTPResponse {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json", "Cache-Control": "no-store"], body: body)
    }

    static func error(_ status: Int, _ message: String) -> HTTPResponse { json(status, ["error": message]) }
}

/// Network delivers every read, write and state transition on the server's
/// single queue. No connection state may be inspected off that queue.
final class HTTPConnection: @unchecked Sendable {
    let id: Int
    let nw: NWConnection
    var buffer = Data()
    var busy = false
    var requestNumber = 0
    var isWebSocket = false
    var closed = false
    var peerClosed = false
    var sentContinue = false

    init(id: Int, nw: NWConnection) {
        self.id = id
        self.nw = nw
    }
}

enum HTTPServerError: Error {
    case invalidPort
    case startFailed(String)
}

/// A small HTTP/1.1 and WebSocket server on the loopback interface.
/// Everything runs on the queue passed to `init`; handlers are called on it and must respond on it.
final class HTTPServer: @unchecked Sendable {
    typealias Respond = @Sendable (HTTPResponse) -> Void

    private let queue: DispatchQueue
    private var listener: NWListener?
    private var connections: [Int: HTTPConnection] = [:]
    private var nextID = 0

    /// Called for every complete request. Call `respond` exactly once, now or later.
    var onRequest: (HTTPRequest, HTTPConnection, @escaping Respond) -> Void = { _, _, respond in respond(.empty(404)) }
    /// Called for a WebSocket upgrade request. Return a response to refuse it, nil to accept.
    var onUpgrade: (HTTPRequest) -> HTTPResponse? = { _ in .empty(404) }
    var onWebSocketOpen: (HTTPConnection) -> Void = { _ in }
    var onClose: (HTTPConnection) -> Void = { _ in }

    private static let maxHeaderBytes = 64 * 1024
    private static let maxBodyBytes = 8 * 1024 * 1024
    private static let maxFrameBytes = 1024 * 1024
    private static let headerEnd = Data("\r\n\r\n".utf8)
    private static let lineEnd = Data("\r\n".utf8)

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    /// Binds to 127.0.0.1 only and returns the port in use (useful when `port` is 0). Call from outside the queue.
    func start(port: UInt16) throws -> UInt16 {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw HTTPServerError.invalidPort }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        let listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        // Only the first terminal startup result counts. A late event
        // cannot overwrite the caller's timeout or a successful bind.
        let outcome = OSAllocatedUnfairLock<Result<Void, HTTPServerError>?>(initialState: nil)
        listener.stateUpdateHandler = { state in
            let next: Result<Void, HTTPServerError>
            switch state {
            case .ready: next = .success(())
            case .failed(let error), .waiting(let error): next = .failure(.startFailed("\(error)"))
            default: return
            }
            outcome.withLock { result in
                guard result == nil else { return }
                result = next
                ready.signal()
            }
        }
        listener.newConnectionHandler = { [weak self] nw in self?.accept(nw) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        do {
            try outcome.withLock { try ($0 ?? .failure(.startFailed("timed out"))).get() }
        } catch {
            listener.cancel()
            throw error
        }
        listener.stateUpdateHandler = nil
        queue.sync { self.listener = listener }
        return listener.port?.rawValue ?? port
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        listener?.cancel()
        listener = nil
        for connection in Array(connections.values) { close(connection) }
    }

    // MARK: connections

    private func accept(_ nw: NWConnection) {
        nextID += 1
        let connection = HTTPConnection(id: nextID, nw: nw)
        connections[connection.id] = connection
        nw.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled: self.close(connection)
            default: break
            }
        }
        nw.start(queue: queue)
        receive(connection)
    }

    private func receive(_ connection: HTTPConnection) {
        connection.nw.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !connection.closed else { return }
            if let data, !data.isEmpty {
                connection.buffer.append(data)
                // While a request is held nothing is read off the buffer, so it is capped here.
                if connection.buffer.count > Self.maxBodyBytes + Self.maxHeaderBytes { return self.close(connection) }
                self.process(connection)
            }
            if error != nil {
                self.close(connection)
                return
            }
            if isComplete {
                // The peer has closed its side. An HTTP client waiting for an answer does not do
                // that unless it has stopped waiting, so a held request is over too.
                connection.peerClosed = true
                self.close(connection)
                return
            }
            self.receive(connection)
        }
    }

    func close(_ connection: HTTPConnection) {
        guard !connection.closed else { return }
        connection.closed = true
        connection.nw.stateUpdateHandler = nil
        connection.nw.cancel()
        connections[connection.id] = nil
        onClose(connection)
    }

    private func process(_ connection: HTTPConnection) {
        if connection.isWebSocket {
            processFrames(connection)
        } else if !connection.busy {
            processRequest(connection)
        }
    }

    // MARK: HTTP

    private func processRequest(_ connection: HTTPConnection) {
        guard !connection.closed else { return }
        guard let headRange = connection.buffer.range(of: Self.headerEnd) else {
            if connection.buffer.count > Self.maxHeaderBytes { reject(connection, 431) }
            return
        }
        let head = connection.buffer.subdata(in: connection.buffer.startIndex..<headRange.lowerBound)
        guard let text = String(data: head, encoding: .utf8) else { return reject(connection, 400) }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return reject(connection, 400) }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return reject(connection, 400) }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        let rest = Data(connection.buffer[headRange.upperBound...])
        let body: Data
        let consumed: Int
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            switch Self.decodeChunked(rest) {
            case .incomplete:
                if rest.count > Self.maxBodyBytes { reject(connection, 413) }
                return
            case .invalid: return reject(connection, 400)
            case .complete(let decoded, let used): body = decoded; consumed = used
            }
        } else {
            let length: Int
            if let raw = headers["content-length"] {
                guard let parsed = Int(raw), parsed >= 0 else { return reject(connection, 400) }
                length = parsed
            } else {
                length = 0
            }
            guard length <= Self.maxBodyBytes else { return reject(connection, 413) }
            guard rest.count >= length else {
                // A client that asked first is told to go ahead, otherwise it waits before sending the body.
                if headers["expect"]?.lowercased() == "100-continue", !connection.sentContinue {
                    connection.sentContinue = true
                    connection.nw.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                }
                return
            }
            body = Data(rest.prefix(length))
            consumed = length
        }
        connection.buffer = Data(rest.dropFirst(consumed))
        connection.sentContinue = false

        let target = String(requestLine[1])
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? target
        let request = HTTPRequest(method: String(requestLine[0]), path: path, headers: headers, body: body)
        let wantsClose = headers["connection"]?.lowercased() == "close" || requestLine[2] == "HTTP/1.0"
        connection.busy = true

        if request.method == "GET", headers["upgrade"]?.lowercased() == "websocket" {
            upgrade(connection, request)
            return
        }

        connection.requestNumber += 1
        let number = connection.requestNumber
        onRequest(request, connection) { [weak self] response in
            guard let self else { return }
            dispatchPrecondition(condition: .onQueue(self.queue))
            guard connection.requestNumber == number else { return }
            connection.requestNumber += 1
            self.send(connection, response, close: wantsClose)
        }
    }

    private enum Chunked {
        case incomplete
        case invalid
        case complete(Data, Int)
    }

    private static func decodeChunked(_ data: Data) -> Chunked {
        var offset = data.startIndex
        var body = Data()
        while true {
            guard let lineRange = data.range(of: lineEnd, in: offset..<data.endIndex) else { return .incomplete }
            let sizeText = String(decoding: data[offset..<lineRange.lowerBound], as: UTF8.self)
                .split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            // Checked against the limit before any arithmetic: a size near Int.max must not overflow.
            guard let size = Int(sizeText, radix: 16), size >= 0, size <= maxBodyBytes else { return .invalid }
            let chunkStart = lineRange.upperBound
            if size == 0 {
                // Skip any trailers up to the blank line.
                guard let end = data.range(of: headerEnd, in: lineRange.lowerBound..<data.endIndex) else { return .incomplete }
                return .complete(body, end.upperBound - data.startIndex)
            }
            guard data.endIndex - chunkStart >= size + 2 else { return .incomplete }
            body.append(data[chunkStart..<(chunkStart + size)])
            guard body.count <= maxBodyBytes else { return .invalid }
            offset = chunkStart + size + 2
        }
    }

    private func reject(_ connection: HTTPConnection, _ status: Int) {
        connection.busy = true
        send(connection, .empty(status), close: true)
    }

    private func send(_ connection: HTTPConnection, _ response: HTTPResponse, close closeAfter: Bool) {
        guard !connection.closed else { return }
        let shouldClose = closeAfter || connection.peerClosed
        var head = "HTTP/1.1 \(response.status) \(Self.reason(response.status))\r\n"
        var headers = response.headers
        headers["Content-Length"] = String(response.body.count)
        headers["Connection"] = shouldClose ? "close" : "keep-alive"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(response.body)
        connection.nw.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil || shouldClose {
                self.close(connection)
            } else {
                connection.busy = false
                self.process(connection)
            }
        })
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 101: return "Switching Protocols"
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Content Too Large"
        case 426: return "Upgrade Required"
        case 431: return "Request Header Fields Too Large"
        case 500: return "Internal Server Error"
        case 503: return "Service Unavailable"
        default: return "Status"
        }
    }

    // MARK: WebSocket

    private func upgrade(_ connection: HTTPConnection, _ request: HTTPRequest) {
        if let refusal = onUpgrade(request) {
            send(connection, refusal, close: true)
            return
        }
        guard let key = request.header("Sec-WebSocket-Key"), request.header("Sec-WebSocket-Version") == "13" else {
            send(connection, HTTPResponse(status: 426, headers: ["Sec-WebSocket-Version": "13"]), close: true)
            return
        }
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let accept = Data(digest).base64EncodedString()
        // A client that offered subprotocols must be told which one was taken, or it hangs up.
        // The panel offers this name beside its secret; only the name is ever sent back.
        let offered = (request.header("Sec-WebSocket-Protocol") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let chosen = offered.contains("wingmirror") ? "Sec-WebSocket-Protocol: wingmirror\r\n" : ""
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\(chosen)\r\n"
        connection.isWebSocket = true
        connection.busy = false
        connection.nw.send(content: Data(head.utf8), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.close(connection) }
        })
        onWebSocketOpen(connection)
        processFrames(connection)
    }

    private func processFrames(_ connection: HTTPConnection) {
        while !connection.closed {
            let bytes = [UInt8](connection.buffer.prefix(14))
            guard bytes.count >= 2 else { return }
            let opcode = bytes[0] & 0x0F
            let masked = bytes[1] & 0x80 != 0
            var length = Int(bytes[1] & 0x7F)
            var offset = 2
            if length == 126 {
                guard bytes.count >= 4 else { return }
                length = Int(bytes[2]) << 8 | Int(bytes[3])
                offset = 4
            } else if length == 127 {
                guard bytes.count >= 10 else { return }
                length = bytes[2..<10].reduce(0) { $0 << 8 | Int($1) }
                offset = 10
            }
            // Clients must mask; anything else, or an oversized frame, ends the connection.
            // A 64-bit length with its top bit set reads as negative.
            guard masked, length >= 0, length <= Self.maxFrameBytes else { return close(connection) }
            guard connection.buffer.count >= offset + 4 + length else { return }
            let mask = [UInt8](connection.buffer.dropFirst(offset).prefix(4))
            var payload = [UInt8](connection.buffer.dropFirst(offset + 4).prefix(length))
            for index in payload.indices { payload[index] ^= mask[index % 4] }
            connection.buffer = Data(connection.buffer.dropFirst(offset + 4 + length))
            switch opcode {
            case 0x8:
                sendFrame(connection, opcode: 0x8, payload: Data())
                close(connection)
            case 0x9:
                sendFrame(connection, opcode: 0xA, payload: Data(payload))
            default:
                break  // The panel never sends data frames; ignore them.
            }
        }
    }

    func sendText(_ connection: HTTPConnection, _ text: String) {
        sendFrame(connection, opcode: 0x1, payload: Data(text.utf8))
    }

    private func sendFrame(_ connection: HTTPConnection, opcode: UInt8, payload: Data) {
        guard !connection.closed, connection.isWebSocket else { return }
        var frame = Data([0x80 | opcode])
        if payload.count < 126 {
            frame.append(UInt8(payload.count))
        } else if payload.count <= 0xFFFF {
            frame.append(contentsOf: [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)])
        } else {
            frame.append(127)
            for shift in stride(from: 56, through: 0, by: -8) { frame.append(UInt8((payload.count >> shift) & 0xFF)) }
        }
        frame.append(payload)
        connection.nw.send(content: frame, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.close(connection) }
        })
    }
}
