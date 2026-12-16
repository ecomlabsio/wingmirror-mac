import XCTest
@testable import WingmirrorShopify

final class ShopifyFiguresTests: XCTestCase {
    /// Twenty past three in the afternoon in the made-up store, which keeps London time.
    private let now = ISO8601DateFormatter().date(from: "2026-11-27T15:20:00Z")!

    private func tables(_ period: ShopifyPeriod) throws -> ShopifyFigures.Tables {
        let client = ShopifyClient(domain: "demo-store.myshopify.com", credential: .accessToken("made-up"), transport: ShopifyFixtures(folder: shopifyFixtures))
        return ShopifyFigures.Tables(salesTotals: try client.table(.salesTotals(period)).get(), sessionsTotals: try client.table(.sessionsTotals(period)).get(),
                                     salesSeries: try client.table(.salesSeries(period)).get(), sessionsSeries: try client.table(.sessionsSeries(period)).get(),
                                     products: try client.table(.products(period)).get())
    }
    private func figures(_ period: ShopifyPeriod, timezone: String = "Europe/London", at moment: Date? = nil) throws -> [String: Any] {
        ShopifyFigures.period(period, tables: try tables(period), timezone: timezone, now: moment ?? now)
    }
    private func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private func pair(_ figures: [String: Any], _ key: String) -> (value: Double?, before: Double?) {
        let found = figures[key] as? [String: Any]
        return (number(found?["value"]), number(found?["before"]))
    }

    func testTodayIsSetAgainstYesterdayUpToTheSameTimeOfDay() throws {
        let today = try figures(.today)
        XCTAssertEqual(pair(today, "sales").value, 4210.4)
        // Shopify's own figure for the period before is the whole of yesterday, 7,566.90. What
        // is given is yesterday's first fifteen hours and a third of its sixteenth.
        let table = try XCTUnwrap(try tables(.today).salesSeries)
        let hours = table.numbers(ShopifyTable.before("total_sales")).map { NSDecimalNumber(decimal: $0 ?? 0).doubleValue }
        let fair = hours[..<15].reduce(0, +) + hours[15] / 3
        XCTAssertEqual(try XCTUnwrap(pair(today, "sales").before), fair, accuracy: 0.001)
        XCTAssertLessThan(fair, 7566.9)
        XCTAssertEqual(pair(today, "orders").value, 37)
        XCTAssertLessThan(try XCTUnwrap(pair(today, "orders").before), 66)
        XCTAssertEqual(pair(today, "sessions").value, 2904)
        XCTAssertLessThan(try XCTUnwrap(pair(today, "sessions").before), 5810)
        // A rate and an average are not sums, so those two are set against the whole of yesterday.
        XCTAssertEqual(try XCTUnwrap(pair(today, "conversion").value), 37.0 / 2904.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(pair(today, "conversion").before), 66.0 / 5810.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(pair(today, "average_order").value), 113.79, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(pair(today, "average_order").before), 114.65, accuracy: 0.005)
    }

