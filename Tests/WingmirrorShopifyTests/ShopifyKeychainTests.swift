import Security
import XCTest
@testable import WingmirrorShopify

/// No Security framework operation runs in these tests. A trapped operation records the query
/// and returns the same statuses the Keychain would for a locked or missing item.
final class ShopifyKeychainTests: XCTestCase {
    private let domain = "demo-store.myshopify.com"
    private let old = ShopifyCredential.accessToken("old-demo")
    private let fresh = ShopifyCredential.clientCredentials(id: "demo", secret: "new-demo")

    func testAFailedReplacementLeavesTheExistingCredentialIntact() {
        var saved = old.data
        var writable = false
        let secrets = ShopifyKeychain(items: .init(read: { _ in saved }, update: { query, values in
            let item = query as NSDictionary
            XCTAssertEqual(item[kSecAttrService] as? String, ShopifyKeychain.service)
            XCTAssertEqual(item[kSecAttrAccount] as? String, self.domain)
            guard writable else { return errSecInteractionNotAllowed }
            guard let data = (values as NSDictionary)[kSecValueData] as? Data else { return errSecParam }
            saved = data
            return errSecSuccess
        }, add: { _ in XCTFail("a replacement cannot add a new item"); return errSecDuplicateItem },
           delete: { _ in XCTFail("a replacement cannot delete the old item"); return errSecSuccess }))
        XCTAssertFalse(secrets.keep(fresh, for: domain))
        XCTAssertEqual(secrets.credential(for: domain), old)
        writable = true
        XCTAssertTrue(secrets.keep(fresh, for: domain))
        XCTAssertEqual(secrets.credential(for: domain), fresh)
    }

    func testOnlyAMissingCredentialIsAddedAndTheResultIsChecked() {
        var canAdd = false
        let secrets = ShopifyKeychain(items: .init(read: { _ in nil }, update: { _, _ in errSecItemNotFound },
            add: { query in
                let item = query as NSDictionary
                XCTAssertEqual(item[kSecAttrAccount] as? String, self.domain)
                XCTAssertEqual(item[kSecValueData] as? Data, self.fresh.data)
                XCTAssertEqual(item[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
                return canAdd ? errSecSuccess : errSecDuplicateItem
            }, delete: { _ in XCTFail("must never remove an item during a save"); return errSecSuccess }))
        XCTAssertFalse(secrets.keep(fresh, for: domain))
        canAdd = true
        XCTAssertTrue(secrets.keep(fresh, for: domain))
    }

    func testOnlySuccessAndAlreadyMissingCountAsRemoval() {
        var status = errSecInteractionNotAllowed
        let secrets = ShopifyKeychain(items: .init(read: { _ in nil }, update: { _, _ in errSecParam },
                                                   add: { _ in errSecParam }, delete: { _ in status }))
        XCTAssertFalse(secrets.remove(for: domain))
        status = errSecSuccess
        XCTAssertTrue(secrets.remove(for: domain))
        status = errSecItemNotFound
        XCTAssertTrue(secrets.remove(for: domain))
    }
}
