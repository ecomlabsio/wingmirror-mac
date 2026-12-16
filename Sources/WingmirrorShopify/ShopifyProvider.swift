import Foundation

/// Keeps the `shopify` topic filled for the connected stores.
///
/// It works only while something wants the topic. Then, for each store, it asks for all three
/// periods so that the widget can change between them at once, and afterwards asks again for
/// today every minute and for the longer two every five. A failure leaves the last figures
/// standing with the reason beside them, and is tried again after a wait that doubles; a
/// problem only the owner can mend is tried again every fifteen minutes, or when they ask.
///
/// The cost. Each period is five questions, about 25 points of Shopify's ShopifyQL budget,
/// which is 1,000 points a minute for each store. A minute in which all three periods are
/// asked for costs about 75, and any ten minutes cost about 350 in 70 requests.
///
/// The clients, figures and polling callbacks live on the private serial queue. The timer
/// lifetime, menu status and cancellation are guarded by `lock`. In particular the queue
/// never holds that lock while waiting for a network response.
public final class ShopifyProvider: @unchecked Sendable {
    public struct Store: Equatable, Sendable {
        public var domain: String
        public var name: String

        public init(domain: String, name: String) {
            self.domain = domain
            self.name = name
        }
    }

    public static let todayEvery: TimeInterval = 60
    public static let longerEvery: TimeInterval = 300
    /// How often it looks for something to do. A look that finds nothing due costs nothing, and a
    /// widget just put on a page should not wait long for its first figures.
    static let pace: TimeInterval = 1

    private let stores: () -> [Store]
    private let secrets: ShopifySecretStore
    private let transport: ShopifyTransport
    private let wanted: () -> Bool
    private let publish: ([String: Any]?) -> Void
    private let now: () -> Date
    /// The moment the figures are for, when that is not the present (made-up figures).
    private let clock: (() -> Date)?
    private let note: (String) -> Void
    /// Whether each refresh is noted too, with what has been spent so far, and not only a failure.
    private let counting: Bool
    private let queue = DispatchQueue(label: "wingmirror.data.shopify", qos: .utility)
    private var timer: DispatchSourceTimer?

    private final class State {
        var client: ShopifyClient
        var shop: ShopifyShop?
        var periods: [ShopifyPeriod: [String: Any]] = [:]
        var fetched: [ShopifyPeriod: Date] = [:]
        var problem: ShopifyProblem?
        var failures = 0
        var notBefore: Date?

        init(client: ShopifyClient) { self.client = client }
    }
    private var states: [String: State] = [:]
    /// Stores with nothing kept to sign in with, and when each is next looked for.
    private var unsigned: [String: Date] = [:]
    private var published = false

    /// How each store stands, for the menu, which reads it from the main thread.
    private var standing: [String: ShopifyProblem?] = [:]
    // The main thread can disconnect or replace a store while the provider is waiting for a
    // reply. Only the short hand-off of a request or publication shares this lock with it.
    private let lock = NSRecursiveLock()
    private var invalidated: Set<String> = []
    private var inFlight: (domain: String, cancel: @Sendable () -> Void)?

    /// Cover every send, including token exchange and the client's automatic 401 retry.
    private struct StoreTransport: ShopifyTransport {
        weak var provider: ShopifyProvider?
        let domain: String

        func send(_ request: URLRequest) -> ShopifyResponse? {
            guard let provider else { return nil }
            defer { provider.lock.withLock { provider.inFlight = nil } }
            return provider.transport.send(request) { cancel in
                provider.lock.withLock {
                    guard !provider.invalidated.contains(domain) else { return false }
                    provider.inFlight = (domain, cancel)
                    return true
                }
            }
        }
    }

    public init(stores: @escaping () -> [Store], secrets: ShopifySecretStore, transport: ShopifyTransport,
                wanted: @escaping () -> Bool, publish: @escaping ([String: Any]?) -> Void,
                now: @escaping () -> Date = Date.init, clock: (() -> Date)? = nil, counting: Bool = false, note: @escaping (String) -> Void = { _ in }) {
        self.stores = stores
        self.secrets = secrets
        self.transport = transport
        self.wanted = wanted
        self.publish = publish
        self.now = now
        self.clock = clock
        self.note = note
        self.counting = counting
    }

