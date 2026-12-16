import AppKit
import os
import SwiftUI
import XCTest
import WingmirrorShopify
@testable import Wingmirror

/// Connecting a store from the Mac: the menu's words, the question before disconnecting, what
/// is typed into the window and what is kept. Nothing here touches the Keychain or the network.
final class ShopifyConnectTests: XCTestCase {
    private let demo = ShopifyChecked(shop: ShopifyShop(name: "Demo Store", domain: "demo-store.myshopify.com", currency: "GBP", timezone: "Europe/London"), salesToday: Decimal(string: "4210.4"))

    /// Preferences of the test's own, emptied before and after.
    private func preferences(_ name: String = #function) -> UserDefaults {
        let suite = "wingmirror.tests.shopify.\(name)"
        UserDefaults().removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return UserDefaults(suiteName: suite)!
    }

    private func service(stores: ShopifyStores, secrets: ShopifySecretStore = ShopifyMemorySecrets(), published: @escaping ([String: Any]?) -> Void = { _ in }) -> ShopifyService {
        struct Silent: ShopifyTransport { func send(_ request: URLRequest) -> ShopifyResponse? { nil } }
        return ShopifyService(stores: stores, secrets: secrets, transport: Silent(), wanted: { false }, publish: published)
    }

    // MARK: the menu

    func testAStoresLineSaysHowItStands() {
        XCTAssertEqual(ShopifyWords.line(name: "Demo Store", problem: nil), "Demo Store: Connected")
        XCTAssertEqual(ShopifyWords.line(name: "Demo Store", problem: .refusedToken), "Demo Store: Token Refused, Connect Again")
        XCTAssertEqual(ShopifyWords.line(name: "Demo Store", problem: .missingScope), "Demo Store: Token Needs the read_reports Scope")
        XCTAssertEqual(ShopifyWords.line(name: "Demo Store", problem: .unreachable), "Demo Store: Shopify Cannot Be Reached")
        XCTAssertEqual(ShopifyWords.disconnect("Demo Store"), "Disconnect Demo Store…")
        XCTAssertEqual(ShopifyWords.connect, "Connect a Store…")
        XCTAssertEqual(ShopifyWords.checkNow, "Check Now")
        let every: [ShopifyProblem] = [.refusedToken, .refusedApp, .notPermitted, .missingScope, .frozen, .noStore, .paused(until: Date()), .unreachable, .shopifyFault(502), .unreadable, .noSecret]
        for problem in every {
            let words = ShopifyWords.standing(problem)
            XCTAssertFalse(words.isEmpty)
            XCTAssertFalse(words.hasSuffix("."), "a menu line is not a sentence: \(words)")
            XCTAssertLessThan(words.count, 48, words)
        }
    }

    func testDisconnectingAsksFirstAndSaysWhatGoesAndWhatStays() {
        let question = Confirmation.disconnectShopify(name: "Demo Store", domain: "demo-store.myshopify.com")
        XCTAssertEqual(question.title, "Disconnect Demo Store?")
        XCTAssertEqual(question.proceed, "Disconnect")
        XCTAssertTrue(question.detail.contains("demo-store.myshopify.com"))
        XCTAssertTrue(question.detail.contains("Keychain"))
        XCTAssertTrue(question.detail.contains("Nothing in the store changes"))

        let stores = ShopifyStores(defaults: nil), secrets = ShopifyMemorySecrets()
        let shopify = service(stores: stores, secrets: secrets)
        XCTAssertTrue(shopify.connect(demo, as: "demo-store.myshopify.com", with: .accessToken("made-up")))
        XCTAssertFalse(question.run(ask: { _ in false }) { shopify.disconnect("demo-store.myshopify.com") })
        XCTAssertEqual(stores.all.map(\.domain), ["demo-store.myshopify.com"], "gone without a yes")
        XCTAssertNotNil(secrets.credential(for: "demo-store.myshopify.com"))
        XCTAssertTrue(question.run(ask: { _ in true }) { shopify.disconnect("demo-store.myshopify.com") })
        XCTAssertTrue(stores.all.isEmpty)
        XCTAssertNil(secrets.credential(for: "demo-store.myshopify.com"), "the secret outlived the store")
    }

    // MARK: what is typed

    func testWhatIsTypedBecomesAStoresAddressAndSomethingToSignInWith() throws {
        let pasted = try ShopifyConnecting.entry(store: " https://admin.shopify.com/store/demo-store/settings ", kind: .token, token: "  made-up-token\n", id: "", secret: "").get()
        XCTAssertEqual(pasted.domain, "demo-store.myshopify.com")
        XCTAssertEqual(pasted.credential, .accessToken("made-up-token"))
        let app = try ShopifyConnecting.entry(store: "demo-store", kind: .client, token: "ignored", id: "an-id", secret: "a-secret").get()
        XCTAssertEqual(app.credential, .clientCredentials(id: "an-id", secret: "a-secret"))
    }