    func testTodaysLineIsARunningTotalThatStopsAtNow() throws {
        let series = try XCTUnwrap(try figures(.today)["series"] as? [String: Any])
        XCTAssertEqual(series["kind"] as? String, "running")
        let values = try XCTUnwrap(series["values"] as? [Any]), before = try XCTUnwrap(series["before"] as? [Any])
        XCTAssertEqual(values.count, 25, "midnight, then the end of each of the day's hours")
        XCTAssertEqual(before.count, 25)
        XCTAssertEqual(number(values[0]), 0)
        // The ends of the fifteen hours gone by are there; nothing after them is.
        XCTAssertEqual(values.prefix(16).compactMap(number).count, 16)
        XCTAssertTrue(values.dropFirst(16).allSatisfy { $0 is NSNull })
        XCTAssertEqual(values.prefix(16).compactMap(number), values.prefix(16).compactMap(number).sorted(), "a running total only rises here")
        XCTAssertEqual(try XCTUnwrap(number(before[24])), 7566.9, accuracy: 0.001)
        let point = try XCTUnwrap(series["now"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(number(point["at"])), 15 + 20.0 / 60, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(number(point["value"])), 4210.4, accuracy: 0.001)
        let ticks = try XCTUnwrap(series["ticks"] as? [[String: Any]])
        XCTAssertEqual(ticks.compactMap { $0["label"] as? String }, ["00:00", "06:00", "12:00", "18:00", "24:00"])
        XCTAssertEqual(ticks.compactMap { $0["at"] as? Int }, [0, 6, 12, 18, 24])
    }

    /// The hour is the store's, not the Mac's and not UTC's: the same moment is a different
    /// hour of the day in a store on the other side of the world.
    func testTheHourIsReadFromTheStoresOwnClock() throws {
        func hour(_ timezone: String, _ moment: String) throws -> Double {
            let series = try XCTUnwrap(try figures(.today, timezone: timezone, at: ISO8601DateFormatter().date(from: moment))["series"] as? [String: Any])
            return try XCTUnwrap(number((series["now"] as? [String: Any])?["at"]))
        }
        XCTAssertEqual(try hour("Europe/London", "2026-11-27T15:20:00Z"), 15 + 1.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(try hour("America/Los_Angeles", "2026-11-27T15:20:00Z"), 7 + 1.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(try hour("Australia/Sydney", "2026-11-27T15:20:00Z"), 2 + 1.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(try hour("Asia/Kolkata", "2026-11-27T15:20:00Z"), 20 + 50.0 / 60, accuracy: 1e-6)
        // In summer London is an hour ahead of UTC.
        XCTAssertEqual(try hour("Europe/London", "2026-07-01T15:20:00Z"), 16 + 1.0 / 3, accuracy: 1e-6)
        // A timezone this Mac has never heard of is read as UTC and nothing crashes.
        XCTAssertEqual(try hour("Nowhere/At_All", "2026-11-27T23:59:00Z"), 23 + 59.0 / 60, accuracy: 1e-6)
    }

    func testADayWithAnHourMissingOrOneTooManyStillDraws() throws {
        var short = try tables(.today)
        short.salesSeries?.rows.removeLast()
        short.sessionsSeries?.rows.removeLast()
        let late = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-27T23:30:00Z"))
        let series = try XCTUnwrap(ShopifyFigures.period(.today, tables: short, timezone: "Europe/London", now: late)["series"] as? [String: Any])
        XCTAssertEqual((series["values"] as? [Any])?.count, 24)
        XCTAssertEqual(try XCTUnwrap(number((series["now"] as? [String: Any])?["at"])), 22.5, accuracy: 1e-6, "kept inside the hours there are")
    }

    func testTheSmallLinesStopAtThisHourToo() throws {
        let sparks = try XCTUnwrap(try figures(.today)["sparks"] as? [String: [Any]])
        XCTAssertEqual(Set(sparks.keys), ["orders", "sessions", "conversion", "average_order"])
        for (name, line) in sparks { XCTAssertEqual(line.count, 16, name) }
        XCTAssertEqual(sparks["orders"]?.compactMap(number).reduce(0, +), 37)
    }

    func testAWeekIsSevenDaysNamedAndAMonthThirtyWithAFewDated() throws {
        let week = try figures(.week)
        XCTAssertEqual(pair(week, "sales").value, 26480.15)
        let series = try XCTUnwrap(week["series"] as? [String: Any])
        XCTAssertEqual(series["kind"] as? String, "each")
        XCTAssertTrue(series["now"] is NSNull)
        XCTAssertEqual((series["values"] as? [Any])?.count, 7)
        XCTAssertEqual((series["before"] as? [Any])?.count, 7)
        XCTAssertEqual((series["ticks"] as? [[String: Any]])?.compactMap { $0["label"] as? String }, ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"])
        XCTAssertEqual(try XCTUnwrap(((series["values"] as? [Any])?.compactMap(number))?.reduce(0, +)), 26480.15, accuracy: 0.01)

        let month = try figures(.month)
        XCTAssertEqual(pair(month, "orders").value, 1062)
        let long = try XCTUnwrap(month["series"] as? [String: Any])
        XCTAssertEqual((long["values"] as? [Any])?.count, 30)
        let ticks = try XCTUnwrap(long["ticks"] as? [[String: Any]])
        XCTAssertEqual(ticks.compactMap { $0["label"] as? String }, ["29 Oct", "5 Nov", "12 Nov", "19 Nov", "27 Nov"])
        XCTAssertEqual(ticks.compactMap { $0["at"] as? Int }, [0, 7, 14, 21, 29])
        // Two days of the thirty before had no orders: their rate is null, and stays null.
        let rates = try XCTUnwrap((month["sparks"] as? [String: [Any]])?["conversion"])
        XCTAssertEqual(rates.count, 30)
        XCTAssertEqual(rates.compactMap(number).count, 30)
    }

    func testTheTopThreeProductsLeaveOutSalesWithNoProduct() throws {
        let products = try XCTUnwrap(try figures(.today)["products"] as? [[String: Any]])
        XCTAssertEqual(products.compactMap { $0["title"] as? String }, ["Trail jacket, slate", "Canvas daypack", "Merino base layer"])
        XCTAssertEqual(products.compactMap { number($0["sales"]) }, [1180, 745.5, 512.25])
    }

    func testWhatShopifyDidNotSendIsNullAndNothingCrashes() throws {
        // Nothing at all.
        let empty = ShopifyFigures.period(.today, tables: ShopifyFigures.Tables(), timezone: "Europe/London", now: now)
        for key in ["sales", "orders", "sessions", "conversion", "average_order"] {
            XCTAssertNil(pair(empty, key).value, key)
            XCTAssertNil(pair(empty, key).before, key)
        }
        XCTAssertEqual((empty["products"] as? [Any])?.count, 0)
        XCTAssertEqual(((empty["series"] as? [String: Any])?["values"] as? [Any])?.count, 0)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: empty))

        // Sessions lag: the sales are in and the sessions are not.
        var lagging = try tables(.week)
        lagging.sessionsTotals = ShopifyTable(kinds: ["sessions": "INTEGER"], rows: [[:]])
        lagging.sessionsSeries = nil
        let week = ShopifyFigures.period(.week, tables: lagging, timezone: "Europe/London", now: now)
        XCTAssertEqual(pair(week, "sales").value, 26480.15)
        XCTAssertNil(pair(week, "sessions").value)
        XCTAssertNil(pair(week, "conversion").value)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: week))

        // A column gone from the series: the totals still stand, the chart is simply empty.
        var bare = try tables(.today)
        bare.salesSeries = ShopifyTable(kinds: ["hour": "HOUR_TIMESTAMP"], rows: Array(repeating: [:], count: 24))
        let today = ShopifyFigures.period(.today, tables: bare, timezone: "Europe/London", now: now)
        XCTAssertEqual(pair(today, "sales").value, 4210.4)
        XCTAssertEqual(pair(today, "sales").before, 7566.9, "with no hours to count, Shopify's own figure for yesterday is kept")
        XCTAssertEqual(((today["series"] as? [String: Any])?["values"] as? [Any])?.count, 0)
    }

    func testEveryPeriodGoesOutAsJSONWithMoneyUnrounded() throws {
        for period in ShopifyPeriod.allCases {
            let data = try JSONSerialization.data(withJSONObject: try figures(period), options: [.sortedKeys])
            let text = try XCTUnwrap(String(data: data, encoding: .utf8))
            XCTAssertFalse(text.contains("e-"), "a figure went out in a form the page would have to guess at")
            XCTAssertTrue(text.contains(period == .today ? "\"value\":4210.4" : period == .week ? "\"value\":26480.15" : "\"value\":118930.6"), text.prefix(200).description)
        }
    }

    func testADaysNameNeedsNoTimezone() {
        XCTAssertEqual(ShopifyFigures.dayLabel("2026-11-27", weekday: true), "Fri")
        XCTAssertEqual(ShopifyFigures.dayLabel("2026-11-27", weekday: false), "27 Nov")
        XCTAssertEqual(ShopifyFigures.dayLabel("2026-01-01T00:00:00Z", weekday: false), "1 Jan")
        XCTAssertNil(ShopifyFigures.dayLabel("yesterday", weekday: true))
    }
}

final class ShopifyProviderTests: XCTestCase {
    private let store = ShopifyProvider.Store(domain: "demo-store.myshopify.com", name: "demo-store")

