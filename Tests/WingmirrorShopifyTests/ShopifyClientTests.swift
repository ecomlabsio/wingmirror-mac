import XCTest
@testable import WingmirrorShopify

/// The made-up answers in Tests/fixtures/shopify. Those at the top of the folder are in the
/// shapes captured from a real store on 27 Nov 2026, with every figure and name made up. Those in
/// `reference` are answers this app has never been given (a throttle, a missing scope, a query
/// not understood, a token from the client credentials grant) and are written from Shopify's
/// reference, not from a capture.
let shopifyFixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/shopify")

func shopifyFixture(_ name: String) -> Data {
    (try? Data(contentsOf: shopifyFixtures.appendingPathComponent(name + ".json"))) ?? Data()
}

/// Stands in for the network: answers as it is told to, and keeps what it was sent.
final class StubTransport: ShopifyTransport {
    var requests: [URLRequest] = []
    var answer: (URLRequest) -> ShopifyResponse?

    init(_ answer: @escaping (URLRequest) -> ShopifyResponse? = { _ in nil }) { self.answer = answer }

    func send(_ request: URLRequest) -> ShopifyResponse? {
        requests.append(request)
        return answer(request)
    }

    /// The store in the fixtures folder.
    static func fixtures() -> StubTransport {
        let files = ShopifyFixtures(folder: shopifyFixtures)
        return StubTransport { files.send($0) }
    }

    var documents: [String] {
        requests.compactMap { $0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["query"] as? String }
    }
}

final class ShopifyClientTests: XCTestCase {
    private let domain = "demo-store.myshopify.com"
    private func client(_ transport: ShopifyTransport, _ credential: ShopifyCredential = .accessToken("made-up"), now: @escaping () -> Date = Date.init) -> ShopifyClient {
        ShopifyClient(domain: domain, credential: credential, transport: transport, now: now)
    }
    private func ok(_ name: String) -> ShopifyResponse { ShopifyResponse(status: 200, body: shopifyFixture(name)) }

    // MARK: what is sent

    func testARequestGoesToTheStoresOwnAddressWithTheTokenInItsHeader() throws {
        let transport = StubTransport.fixtures()
        _ = client(transport).shop()
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://demo-store.myshopify.com/admin/api/2026-10/graphql.json")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Shopify-Access-Token"), "made-up")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(transport.documents, ["{ shop { name myshopifyDomain currencyCode ianaTimezone } }"])
    }