    func testWhatCannotBeUsedIsSaidBeforeAnythingIsSent() {
        func words(_ store: String, _ kind: ShopifySignIn, token: String = "", id: String = "", secret: String = "") -> String? {
            if case .failure(let problem) = ShopifyConnecting.entry(store: store, kind: kind, token: token, id: id, secret: secret) { return problem.words }
            return nil
        }
        XCTAssertEqual(words("", .token, token: "t"), ShopifyConnecting.badStore)
        XCTAssertEqual(words("demo-store.myshopify.com.example.com", .token, token: "t"), ShopifyConnecting.badStore)
        XCTAssertEqual(words("demo-store", .token, token: "  "), ShopifyConnecting.noToken)
        XCTAssertEqual(words("demo-store", .client, id: "an-id"), ShopifyConnecting.noClient)
        XCTAssertEqual(words("demo-store", .client, secret: "a-secret"), ShopifyConnecting.noClient)
    }

    func testTheStoresOwnNameAndTodaysFigureAreShownBeforeConnect() {
        let found = ShopifyConnecting.found(demo)
        XCTAssertEqual(found.store, "Demo Store · demo-store.myshopify.com")
        XCTAssertEqual(found.sales, "Sales today so far: £4,210.40")
        var early = demo
        early.salesToday = nil
        XCTAssertEqual(ShopifyConnecting.found(early).sales, "Shopify has no sales figure for today yet.")
        XCTAssertTrue(ShopifyConnecting.step(.checked(demo)).done)
        XCTAssertFalse(ShopifyConnecting.step(.editing).done)
        XCTAssertTrue(ShopifyConnecting.step(.failed(ShopifyProblem.refusedToken.reason)).detail.hasSuffix("Nothing was kept."))
    }

    func testChangingAnythingAfterACheckTakesTheCheckBack() {
        let model = ShopifyConnectModel()
        model.store = "demo-store"
        model.token = "made-up"
        for change in [{ (m: ShopifyConnectModel) in m.store = "another-store" }, { $0.token = "another" }, { $0.kind = .client }, { $0.clientID = "x" }, { $0.secret = "y" }] {
            model.state = .checked(demo)
            change(model)
            XCTAssertEqual(model.state, .editing, "what was checked is no longer what would be connected")
        }
        model.state = .failed("Shopify refused the token.")
        model.token = "a third"
        XCTAssertEqual(model.state, .editing)
    }

    /// Shopify can take a moment to answer. What is typed meanwhile was never checked, so the
    /// answer, when it comes, must not be taken as being about it.
    func testChangingAnythingWhileShopifyIsBeingAskedGivesUpThatCheck() {
        let model = ShopifyConnectModel()
        model.store = "demo-store"
        model.token = "made-up"
        model.state = .checking
        model.checkedWith = ("demo-store.myshopify.com", .accessToken("made-up"))
        model.token = "another, never checked"
        XCTAssertEqual(model.state, .editing)
        XCTAssertNil(model.checkedWith, "a check of what was there before would be kept for what is there now")
    }

    // MARK: what is kept, and where