    private final class Bench {
        var moment = Date(timeIntervalSince1970: 1_800_000_000)
        var wanted = true
        var stores: [ShopifyProvider.Store]
        var published: [[String: Any]?] = []
        var notes: [String] = []
        let transport: StubTransport
        let secrets = ShopifyMemorySecrets()
        lazy var provider = ShopifyProvider(stores: { [unowned self] in self.stores }, secrets: secrets, transport: transport,
                                            wanted: { [unowned self] in self.wanted }, publish: { [unowned self] in self.published.append($0) },
                                            now: { [unowned self] in self.moment }, clock: { ISO8601DateFormatter().date(from: "2026-11-27T15:20:00Z")! },
                                            note: { [unowned self] in self.notes.append($0) })

        init(_ stores: [ShopifyProvider.Store], transport: StubTransport = .fixtures()) {
            self.stores = stores
            self.transport = transport
            for store in stores { secrets.keep(.accessToken("made-up"), for: store.domain) }
        }

        var last: [String: Any]? { published.last ?? nil }
        var first: [String: Any]? { (last?["stores"] as? [[String: Any]])?.first }
    }

    func testNothingIsAskedWhileNoWidgetShowsTheFigures() {
        let bench = Bench([store])
        bench.wanted = false
        bench.provider.tick()
        bench.provider.tick()
        XCTAssertTrue(bench.transport.requests.isEmpty)
        XCTAssertTrue(bench.published.isEmpty)
    }

