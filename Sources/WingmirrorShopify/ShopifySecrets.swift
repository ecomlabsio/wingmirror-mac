import Foundation
import Security

/// Where what a store is signed in to with is kept, by the store's address.
public protocol ShopifySecretStore: AnyObject {
    func credential(for domain: String) -> ShopifyCredential?
    /// Keeps it, in place of any kept before. False if it could not be kept.
    @discardableResult func keep(_ credential: ShopifyCredential, for domain: String) -> Bool
    /// True once no secret remains, including when there was none to begin with.
    @discardableResult func remove(for domain: String) -> Bool
}

/// Kept for as long as the app runs and no longer. What the tests use, and a run on a spare
/// port that is handed a store for one sitting: nothing reaches the Keychain or a file.
public final class ShopifyMemorySecrets: ShopifySecretStore {
    private var kept: [String: ShopifyCredential]
    private let lock = NSLock()

    public init(_ kept: [String: ShopifyCredential] = [:]) { self.kept = kept }

    public func credential(for domain: String) -> ShopifyCredential? {
        lock.lock(); defer { lock.unlock() }
        return kept[domain]
    }

    @discardableResult
    public func keep(_ credential: ShopifyCredential, for domain: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        kept[domain] = credential
        return true
    }

    @discardableResult
    public func remove(for domain: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        kept[domain] = nil
        return true
    }
}

/// The Mac's Keychain: one generic password for each store, under a service name of the app's
/// own, with the store's address as the account. It stays on this Mac (it is not synchronised),
/// and can be read once the Mac has been unlocked after starting, since the app opens at login.
public final class ShopifyKeychain: ShopifySecretStore {
    public static let service = "app.wingmirror.Wingmirror.shopify"

    /// The four Keychain operations, replaceable together so tests never reach real passwords.
    struct Items {
        let read: (CFDictionary) -> Data?
        let update: (CFDictionary, CFDictionary) -> OSStatus
        let add: (CFDictionary) -> OSStatus
        let delete: (CFDictionary) -> OSStatus
    }
    private let items: Items

    public convenience init() {
        self.init(items: Items(read: { query in
            var found: CFTypeRef?
            guard SecItemCopyMatching(query, &found) == errSecSuccess else { return nil }
            return found as? Data
        }, update: SecItemUpdate, add: { SecItemAdd($0, nil) }, delete: SecItemDelete))
    }

    init(items: Items) { self.items = items }

    private func item(_ domain: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: domain]
    }

    public func credential(for domain: String) -> ShopifyCredential? {
        var query = item(domain)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return items.read(query as CFDictionary).flatMap(ShopifyCredential.init(data:))
    }

    @discardableResult
    public func keep(_ credential: ShopifyCredential, for domain: String) -> Bool {
        // Never delete a working credential to replace it. Only absence justifies an add.
        let query = item(domain)
        let changes = [kSecValueData as String: credential.data]
        switch items.update(query as CFDictionary, changes as CFDictionary) {
        case errSecSuccess: return true
        case errSecItemNotFound: break
        default: return false
        }
        var added = query
        added[kSecValueData as String] = credential.data
        added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        added[kSecAttrLabel as String] = "Wingmirror: \(domain)"
        return items.add(added as CFDictionary) == errSecSuccess
    }

    @discardableResult
    public func remove(for domain: String) -> Bool {
        let status = items.delete(item(domain) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// What Check Connection found, shown before anything is kept: the store as it names itself,
/// and today's sales so far, so that a token for the wrong store is seen for what it is.
public struct ShopifyChecked: Equatable, Sendable {
    public var shop: ShopifyShop
    /// Nil if Shopify gave no figure for today yet.
    public var salesToday: Decimal?

    public init(shop: ShopifyShop, salesToday: Decimal?) {
        self.shop = shop
        self.salesToday = salesToday
    }
}

public enum ShopifyCheck {
    /// Asks the store who it is and for today's sales, which also proves the token can read
    /// reports. Two requests, or three with a client ID and secret. Waits for them: never on
    /// the main thread.
    public static func run(domain: String, credential: ShopifyCredential, transport: ShopifyTransport) -> Result<ShopifyChecked, ShopifyProblem> {
        let client = ShopifyClient(domain: domain, credential: credential, transport: transport)
        return client.shop().flatMap { shop in
            client.table(.salesTotals(.today)).map { ShopifyChecked(shop: shop, salesToday: $0.number("total_sales")) }
        }
    }
}