    func testTheListOfStoresHoldsAddressesAndNamesAndNothingElse() throws {
        let defaults = preferences()
        let stores = ShopifyStores(defaults: defaults), secrets = ShopifyMemorySecrets()
        let shopify = service(stores: stores, secrets: secrets)
        XCTAssertTrue(shopify.connect(demo, as: "demo-store.myshopify.com", with: .clientCredentials(id: "made-up-id", secret: "made-up-secret")))
        let kept = try XCTUnwrap(defaults.array(forKey: ShopifyStores.key) as? [[String: String]])
        XCTAssertEqual(kept, [["domain": "demo-store.myshopify.com", "name": "Demo Store"]])
        let everything = "\(defaults.persistentDomain(forName: "wingmirror.tests.shopify.\(#function)") ?? [:])"
        XCTAssertFalse(everything.contains("made-up"), "a secret was written to the preferences")
        XCTAssertEqual(secrets.credential(for: "demo-store.myshopify.com"), .clientCredentials(id: "made-up-id", secret: "made-up-secret"))
        // Read back by the next launch.
        XCTAssertEqual(ShopifyStores(defaults: defaults).all, [ShopifyProvider.Store(domain: "demo-store.myshopify.com", name: "Demo Store")])
    }

    func testSeveralStoresKeepTheirOrderAndConnectingOneAgainReplacesIt() {
        let stores = ShopifyStores(defaults: nil), secrets = ShopifyMemorySecrets()
        let shopify = service(stores: stores, secrets: secrets)
        var second = demo
        second.shop.name = "Second Store"
        second.shop.domain = "second-store.myshopify.com"
        shopify.connect(demo, as: "demo-store.myshopify.com", with: .accessToken("one"))
        shopify.connect(second, as: "second-store.myshopify.com", with: .accessToken("two"))
        var renamed = demo
        renamed.shop.name = "Demo Store Ltd"
        shopify.connect(renamed, as: "demo-store.myshopify.com", with: .accessToken("three"))
        XCTAssertEqual(stores.all.map(\.name), ["Demo Store Ltd", "Second Store"])
        XCTAssertEqual(secrets.credential(for: "demo-store.myshopify.com"), .accessToken("three"))
        shopify.disconnect("demo-store.myshopify.com")
        XCTAssertEqual(stores.all.map(\.domain), ["second-store.myshopify.com"])
        XCTAssertEqual(secrets.credential(for: "second-store.myshopify.com"), .accessToken("two"))
    }

    func testAStoreIsListedUnderTheAddressItGaveForItself() {
        let stores = ShopifyStores(defaults: nil), secrets = ShopifyMemorySecrets()
        // Typed under an old name; Shopify answers with the store's own.
        service(stores: stores, secrets: secrets).connect(demo, as: "old-name.myshopify.com", with: .accessToken("made-up"))
        XCTAssertEqual(stores.all.map(\.domain), ["demo-store.myshopify.com"])
        XCTAssertNotNil(secrets.credential(for: "demo-store.myshopify.com"))
    }

    func testAnythingInThePreferencesThatIsNotAStoresAddressIsLeftOut() {
        let defaults = preferences()
        defaults.set([["domain": "demo-store.myshopify.com", "name": "Demo Store"], ["domain": "example.com", "name": "Not a store"], ["name": "No address"],
                      ["domain": "demo-store.myshopify.com", "name": "Twice"], ["domain": "Demo-Store.myshopify.com"]], forKey: ShopifyStores.key)
        XCTAssertEqual(ShopifyStores(defaults: defaults).all, [ShopifyProvider.Store(domain: "demo-store.myshopify.com", name: "Demo Store")])
    }

    func testIfTheSecretCannotBeKeptNothingIsConnected() {
        final class Full: ShopifySecretStore {
            func credential(for domain: String) -> ShopifyCredential? { nil }
            func keep(_ credential: ShopifyCredential, for domain: String) -> Bool { false }
            func remove(for domain: String) -> Bool { false }
        }
        let stores = ShopifyStores(defaults: nil)
        struct Silent: ShopifyTransport { func send(_ request: URLRequest) -> ShopifyResponse? { nil } }
        let shopify = ShopifyService(stores: stores, secrets: Full(), transport: Silent(), wanted: { false }, publish: { _ in })
        XCTAssertFalse(shopify.connect(demo, as: "demo-store.myshopify.com", with: .accessToken("made-up")))
        XCTAssertTrue(stores.all.isEmpty)
    }

    func testAFailedReplaceOrDisconnectLeavesTheStoreVisibleForRetry() {
        final class Locked: ShopifySecretStore {
            let memory = ShopifyMemorySecrets()
            var locked = false
            func credential(for domain: String) -> ShopifyCredential? { memory.credential(for: domain) }
            func keep(_ credential: ShopifyCredential, for domain: String) -> Bool { !locked && memory.keep(credential, for: domain) }
            func remove(for domain: String) -> Bool { !locked && memory.remove(for: domain) }
        }
        let defaults = preferences()
        let stores = ShopifyStores(defaults: defaults), secrets = Locked()
        let shopify = service(stores: stores, secrets: secrets)
        let domain = demo.shop.domain
        XCTAssertTrue(shopify.connect(demo, as: domain, with: .accessToken("original")))
        secrets.locked = true
        var renamed = demo
        renamed.shop.name = "Replacement"
        XCTAssertFalse(shopify.connect(renamed, as: domain, with: .accessToken("replacement")))
        XCTAssertFalse(shopify.disconnect(domain))
        XCTAssertEqual(stores.all.map(\.name), [demo.shop.name])
        XCTAssertEqual(ShopifyStores(defaults: defaults).all, stores.all)
        XCTAssertEqual(secrets.credential(for: domain), .accessToken("original"))
        secrets.locked = false
        XCTAssertTrue(shopify.disconnect(domain))
        XCTAssertNil(secrets.credential(for: domain))
        XCTAssertTrue(ShopifyStores(defaults: defaults).all.isEmpty)
    }

    func testDisconnectCancelsTheInFlightRequestBeforeAnotherCanStart() {
        final class Held: ShopifyTransport, Sendable {
            let started = DispatchSemaphore(value: 0)
            let cancelled = DispatchSemaphore(value: 0)
            let requests = OSAllocatedUnfairLock(initialState: 0)
            func send(_ request: URLRequest) -> ShopifyResponse? {
                XCTFail("the provider must register for cancellation")
                return nil
            }
            func send(_ request: URLRequest, begin: (@escaping @Sendable () -> Void) -> Bool) -> ShopifyResponse? {
                guard begin({ [cancelled] in cancelled.signal() }) else { return nil }
                requests.withLock { $0 += 1 }
                started.signal()
                XCTAssertEqual(cancelled.wait(timeout: .now() + 3), .success)
                return nil
            }
        }
        let held = Held()
        let shopify = ShopifyService(stores: ShopifyStores(defaults: nil), secrets: ShopifyMemorySecrets(),
                                     transport: held, wanted: { true }, publish: { _ in })
        let domain = demo.shop.domain
        XCTAssertTrue(shopify.connect(demo, as: domain, with: .accessToken("test")))
        XCTAssertEqual(held.started.wait(timeout: .now() + 3), .success)
        XCTAssertTrue(shopify.disconnect(domain))
        XCTAssertEqual(shopify.provider.requests, 0, "the client was discarded")
        XCTAssertTrue(shopify.provider.problems().isEmpty)
        XCTAssertEqual(held.requests.withLock { $0 }, 1)
    }

    // MARK: the window

    private func model(_ fill: (ShopifyConnectModel) -> Void = { _ in }) -> ShopifyConnectModel {
        let model = ShopifyConnectModel()
        model.store = "demo-store"
        fill(model)
        return model
    }

    @MainActor func testTheWindowLaysOutInEveryState() {
        let states: [ShopifyConnectModel] = [
            model(), model { $0.kind = .client }, model { $0.state = .checking }, model { $0.token = "made-up"; $0.state = .checked(demo) },
            model { $0.kind = .client; $0.state = .failed(ShopifyProblem.notPermitted.reason) }, model { $0.state = .failed(ShopifyConnecting.badStore) },
        ]
        for state in states {
            let size = NSHostingView(rootView: ShopifyConnectView(model: state)).fittingSize
            XCTAssertEqual(size.width, ShopifyConnectView.width)
            XCTAssertGreaterThan(size.height, 400)
            XCTAssertLessThan(size.height, 820, "taller than a small laptop's screen has room for")
        }
    }

    @MainActor func testSmallScreensKeepTheActionsInPlaceWhenAResultArrives() {
        let connection = model { $0.kind = .client }
        let visibleHeight: CGFloat = 480
        let view = NSHostingView(rootView: ShopifyConnectView(model: connection, screenHeight: visibleHeight))
        let size = view.fittingSize
        XCTAssertLessThanOrEqual(size.height, visibleHeight)
        XCTAssertLessThan(size.height, ShopifyConnectView.height(for: 900))
        for state in [ShopifyConnecting.State.checking, .checked(demo), .failed(ShopifyProblem.notPermitted.reason)] {
            connection.state = state
            XCTAssertEqual(view.fittingSize, size)
        }
    }

    /// The connect window in the states that need a store to reach.
    @MainActor func testDrawsTheWindowForLookingAt() throws {
        guard let folder = pictureFolder else { throw XCTSkip("set WINGMIRROR_TEST_PICTURES to a folder to have the pictures drawn") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, ShopifyConnectModel)] = [
            ("shopify-connect", model { $0.store = "" }),
            ("shopify-connect-app", model { $0.kind = .client; $0.clientID = "0123456789abcdef0123456789abcdef"; $0.secret = "made-up-secret" }),
            ("shopify-connect-checked", model { $0.token = "made-up-token-made-up"; $0.state = .checked(demo) }),
            ("shopify-connect-app-checked", model { $0.kind = .client; $0.clientID = "0123456789abcdef0123456789abcdef"; $0.secret = "made-up-secret"; $0.state = .checked(demo) }),
            ("shopify-connect-refused", model { $0.token = "made-up-token"; $0.state = .failed(ShopifyProblem.refusedToken.reason) }),
            ("shopify-connect-small", model { $0.kind = .client; $0.store = "https://admin.shopify.com/store/demo-store" }),
        ]
        for (name, model) in states {
            let view = NSHostingView(rootView: ShopifyConnectView(model: model, screenHeight: name == "shopify-connect-small" ? 480 : .infinity))
            view.appearance = NSAppearance(named: .darkAqua)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let holder = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            holder.contentView = view
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name).png"))
        }
    }
}