    func testWithNoStoreConnectedTheTopicSaysSoAndNothingIsAsked() {
        let bench = Bench([])
        bench.provider.tick()
        XCTAssertEqual((bench.last?["stores"] as? [Any])?.count, 0)
        XCTAssertTrue(bench.transport.requests.isEmpty)
    }

    func testTheFirstLookAsksForEverythingAndPublishesTheStoreBeforeItsFigures() throws {
        let bench = Bench([store])
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, 16, "who the store is, and five questions for each of three periods")
        XCTAssertEqual(Set(bench.transport.documents), Set(ShopifyQuery.all.map(\.document)))
        // First as connecting: the name the owner gave, no figures, no problem.
        let before = try XCTUnwrap((bench.published.first??["stores"] as? [[String: Any]])?.first)
        XCTAssertEqual(before["name"] as? String, "demo-store")
        XCTAssertTrue(before["fetched_at"] is NSNull)
        XCTAssertTrue((before["periods"] as? [String: Any])?["today"] is NSNull)
        XCTAssertTrue(before["problem"] is NSNull)
        // Then with everything.
        let after = try XCTUnwrap(bench.first)
        XCTAssertEqual(after["domain"] as? String, "demo-store.myshopify.com")
        XCTAssertEqual(after["name"] as? String, "Demo Store")
        XCTAssertEqual(after["currency"] as? String, "GBP")
        XCTAssertEqual(after["timezone"] as? String, "Europe/London")
        XCTAssertEqual(after["fetched_at"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertTrue(after["problem"] is NSNull)
        let periods = try XCTUnwrap(after["periods"] as? [String: [String: Any]])
        XCTAssertEqual(Set(periods.keys), ["today", "week", "month"])
        XCTAssertEqual(Set(periods["today"]?.keys.map { $0 } ?? []), ["sales", "orders", "sessions", "conversion", "average_order", "series", "sparks", "products"])
        XCTAssertEqual(bench.provider.problems(), ["demo-store.myshopify.com": nil])
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: try XCTUnwrap(bench.last)))
    }

    func testNothingButFiguresAndTheStoresNameIsPublished() throws {
        let bench = Bench([store])
        bench.provider.tick()
        let text = try XCTUnwrap(String(data: try JSONSerialization.data(withJSONObject: try XCTUnwrap(bench.last)), encoding: .utf8))
        XCTAssertFalse(text.contains("made-up"), "the token went out with the topic")
        for word in ["token", "secret", "customer", "email", "address"] { XCTAssertFalse(text.lowercased().contains(word), word) }
    }

    func testTodayIsAskedForEachMinuteAndTheLongerPeriodsEveryFive() {
        let bench = Bench([store])
        bench.provider.tick()
        // Looked at every five seconds for ten minutes.
        for _ in 0..<120 {
            bench.moment += 5
            bench.provider.tick()
        }
        // The first sixteen; then today ten more times at five each, and the longer two twice
        // more at ten. Seventy requests in any ten minutes once it is running.
        XCTAssertEqual(bench.transport.requests.count, 16 + 10 * 5 + 2 * 10)
        XCTAssertEqual(bench.provider.requests, 86)
        let shop = bench.transport.documents.filter { $0 == ShopifyQuery.shop.document }
        XCTAssertEqual(shop.count, 1, "who the store is does not change by the minute")
    }

