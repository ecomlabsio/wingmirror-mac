import Foundation

/// What came back from Shopify: the status, the headers with their names in lower case, and the body.
public struct ShopifyResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// How a request reaches Shopify. The app sends over the network; the tests, and a run on made-up
/// figures, answer from files. Nil means no answer at all: the network is down, the name did not
/// resolve, the time ran out.
public protocol ShopifyTransport {
    func send(_ request: URLRequest) -> ShopifyResponse?
    /// Register how to interrupt this particular request before starting it. False means it
    /// was already cancelled, for example if a store was disconnected during a previous call.
    func send(_ request: URLRequest, begin: (@escaping @Sendable () -> Void) -> Bool) -> ShopifyResponse?
}

extension ShopifyTransport {
    /// Fixture transports need only check whether the request is still wanted.
    public func send(_ request: URLRequest, begin: (@escaping @Sendable () -> Void) -> Bool) -> ShopifyResponse? {
        begin({}) ? send(request) : nil
    }
}

/// The network. One request at a time is waited for, so it must not be used on the main thread.
/// Nothing is cached or kept, no cookie is taken, and a redirect is never followed: the token
/// goes to the store's own address and nowhere it is pointed on to.
public final class ShopifyNetwork: ShopifyTransport, Sendable {
    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    public func send(_ request: URLRequest) -> ShopifyResponse? {
        send(request, begin: { _ in true })
    }

    /// One writer and one reader. The semaphore hands ownership of the response to the reader.
    private final class Reply: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        var answer: ShopifyResponse?
    }

    public func send(_ request: URLRequest, begin: (@escaping @Sendable () -> Void) -> Bool) -> ShopifyResponse? {
        let reply = Reply()
        let task = session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (name, value) in http.allHeaderFields { headers["\(name)".lowercased()] = "\(value)" }
                reply.answer = ShopifyResponse(status: http.statusCode, headers: headers, body: data ?? Data())
            }
            reply.done.signal()
        }
        guard begin({ task.cancel() }) else { task.cancel(); return nil }
        task.resume()
        reply.done.wait()
        return reply.answer
    }
}

/// Answers from a folder of files, one for each question and named for it (`shop.json`,
/// `sales-totals-today.json` and so on), with no network at all. For pictures and for trying the
/// widget without a store. A question with no file gets 404, as a store that is not there would give.
public struct ShopifyFixtures: ShopifyTransport, Sendable {
    public var folder: URL

    public init(folder: URL) { self.folder = folder }

    public func send(_ request: URLRequest) -> ShopifyResponse? {
        guard let body = request.httpBody, let sent = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let document = sent["query"] as? String, let query = ShopifyQuery.all.first(where: { $0.document == document }),
              let data = try? Data(contentsOf: folder.appendingPathComponent(query.name + ".json")) else {
            return ShopifyResponse(status: 404, body: Data())
        }
        return ShopifyResponse(status: 200, body: data)
    }

    /// The moment the figures in the folder were made up for, from `clock.json` (`{"now": "…"}`),
    /// so that a picture drawn from them shows the same hour of the day whenever it is drawn.
    public var clock: Date? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("clock.json")),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let now = object["now"] as? String else { return nil }
        return ISO8601DateFormatter().date(from: now)
    }
}
