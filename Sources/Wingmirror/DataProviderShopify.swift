import Foundation
import WingmirrorBus
import WingmirrorShopify

/// Which stores are connected: their addresses and the names they gave, and nothing secret.
/// The live app keeps the list in its preferences; any other run keeps it only while it runs.
final class ShopifyStores {
    static let key = "shopifyStores"
    private let defaults: UserDefaults?
    private var held: [ShopifyProvider.Store]
    private let lock = NSLock()

    init(defaults: UserDefaults?, holding: [ShopifyProvider.Store] = []) {
        self.defaults = defaults
        var found = holding
        for entry in defaults?.array(forKey: Self.key) as? [[String: String]] ?? [] {
            // Anything that is not plainly a store's address is left out, however it got there.
            guard let domain = entry["domain"], ShopifyDomain.reduce(domain) == domain, !found.contains(where: { $0.domain == domain }) else { continue }
            found.append(ShopifyProvider.Store(domain: domain, name: entry["name"] ?? ShopifyDomain.name(of: domain)))
        }
        held = found
    }

    var all: [ShopifyProvider.Store] {
        lock.lock(); defer { lock.unlock() }
        return held
    }

    /// Adds a store, or gives one already there its new name, keeping its place.
    func add(_ store: ShopifyProvider.Store) {
        lock.lock(); defer { lock.unlock() }
        if let index = held.firstIndex(where: { $0.domain == store.domain }) { held[index] = store } else { held.append(store) }
        save()
    }

    func remove(_ domain: String) {
        lock.lock(); defer { lock.unlock() }
        held.removeAll { $0.domain == domain }
        save()
    }

    private func save() {
        defaults?.set(held.map { ["domain": $0.domain, "name": $0.name] }, forKey: Self.key)
    }
}

/// Everything the app has to do with Shopify, in one place: the list of stores, where their
/// secrets are kept, how Shopify is reached, and the provider that fills the `shopify` topic.
final class ShopifyService {
    let stores: ShopifyStores
    let secrets: ShopifySecretStore
    /// Setup checks and the provider can share a transport from different queues.
    let transport: any ShopifyTransport & Sendable
    let provider: ShopifyProvider
    /// What this run is, for the menu to say when it is not the ordinary thing.
    let note: String?

    init(stores: ShopifyStores, secrets: ShopifySecretStore, transport: any ShopifyTransport & Sendable, note: String? = nil,
         clock: (() -> Date)? = nil, counting: Bool = false, wanted: @escaping () -> Bool, publish: @escaping ([String: Any]?) -> Void, log: @escaping (String) -> Void = { _ in }) {
        self.stores = stores
        self.secrets = secrets
        self.transport = transport
        self.note = note
        provider = ShopifyProvider(stores: { stores.all }, secrets: secrets, transport: transport, wanted: wanted, publish: publish, clock: clock, counting: counting, note: log)
    }

    /// The service for this run.
    ///
    /// The live app, on port 7317, keeps its secrets in the Keychain and its list of stores in
    /// its preferences. Nothing else does either: a picture, a test or a run on a spare port
    /// keeps both in memory and loses them when it quits. Such a run can be given made-up
    /// figures from a folder (`WINGMIRROR_SHOPIFY_FIXTURES`), which uses no network at all, or
    /// a real store for one sitting (`WINGMIRROR_SHOPIFY_STORE` and `WINGMIRROR_SHOPIFY_TOKEN`),
    /// which is never written anywhere. The live app ignores all three. While diagnostics are being
    /// recorded each refresh adds a line to the log: which periods, and how many requests and
    /// points so far. Never a figure, a name or an address.
    static func make(port: UInt16, snapshot: Bool, environment: [String: String], bus: Bus, counting: Bool = false, log: @escaping (String) -> Void) -> ShopifyService {
        let wanted = { bus.wants("shopify") }
        let publish = { (value: [String: Any]?) in bus.publish("shopify", value) }
        if port == 7317, !snapshot {
            return ShopifyService(stores: ShopifyStores(defaults: .standard), secrets: ShopifyKeychain(), transport: ShopifyNetwork(), counting: counting, wanted: wanted, publish: publish, log: log)
        }
        if port != 7317, let folder = environment["WINGMIRROR_SHOPIFY_FIXTURES"], !folder.isEmpty {
            let files = ShopifyFixtures(folder: URL(fileURLWithPath: folder, isDirectory: true))
            let store = ShopifyProvider.Store(domain: "demo-store.myshopify.com", name: "demo-store")
            let pinned = files.clock
            return ShopifyService(stores: ShopifyStores(defaults: nil, holding: [store]), secrets: ShopifyMemorySecrets([store.domain: .accessToken("made-up")]), transport: files,
                                  note: "Made-up figures from a folder", clock: pinned.map { moment in { moment } }, counting: counting, wanted: wanted, publish: publish, log: log)
        }
        if port != 7317, let named = environment["WINGMIRROR_SHOPIFY_STORE"], let token = environment["WINGMIRROR_SHOPIFY_TOKEN"], !token.isEmpty,
           let domain = ShopifyDomain.reduce(named) {
            let store = ShopifyProvider.Store(domain: domain, name: ShopifyDomain.name(of: domain))
            return ShopifyService(stores: ShopifyStores(defaults: nil, holding: [store]), secrets: ShopifyMemorySecrets([domain: .accessToken(token)]), transport: ShopifyNetwork(),
                                  note: "A store handed to this run, kept nowhere", counting: counting, wanted: wanted, publish: publish, log: log)
        }
        return ShopifyService(stores: ShopifyStores(defaults: nil), secrets: ShopifyMemorySecrets(), transport: ShopifyNetwork(),
                              note: "A spare port: a store connected here is forgotten when it quits", counting: counting, wanted: wanted, publish: publish, log: log)
    }

    /// Keeps what a checked connection was made with and starts asking for its figures. The
    /// store goes on the list under the address it gave for itself. False if the secret could
    /// not be kept, in which case nothing is changed.
    @discardableResult
    func connect(_ checked: ShopifyChecked, as entered: String, with credential: ShopifyCredential) -> Bool {
        let domain = ShopifyDomain.reduce(checked.shop.domain) ?? entered
        guard secrets.keep(credential, for: domain) else { return false }
        stores.add(ShopifyProvider.Store(domain: domain, name: checked.shop.name))
        provider.forget(domain)
        return true
    }

    /// Keep a failed removal visible in the menu so the owner can retry.
    @discardableResult
    func disconnect(_ domain: String) -> Bool {
        guard secrets.remove(for: domain) else { return false }
        stores.remove(domain)
        provider.forget(domain)
        return true
    }
}