    public func start() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.pace, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        self.timer = timer
    }

    /// Asks again now, whatever was being waited for, except a pause Shopify itself asked for.
    public func checkNow() {
        queue.async { [weak self] in
            guard let self else { return }
            for state in self.states.values {
                state.notBefore = nil
                state.failures = 0
                state.fetched = [:]
            }
            self.unsigned = [:]
            self.poll()
        }
    }

    /// Stop the current refresh immediately. Removing the cached client itself must wait
    /// for the queue that owns it, but no further requests may start with that credential.
    public func forget(_ domain: String) {
        let cancel = lock.withLock {
            invalidated.insert(domain)
            standing[domain] = nil
            return inFlight?.domain == domain ? inFlight?.cancel : nil
        }
        cancel?()
        queue.async { [weak self] in self?.poll() }
    }

    /// What is wrong with each store that has been asked, nil where nothing is. A store not in
    /// it has not been asked yet.
    public func problems() -> [String: ShopifyProblem?] {
        lock.lock(); defer { lock.unlock() }
        return standing
    }

    /// The requests sent so far, over every store.
    public var requests: Int { queue.sync { states.values.reduce(0) { $0 + $1.client.sent } } }

    /// Tests without a running timer can ask for one complete pass and wait for it.
    public func tick() {
        queue.sync { poll() }
    }

    private func poll() {
        let changed = lock.withLock {
            defer { invalidated.removeAll() }
            return invalidated
        }
        for domain in changed {
            states[domain] = nil
            unsigned[domain] = nil
        }
        guard wanted() else {
            // Nobody is showing the figures: nothing is asked, and what was published is withdrawn.
            if published { publish(nil); published = false }
            return
        }
        let connected = stores()
        states = states.filter { state in connected.contains { $0.domain == state.key } }
        // What is known goes out before anything is asked, so a store just connected shows as
        // connecting and not as missing.
        send(connected)
        for store in connected {
            guard lock.withLock({ invalidated.isEmpty }) else { return }
            if refresh(store) { send(connected) }
        }
    }

    /// Asks one store for whatever is due. True if anything changed.
    private func refresh(_ store: Store) -> Bool {
        let moment = now()
        let state: State
        if let known = states[store.domain] {
            state = known
        } else {
            // The Keychain is read once for a store, not at every look: again only after the
            // store is connected afresh, or the owner asks.
            if let wait = unsigned[store.domain], moment < wait { return false }
            guard let credential = secrets.credential(for: store.domain) else {
                unsigned[store.domain] = moment.addingTimeInterval(900)
                setStanding(store.domain, .noSecret)
                return true
            }
            unsigned[store.domain] = nil
            let scoped = StoreTransport(provider: self, domain: store.domain)
            state = State(client: ShopifyClient(domain: store.domain, credential: credential, transport: scoped, now: now))
            states[store.domain] = state
        }
        if let wait = state.notBefore, moment < wait { return false }
        let due = ShopifyPeriod.allCases.filter { period in
            guard let last = state.fetched[period] else { return true }
            return moment.timeIntervalSince(last) >= (period == .today ? Self.todayEvery : Self.longerEvery)
        }
        guard state.shop == nil || !due.isEmpty else { return false }

        var failed: ShopifyProblem?
        if state.shop == nil {
            switch state.client.shop() {
            case .success(let shop): state.shop = shop
            case .failure(let problem): failed = problem
            }
        }
        if failed == nil, let shop = state.shop {
            for period in due {
                var tables = ShopifyFigures.Tables()
                for query in ShopifyQuery.figures(period) where failed == nil {
                    switch state.client.table(query) {
                    case .failure(let problem): failed = problem
                    case .success(let table):
                        switch query {
                        case .salesTotals: tables.salesTotals = table
                        case .sessionsTotals: tables.sessionsTotals = table
                        case .salesSeries: tables.salesSeries = table
                        case .sessionsSeries: tables.sessionsSeries = table
                        case .products: tables.products = table
                        case .shop: break
                        }
                    }
                }
                guard failed == nil else { break }
                state.periods[period] = ShopifyFigures.period(period, tables: tables, timezone: shop.timezone, now: clock?() ?? now())
                state.fetched[period] = now()
            }
        }

        guard lock.withLock({ !invalidated.contains(store.domain) }) else { return false }
        if let failed {
            state.failures += 1
            state.problem = failed
            state.notBefore = Self.retry(after: failed, failures: state.failures, now: now())
            note("shopify: \(failed.word), try \(state.failures)")
        } else {
            state.failures = 0
            state.problem = nil
            state.notBefore = nil
            // Counts only: which periods, and how much has been asked of this store since the app opened.
            if counting { note("shopify: refreshed \(due.map(\.rawValue).joined(separator: " ")), \(state.client.sent) requests and \(state.client.spent) points so far") }
        }
        setStanding(store.domain, state.problem)
        return true
    }

    /// When to ask again after a failure: when Shopify said, for a pause; in fifteen minutes
    /// for something only the owner can mend; otherwise after half a minute, doubling to five.
    static func retry(after problem: ShopifyProblem, failures: Int, now: Date) -> Date {
        if case .paused(let until) = problem { return until }
        if problem.owners { return now.addingTimeInterval(900) }
        return now.addingTimeInterval(min(300, 30 * pow(2, Double(max(failures, 1) - 1))))
    }

    private func setStanding(_ domain: String, _ problem: ShopifyProblem?) {
        lock.lock(); defer { lock.unlock() }
        guard !invalidated.contains(domain) else { return }
        standing[domain] = .some(problem)
    }

    private func send(_ connected: [Store]) {
        lock.lock()
        standing = standing.filter { known in connected.contains { $0.domain == known.key } }
        let standing = self.standing
        lock.unlock()
        let stamp = ISO8601DateFormatter()
        let list: [[String: Any]] = connected.map { store in
            let state = states[store.domain]
            let problem = state?.problem ?? (standing[store.domain] ?? nil)
            var periods: [String: Any] = [:]
            for period in ShopifyPeriod.allCases { periods[period.rawValue] = state?.periods[period] ?? NSNull() }
            let fetched: String? = (state?.fetched[.today]).map { stamp.string(from: $0) }
            return [
                "domain": store.domain,
                "name": state?.shop?.name ?? store.name,
                "currency": state?.shop?.currency ?? NSNull() as Any,
                "timezone": state?.shop?.timezone ?? NSNull() as Any,
                // The figures for today are the newest, so theirs is the time given.
                "fetched_at": fetched.map { $0 as Any } ?? NSNull(),
                "problem": problem.map { ["reason": $0.reason, "short": $0.brief, "owner": $0.owners] as [String: Any] } ?? NSNull() as Any,
                "periods": periods,
            ]
        }
        lock.withLock {
            // A disconnect during this pass queued a fresh poll with the new list.
            guard invalidated.isEmpty else { return }
            publish(["stores": list])
            published = true
        }
    }
}