    func testNothingIsSentToAnAddressThatIsNotAStores() {
        let transport = StubTransport.fixtures()
        for address in ["demo-store.myshopify.com.example.com", "example.com", "demo-store.myshopify.com/x", ""] {
            let odd = ShopifyClient(domain: address, credential: .accessToken("made-up"), transport: transport)
            XCTAssertEqual(odd.shop(), .failure(.unreadable), address)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testEveryQuestionIsAQueryAndThereIsNoWayToAskAnother() {
        XCTAssertEqual(ShopifyQuery.all.count, 16)
        XCTAssertEqual(Set(ShopifyQuery.all.map(\.name)).count, 16)
        for query in ShopifyQuery.all {
            XCTAssertTrue(query.document.hasPrefix("{ "), query.name)
            XCTAssertFalse(query.document.lowercased().contains("mutation"), query.name)
            XCTAssertTrue(ShopifyQuery.permits(query.document), query.name)
        }
        XCTAssertFalse(ShopifyQuery.permits("mutation { shopUpdate(input: {}) { shop { id } } }"))
        XCTAssertFalse(ShopifyQuery.permits("{ orders(first: 5) { nodes { id email } } }"))
        XCTAssertFalse(ShopifyQuery.permits(ShopifyQuery.shop.document + " "))
    }

    func testTheQueriesAreTheOnesThatWereRunAgainstARealStore() {
        XCTAssertEqual(ShopifyQuery.salesTotals(.today).shopifyQL, "FROM sales SHOW total_sales, orders, average_order_value SINCE today UNTIL today COMPARE TO previous_period")
        XCTAssertEqual(ShopifyQuery.sessionsTotals(.week).shopifyQL, "FROM sessions SHOW sessions, conversion_rate SINCE -6d UNTIL today COMPARE TO previous_period")
        XCTAssertEqual(ShopifyQuery.salesSeries(.today).shopifyQL, "FROM sales SHOW total_sales, orders, average_order_value TIMESERIES hour SINCE today UNTIL today COMPARE TO previous_period")
        XCTAssertEqual(ShopifyQuery.sessionsSeries(.month).shopifyQL, "FROM sessions SHOW sessions, conversion_rate TIMESERIES day SINCE -29d UNTIL today COMPARE TO previous_period")
        XCTAssertEqual(ShopifyQuery.products(.week).shopifyQL, "FROM sales SHOW total_sales GROUP BY product_title SINCE -6d UNTIL today ORDER BY total_sales DESC LIMIT 5")
    }

    // MARK: what comes back

    func testTheStoreSaysWhoItIs() {
        XCTAssertEqual(client(StubTransport.fixtures()).shop(), .success(ShopifyShop(name: "Demo Store", domain: domain, currency: "GBP", timezone: "Europe/London")))
    }

    func testATableIsReadByColumnNameWithMoneyKeptExact() throws {
        let table = try client(StubTransport.fixtures()).table(.salesTotals(.today)).get()
        XCTAssertEqual(table.kinds["total_sales"], "MONEY")
        XCTAssertEqual(table.kinds["orders"], "INTEGER")
        XCTAssertEqual(table.number("total_sales"), Decimal(string: "4210.4"))
        XCTAssertEqual(table.number("orders"), 37)
        XCTAssertEqual(table.number(ShopifyTable.before("total_sales")), Decimal(string: "7566.9"))
        let sessions = try client(StubTransport.fixtures()).table(.sessionsTotals(.today)).get()
        XCTAssertEqual(sessions.kinds["conversion_rate"], "PERCENT")
        // A rate is a fraction: 37 orders in 2,904 sessions is 1.27%, given as 0.0127.
        let rate = try XCTUnwrap(sessions.number("conversion_rate"))
        XCTAssertEqual(NSDecimalNumber(decimal: rate).doubleValue, 37.0 / 2904.0, accuracy: 1e-9)
    }

    func testANullCellAndAMissingColumnAreSimplyNotThere() throws {
        let table = try client(StubTransport.fixtures()).table(.salesSeries(.today)).get()
        XCTAssertEqual(table.rows.count, 24)
        // No orders in the hours still to come, so no average for them.
        XCTAssertNil(table.number("average_order_value", in: 23))
        XCTAssertEqual(table.number("total_sales", in: 23), 0)
        XCTAssertNil(table.number("no_such_column", in: 0))
        XCTAssertFalse(table.has("no_such_column"))
        XCTAssertNil(table.number("total_sales", in: 99))
    }

    func testAColumnShopifyAddsIsIgnoredAndANumberWhereAStringWasIsStillRead() throws {
        let body = #"{"data":{"shopifyqlQuery":{"tableData":{"columns":[{"name":"total_sales","dataType":"MONEY","displayName":"Total sales"},{"name":"something_new","dataType":"SHINY","displayName":"New"}],"rows":[{"total_sales":12.5,"something_new":{"a":1}}]},"parseErrors":[]}}}"#
        let table = try client(StubTransport { _ in ShopifyResponse(status: 200, body: Data(body.utf8)) }).table(.salesTotals(.today)).get()
        XCTAssertEqual(table.number("total_sales"), Decimal(string: "12.5"))
        XCTAssertNil(table.number("orders"))
        XCTAssertNil(table.text("something_new", in: 0))
    }

    // MARK: what can go wrong

    func testEachStatusIsAProblemInPlainWords() {
        let cases: [(Int, ShopifyProblem, Bool)] = [
            (401, .refusedToken, true), (403, .missingScope, true), (402, .frozen, true), (423, .frozen, true),
            (404, .noStore, true), (302, .noStore, true), (500, .shopifyFault(500), false), (503, .shopifyFault(503), false), (418, .unreadable, false),
        ]
        for (status, problem, owners) in cases {
            let found = client(StubTransport { _ in ShopifyResponse(status: status, body: Data()) }).table(.salesTotals(.today))
            XCTAssertEqual(found, .failure(problem), "\(status)")
            XCTAssertEqual(problem.owners, owners, "\(status)")
            XCTAssertFalse(problem.reason.isEmpty)
            XCTAssertLessThanOrEqual(problem.brief.count, 16, "too long for the smallest widget: \(problem.brief)")
        }
        XCTAssertEqual(ShopifyProblem.refusedToken.reason, "Shopify refused the token. Connect the store again from the menu.")
        XCTAssertTrue(ShopifyProblem.missingScope.reason.contains("read_reports"))
    }

    func testNoAnswerAtAllIsShopifyOutOfReach() {
        XCTAssertEqual(client(StubTransport { _ in nil }).shop(), .failure(.unreachable))
        XCTAssertFalse(ShopifyProblem.unreachable.owners)
    }

    func testAnAnswerThatIsNotWhatWasExpectedIsUnreadableAndNothingCrashes() {
        for body in ["", "not json", "[]", "{}", #"{"data":null}"#, #"{"data":{"shopifyqlQuery":null}}"#, #"{"data":{"shopifyqlQuery":{"tableData":{"columns":"x","rows":3}}}}"#] {
            let transport = StubTransport { _ in ShopifyResponse(status: 200, body: Data(body.utf8)) }
            XCTAssertEqual(client(transport).table(.salesTotals(.today)), .failure(.unreadable), body)
            XCTAssertEqual(client(transport).shop(), .failure(.unreadable), body)
        }
    }

    /// From the reference: a query Shopify cannot parse comes back with `parseErrors` filled.
    func testAQueryShopifyDoesNotUnderstandIsNotTheOwnersToMend() {
        let found = client(StubTransport { _ in self.ok("reference/parse-error") }).table(.salesTotals(.today))
        XCTAssertEqual(found, .failure(.unreadable))
        XCTAssertFalse(ShopifyProblem.unreadable.owners)
    }

    /// From the reference: a token without the scope gets 200 with ACCESS_DENIED.
    func testATokenThatMayNotReadReportsSaysWhichScopeItNeeds() {
        let found = client(StubTransport { _ in self.ok("reference/access-denied") }).table(.salesTotals(.today))
        XCTAssertEqual(found, .failure(.missingScope))
        XCTAssertEqual(ShopifyProblem.missingScope.reason, "The token may not read reports. It needs the read_reports scope.")
    }

    /// From the reference: a throttled ShopifyQL query gets 200, THROTTLED, and the time its
    /// window resets inside the error. Nothing more is sent until then.
    func testWhenShopifyAsksForAPauseNothingIsSentUntilItIsOver() throws {
        var moment = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-27T15:20:30Z"))
        let transport = StubTransport { _ in self.ok("reference/throttled") }
        let asking = client(transport, now: { moment })
        let reset = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-27T15:21:01Z"))
        XCTAssertEqual(asking.table(.salesTotals(.today)), .failure(.paused(until: reset)))
        XCTAssertEqual(asking.table(.sessionsTotals(.today)), .failure(.paused(until: reset)))
        XCTAssertEqual(asking.shop(), .failure(.paused(until: reset)))
        XCTAssertEqual(transport.requests.count, 1, "asked again during the pause")
        moment = reset.addingTimeInterval(1)
        transport.answer = { _ in self.ok("sales-totals-today") }
        XCTAssertNoThrow(try asking.table(.salesTotals(.today)).get())
        XCTAssertEqual(transport.requests.count, 2)
    }

    /// The budget every Admin API call shares gives no time, only how fast it refills.
    func testAPauseOnTheSharedBudgetIsWorkedOutFromHowFastItRefills() throws {
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let asking = client(StubTransport { _ in self.ok("reference/throttled-shared") }, now: { moment })
        // 620 wanted, 20 left, 200 back each second: three seconds, and one for luck.
        XCTAssertEqual(asking.table(.salesTotals(.today)), .failure(.paused(until: moment.addingTimeInterval(4))))
    }

    func testA429WaitsForAsLongAsItSaysOrAMinute() {
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let told = client(StubTransport { _ in ShopifyResponse(status: 429, headers: ["retry-after": "2.0"], body: Data()) }, now: { moment })
        XCTAssertEqual(told.shop(), .failure(.paused(until: moment.addingTimeInterval(2))))
        let untold = client(StubTransport { _ in ShopifyResponse(status: 429, body: Data()) }, now: { moment })
        XCTAssertEqual(untold.shop(), .failure(.paused(until: moment.addingTimeInterval(60))))
        XCTAssertEqual(untold.pausedUntil, moment.addingTimeInterval(60))
    }

    func testWithLittleOfTheBudgetLeftItWaitsForTheNextWindow() throws {
        var body = try XCTUnwrap(JSONSerialization.jsonObject(with: shopifyFixture("sales-totals-today")) as? [String: Any])
        body["extensions"] = ["shopifyqlCost": ["requestedQueryCost": 5, "maximumAvailable": 1000, "currentlyAvailable": 12, "windowResetAt": "2026-11-27T15:21:00+00:00"]]
        let data = try JSONSerialization.data(withJSONObject: body)
        let moment = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-27T15:20:30Z"))
        let transport = StubTransport { _ in ShopifyResponse(status: 200, body: data) }
        let asking = client(transport, now: { moment })
        XCTAssertNoThrow(try asking.table(.salesTotals(.today)).get(), "the answer that came is still used")
        XCTAssertEqual(asking.pausedUntil, ISO8601DateFormatter().date(from: "2026-11-27T15:21:00Z"))
        XCTAssertEqual(asking.table(.sessionsTotals(.today)), .failure(.paused(until: moment.addingTimeInterval(30))))
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(asking.spent, 5)
    }

    // MARK: a client ID and secret

    private func form(_ request: URLRequest) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in String(data: request.httpBody ?? Data(), encoding: .utf8)?.split(separator: "&") ?? [] {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? "" }
            if parts.count == 2 { fields[parts[0]] = parts[1] }
        }
        return fields
    }