    func testAFailureKeepsTheLastFiguresSaysWhyAndWaitsLongerEachTime() throws {
        let bench = Bench([store])
        bench.provider.tick()
        let good = bench.transport.requests.count
        bench.transport.answer = { _ in nil }
        var asked: [TimeInterval] = []
        let start = bench.moment
        for _ in 0..<240 {
            bench.moment += 5
            let before = bench.transport.requests.count
            bench.provider.tick()
            if bench.transport.requests.count > before { asked.append(bench.moment.timeIntervalSince(start)) }
        }
        // Due after a minute; then half a minute, one, two, four, five and five more.
        XCTAssertEqual(asked, [60, 90, 150, 270, 510, 810, 1110])
        XCTAssertEqual(bench.transport.requests.count - good, 7, "one request each time, not the whole set")
        let stood = try XCTUnwrap(bench.first)
        XCTAssertEqual((stood["problem"] as? [String: Any])?["reason"] as? String, "Shopify cannot be reached.")
        XCTAssertEqual((stood["problem"] as? [String: Any])?["short"] as? String, "Out of reach")
        XCTAssertEqual((stood["problem"] as? [String: Any])?["owner"] as? Bool, false)
        XCTAssertEqual(stood["fetched_at"] as? String, "2027-01-15T08:00:00Z", "the figures are as old as they were")
        XCTAssertFalse((stood["periods"] as? [String: Any])?["today"] is NSNull)
        XCTAssertEqual(bench.notes.first, "shopify: unreachable, try 1")

        // And when it answers again the problem goes.
        bench.transport.answer = { ShopifyFixtures(folder: shopifyFixtures).send($0) }
        bench.moment += 300
        bench.provider.tick()
        XCTAssertTrue(try XCTUnwrap(bench.first)["problem"] is NSNull)
        XCTAssertEqual(bench.provider.problems(), ["demo-store.myshopify.com": nil])
    }