    /// The request is as Shopify's page on the client credentials grant gives it; the answer is
    /// from the same page. Neither has been seen against a real app.
    func testAClientIDAndSecretAreExchangedForATokenWhichIsThenUsed() throws {
        let transport = StubTransport { request in
            request.url?.path == "/admin/oauth/access_token" ? self.ok("reference/token") : ShopifyFixtures(folder: shopifyFixtures).send(request)
        }
        let asking = client(transport, .clientCredentials(id: "made-up-id", secret: "made+up/secret"))
        XCTAssertNoThrow(try asking.shop().get())
        XCTAssertNoThrow(try asking.table(.salesTotals(.today)).get())
        XCTAssertEqual(transport.requests.count, 3, "one token, then the two questions")
        let grant = transport.requests[0]
        XCTAssertEqual(grant.url?.absoluteString, "https://demo-store.myshopify.com/admin/oauth/access_token")
        XCTAssertEqual(grant.httpMethod, "POST")
        XCTAssertEqual(grant.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(form(grant), ["grant_type": "client_credentials", "client_id": "made-up-id", "client_secret": "made+up/secret"])
        XCTAssertNil(grant.value(forHTTPHeaderField: "X-Shopify-Access-Token"))
        for request in transport.requests.dropFirst() {
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Shopify-Access-Token"), "made-up-token-for-tests")
            XCTAssertFalse(String(data: request.httpBody ?? Data(), encoding: .utf8)?.contains("secret") ?? true)
        }
    }

    func testTheTokenIsAskedForAgainBeforeItsDayIsUp() {
        var moment = Date(timeIntervalSince1970: 1_800_000_000)
        let transport = StubTransport { request in
            request.url?.path == "/admin/oauth/access_token" ? self.ok("reference/token") : ShopifyFixtures(folder: shopifyFixtures).send(request)
        }
        let asking = client(transport, .clientCredentials(id: "id", secret: "secret"), now: { moment })
        _ = asking.shop()
        moment += 86399 - 120
        _ = asking.shop()
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/admin/oauth/access_token" }.count, 1)
        moment += 90
        _ = asking.shop()
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/admin/oauth/access_token" }.count, 2)
    }

    func testATokenRefusedEarlyIsAskedForOnceMoreAndOnlyOnce() {
        var grants = 0
        let transport = StubTransport { request in
            if request.url?.path == "/admin/oauth/access_token" { grants += 1; return self.ok("reference/token") }
            return ShopifyResponse(status: 401, body: Data())
        }
        XCTAssertEqual(client(transport, .clientCredentials(id: "id", secret: "secret")).shop(), .failure(.refusedToken))
        XCTAssertEqual(grants, 2)
        XCTAssertEqual(transport.requests.count, 4)
        // A token the owner pasted has nothing to be asked for again with.
        let pasted = StubTransport { _ in ShopifyResponse(status: 401, body: Data()) }
        XCTAssertEqual(client(pasted).shop(), .failure(.refusedToken))
        XCTAssertEqual(pasted.requests.count, 1)
    }

    func testAnAppShopifyWillNotGiveATokenToSaysWhy() {
        let outside = StubTransport { _ in ShopifyResponse(status: 400, body: Data(#"{"error":"shop_not_permitted","error_description":"Oauth error shop_not_permitted: Client credentials cannot be performed on this shop."}"#.utf8)) }
        XCTAssertEqual(client(outside, .clientCredentials(id: "id", secret: "secret")).shop(), .failure(.notPermitted))
        XCTAssertTrue(ShopifyProblem.notPermitted.reason.contains("same Shopify organisation"))
        let wrong = StubTransport { _ in ShopifyResponse(status: 401, body: Data(#"{"error":"invalid_client"}"#.utf8)) }
        XCTAssertEqual(client(wrong, .clientCredentials(id: "id", secret: "secret")).shop(), .failure(.refusedApp))
        XCTAssertEqual(wrong.requests.count, 1, "the question is not asked without a token")
        let narrow = StubTransport { _ in ShopifyResponse(status: 200, body: Data(#"{"access_token":"t","scope":"read_products,read_orders","expires_in":86399}"#.utf8)) }
        XCTAssertEqual(client(narrow, .clientCredentials(id: "id", secret: "secret")).shop(), .failure(.missingScope))
    }

    // MARK: what is kept

    func testWhatIsKeptForAStoreReadsBackAsItWas() {
        for credential in [ShopifyCredential.accessToken("made-up"), .clientCredentials(id: "an-id", secret: "a-secret")] {
            XCTAssertEqual(ShopifyCredential(data: credential.data), credential)
        }
        XCTAssertNil(ShopifyCredential(data: Data(#"{"kind":"something-newer","token":"x"}"#.utf8)))
        XCTAssertNil(ShopifyCredential(data: Data(#"{"kind":"token","token":""}"#.utf8)))
        XCTAssertNil(ShopifyCredential(data: Data()))
        let memory = ShopifyMemorySecrets()
        XCTAssertNil(memory.credential(for: domain))
        memory.keep(.accessToken("a"), for: domain)
        memory.keep(.accessToken("b"), for: domain)
        XCTAssertEqual(memory.credential(for: domain), .accessToken("b"))
        memory.remove(for: domain)
        XCTAssertNil(memory.credential(for: domain))
    }

    func testCheckingAConnectionGivesTheStoresOwnNameAndTodaysSales() {
        let transport = StubTransport.fixtures()
        let found = ShopifyCheck.run(domain: domain, credential: .accessToken("made-up"), transport: transport)
        XCTAssertEqual(found, .success(ShopifyChecked(shop: ShopifyShop(name: "Demo Store", domain: domain, currency: "GBP", timezone: "Europe/London"), salesToday: Decimal(string: "4210.4"))))
        XCTAssertEqual(transport.requests.count, 2)
        let refused = ShopifyCheck.run(domain: domain, credential: .accessToken("wrong"), transport: StubTransport { _ in ShopifyResponse(status: 401, body: Data()) })
        XCTAssertEqual(refused, .failure(.refusedToken))
    }
}

final class ShopifyDomainTests: XCTestCase {
    func testWhatTheOwnerPastesComesDownToTheStoresAddress() {
        let good = [
            "demo-store", "Demo-Store", "  demo-store  ", "demo-store.myshopify.com", "https://demo-store.myshopify.com", "https://demo-store.myshopify.com/",
            "http://demo-store.myshopify.com/admin/products?selected=1", "demo-store.myshopify.com/admin", "https://admin.shopify.com/store/demo-store",
            "admin.shopify.com/store/demo-store/orders?x=1#top", "HTTPS://ADMIN.SHOPIFY.COM/store/demo-store/settings",
        ]
        for text in good { XCTAssertEqual(ShopifyDomain.reduce(text), "demo-store.myshopify.com", text) }
        XCTAssertEqual(ShopifyDomain.reduce("shop1"), "shop1.myshopify.com")
    }

    func testAnythingThatOnlyLooksLikeAStoreIsRefused() {
        let bad = [
            "", " ", "demo-store.myshopify.com.example.com", "demo-store.myshopify.com.example.com/admin", "example.com", "https://example.com/demo-store.myshopify.com",
            "https://example.com/?shop=demo-store.myshopify.com", "user@demo-store.myshopify.com", "https://demo-store.myshopify.com@example.com/", "demo-store.myshopify.com:8443",
            "a.b.myshopify.com", ".myshopify.com", "-demo.myshopify.com", "demo_store", "demo store", "admin.shopify.com", "admin.shopify.com/store", "admin.shopify.com/stores/demo-store",
            "admin.shopify.com/store/demo.store", "admin.shopify.com.example.com/store/demo-store", "demo-store/admin", "ftp://demo-store.myshopify.com", "démo-store",
            String(repeating: "a", count: 61),
        ]
        for text in bad { XCTAssertNil(ShopifyDomain.reduce(text), text) }
    }

    func testTheNameIsThePartBeforeTheSuffix() {
        XCTAssertEqual(ShopifyDomain.name(of: "demo-store.myshopify.com"), "demo-store")
    }
}