    func testAProblemOnlyTheOwnerCanMendIsTriedEveryFifteenMinutesOrWhenAsked() throws {
        let bench = Bench([store], transport: StubTransport { _ in ShopifyResponse(status: 401, body: Data()) })
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, 1)
        XCTAssertEqual((try XCTUnwrap(bench.first)["problem"] as? [String: Any])?["owner"] as? Bool, true)
        XCTAssertEqual(bench.provider.problems(), ["demo-store.myshopify.com": .refusedToken])
        for _ in 0..<179 { bench.moment += 5; bench.provider.tick() }
        XCTAssertEqual(bench.transport.requests.count, 1)
        bench.moment += 5
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, 2)
        // Check Now does not wait.
        bench.provider.checkNow()
        XCTAssertEqual(bench.provider.requests, 3)
    }

    func testAPauseShopifyAskedForIsKeptToEvenWhenAskedToCheckNow() throws {
        let bench = Bench([store], transport: StubTransport { request in
            ShopifyResponse(status: 429, headers: ["retry-after": "120"], body: Data())
        })
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, 1)
        bench.provider.checkNow()
        _ = bench.provider.requests
        bench.moment += 60
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, 1, "asked again inside the pause")
        bench.moment += 61
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, 2)
    }

    func testAStoreWithNothingKeptToSignInWithSaysSoAndAsksNothing() throws {
        let bench = Bench([store])
        bench.secrets.remove(for: store.domain)
        bench.provider.tick()
        bench.provider.tick()
        XCTAssertTrue(bench.transport.requests.isEmpty)
        XCTAssertEqual((try XCTUnwrap(bench.first)["problem"] as? [String: Any])?["reason"] as? String, ShopifyProblem.noSecret.reason)
        XCTAssertEqual(bench.provider.problems(), ["demo-store.myshopify.com": .noSecret])
    }

    func testSeveralStoresEachHaveTheirOwnFiguresAndADisconnectedOneGoes() throws {
        let second = ShopifyProvider.Store(domain: "second-store.myshopify.com", name: "second-store")
        let bench = Bench([store, second])
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, 32)
        XCTAssertEqual(Set(bench.transport.requests.compactMap { $0.url?.host }), ["demo-store.myshopify.com", "second-store.myshopify.com"])
        XCTAssertEqual((bench.last?["stores"] as? [[String: Any]])?.compactMap { $0["domain"] as? String }, [store.domain, second.domain])
        bench.stores = [second]
        bench.provider.forget(store.domain)
        _ = bench.provider.requests
        XCTAssertEqual((bench.last?["stores"] as? [[String: Any]])?.compactMap { $0["domain"] as? String }, [second.domain])
        XCTAssertEqual(Array(bench.provider.problems().keys), [second.domain])
    }

    func testDisconnectDuringTokenExchangePreventsEvenTheFirstQuery() {
        let bench = Bench([store])
        let domain = store.domain
        bench.secrets.keep(.clientCredentials(id: "demo", secret: "sample"), for: domain)
        bench.transport.answer = { [unowned bench] request in
            XCTAssertEqual(request.url?.path, "/admin/oauth/access_token")
            bench.stores = []
            bench.secrets.remove(for: domain)
            bench.provider.forget(domain)
            return ShopifyResponse(status: 200, body: shopifyFixture("reference/token"))
        }
        bench.provider.tick()
        _ = bench.provider.requests
        XCTAssertEqual(bench.transport.requests.count, 1)
        XCTAssertEqual(bench.published.count, 2, "initial state and removal only")
        XCTAssertEqual((bench.last?["stores"] as? [Any])?.count, 0)
        XCTAssertTrue(bench.provider.problems().isEmpty)
        XCTAssertTrue(bench.notes.isEmpty, "the cancelled refresh should not be reported as a network failure")
    }

    func testReplacingACredentialMidRefreshDropsTheOldReplyAndRestartsWithTheNewToken() {
        let bench = Bench([store])
        let domain = store.domain
        let fixtures = ShopifyFixtures(folder: shopifyFixtures)
        bench.transport.answer = { [unowned bench] request in
            if bench.transport.requests.count == 2 {
                bench.secrets.keep(.accessToken("replacement"), for: domain)
                bench.provider.forget(domain)
            }
            return fixtures.send(request)
        }
        bench.provider.tick()
        _ = bench.provider.requests
        let tokens = bench.transport.requests.compactMap { $0.value(forHTTPHeaderField: "X-Shopify-Access-Token") }
        XCTAssertEqual(tokens, ["made-up", "made-up"] + Array(repeating: "replacement", count: 16))
        XCTAssertEqual(bench.published.count, 3, "initial, reconnecting and refreshed without the old reply")
        XCTAssertNotNil(bench.first?["fetched_at"] as? String)
    }

    func testWhenTheWidgetIsTakenOffThePageTheTopicIsWithdrawnAndTheAskingStops() {
        let bench = Bench([store])
        bench.provider.tick()
        let asked = bench.transport.requests.count
        bench.wanted = false
        bench.moment += 600
        bench.provider.tick()
        bench.provider.tick()
        XCTAssertEqual(bench.transport.requests.count, asked)
        XCTAssertNil(bench.published.last ?? nil)
        XCTAssertEqual(bench.published.filter { $0 == nil }.count, 1, "withdrawn once, not at every look")
    }

    func testWhenAskedToItNotesWhatEachRefreshHasCostAndNothingElse() {
        let bench = Bench([store])
        bench.provider.tick()
        XCTAssertTrue(bench.notes.isEmpty, "a refresh that went well is not noted unless asked for")
        var notes: [String] = []
        let counting = ShopifyProvider(stores: { [self] in [store] }, secrets: bench.secrets, transport: StubTransport.fixtures(), wanted: { true }, publish: { _ in },
                                       counting: true, note: { notes.append($0) })
        counting.tick()
        XCTAssertEqual(notes, ["shopify: refreshed today week month, 16 requests and 75 points so far"])
        XCTAssertFalse(notes[0].contains("demo"), "the store is not named in the log")
    }

    func testTheWaitsAfterAFailure() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ShopifyProvider.retry(after: .unreachable, failures: 1, now: now), now + 30)
        XCTAssertEqual(ShopifyProvider.retry(after: .shopifyFault(502), failures: 3, now: now), now + 120)
        XCTAssertEqual(ShopifyProvider.retry(after: .unreachable, failures: 20, now: now), now + 300)
        XCTAssertEqual(ShopifyProvider.retry(after: .refusedToken, failures: 1, now: now), now + 900)
        XCTAssertEqual(ShopifyProvider.retry(after: .paused(until: now + 42), failures: 5, now: now), now + 42)
    }
}
