import Foundation

/// What can stop a store's figures arriving, in the words the owner is shown.
public enum ShopifyProblem: Error, Equatable {
    /// 401: the token is wrong, or has been taken away.
    case refusedToken
    /// The client ID or secret was not accepted when a token was asked for.
    case refusedApp
    /// The app and the store are not in the same Shopify organisation.
    case notPermitted
    /// The token is good but may not read what was asked for.
    case missingScope
    /// 402 or 423: the store is frozen or locked.
    case frozen
    /// 404, or an address that only sends on elsewhere: no store here.
    case noStore
    /// Shopify asked for a pause, and until when.
    case paused(until: Date)
    /// No answer at all.
    case unreachable
    /// A fault at Shopify's end, with the status it gave.
    case shopifyFault(Int)
    /// Shopify answered, and the answer is not one this app understands.
    case unreadable
    /// Nothing is kept for this store to sign in with.
    case noSecret

    public var reason: String {
        switch self {
        case .refusedToken: return "Shopify refused the token. Connect the store again from the menu."
        case .refusedApp: return "Shopify refused the app's client ID or secret. Connect the store again from the menu."
        case .notPermitted: return "Shopify will not give this app a token for this store. Both must be in the same Shopify organisation."
        case .missingScope: return "The token may not read reports. It needs the \(ShopifyQuery.scope) scope."
        case .frozen: return "Shopify says the store is frozen."
        case .noStore: return "Shopify has no store at this address."
        case .paused: return "Shopify asked for a pause. The figures will carry on shortly."
        case .unreachable: return "Shopify cannot be reached."
        case .shopifyFault(let status): return "Shopify had a fault of its own (\(status))."
        case .unreadable: return "Shopify's answer could not be read."
        case .noSecret: return "Nothing is kept to sign in to this store with. Connect it again from the menu."
        }
    }

    /// The same in two or three words, for where a sentence will not fit.
    public var brief: String {
        switch self {
        case .refusedToken: return "Token refused"
        case .refusedApp: return "App refused"
        case .notPermitted: return "Not permitted"
        case .missingScope: return "Scope missing"
        case .frozen: return "Store frozen"
        case .noStore: return "No such store"
        case .paused: return "Paused"
        case .unreachable: return "Out of reach"
        case .shopifyFault: return "Shopify fault"
        case .unreadable: return "Not understood"
        case .noSecret: return "Not signed in"
        }
    }

    /// Whether it is the owner's to put right. The others pass, or are for this app to mend.
    public var owners: Bool {
        switch self {
        case .refusedToken, .refusedApp, .notPermitted, .missingScope, .frozen, .noStore, .noSecret: return true
        case .paused, .unreachable, .shopifyFault, .unreadable: return false
        }
    }

    /// One word for the log. Never anything from a request or an answer.
    public var word: String {
        switch self {
        case .refusedToken: return "refused-token"
        case .refusedApp: return "refused-app"
        case .notPermitted: return "not-permitted"
        case .missingScope: return "missing-scope"
        case .frozen: return "frozen"
        case .noStore: return "no-store"
        case .paused: return "paused"
        case .unreachable: return "unreachable"
        case .shopifyFault(let status): return "fault-\(status)"
        case .unreadable: return "unreadable"
        case .noSecret: return "no-secret"
        }
    }
}

/// What a store is signed in to with. Two kinds today; a third (signing in through an app of
/// Wingmirror's own) would be one more case here, one more branch where a token is fetched, and
/// one more `kind` where it is written down.
public enum ShopifyCredential: Equatable, Sendable {
    /// An Admin API access token the owner already has.
    case accessToken(String)
    /// The client ID and secret of an app made in Shopify's Dev Dashboard, which are exchanged
    /// for a token that lasts a day.
    case clientCredentials(id: String, secret: String)

    /// As it is kept in the Keychain.
    public var data: Data {
        let object: [String: String]
        switch self {
        case .accessToken(let token): object = ["kind": "token", "token": token]
        case .clientCredentials(let id, let secret): object = ["kind": "client", "id": id, "secret": secret]
        }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    public init?(data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return nil }
        switch object["kind"] {
        case "token":
            guard let token = object["token"], !token.isEmpty else { return nil }
            self = .accessToken(token)
        case "client":
            guard let id = object["id"], let secret = object["secret"], !id.isEmpty, !secret.isEmpty else { return nil }
            self = .clientCredentials(id: id, secret: secret)
        default:
            return nil
        }
    }
}

/// The store as it describes itself.
public struct ShopifyShop: Equatable, Sendable {
    public var name: String
    public var domain: String
    public var currency: String
    public var timezone: String

    public init(name: String, domain: String, currency: String, timezone: String) {
        self.name = name
        self.domain = domain
        self.currency = currency
        self.timezone = timezone
    }
}

/// A table as ShopifyQL returns it: the columns by name with the kind of each, and the rows.
/// A cell that was null, or that is missing, is simply not in its row.
public struct ShopifyTable: Equatable, Sendable {
    public var kinds: [String: String]
    public var rows: [[String: String]]

    public func has(_ column: String) -> Bool { kinds[column] != nil }

    /// A figure: money, a count or a rate. Nil when the column is not there, the cell was null,
    /// or it does not read as a number. Rates come as fractions (0.0127 is 1.27%).
    public func number(_ column: String, in row: Int = 0) -> Decimal? {
        guard rows.indices.contains(row), let text = rows[row][column] else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    public func text(_ column: String, in row: Int) -> String? {
        rows.indices.contains(row) ? rows[row][column] : nil
    }

    /// One column down every row.
    public func numbers(_ column: String) -> [Decimal?] {
        rows.indices.map { number(column, in: $0) }
    }

    /// The same column for the period before.
    public static func before(_ column: String) -> String { "comparison_\(column)__previous_period" }
}

/// Talks to one store. It can only ask the questions in `ShopifyQuery`, it waits when Shopify
/// says to, and what it gives back is either the answer or a `ShopifyProblem`: nothing here
/// throws, and nothing from a request or an answer is ever written to a log.
///
/// One instance is used from one queue. A request waits for its answer, so never the main one.
public final class ShopifyClient {
    public let domain: String
    private let credential: ShopifyCredential
    private let transport: ShopifyTransport
    private let now: () -> Date
    /// A token had from the client ID and secret, and when it stops being good.
    private var granted: (token: String, until: Date)?
    /// Shopify has asked for nothing to be sent before this.
    public private(set) var pausedUntil: Date?
    /// How many requests have been sent, tokens asked for included.
    public private(set) var sent = 0
    /// What the last answers said they cost against the ShopifyQL budget.
    public private(set) var spent = 0

    public init(domain: String, credential: ShopifyCredential, transport: ShopifyTransport, now: @escaping () -> Date = Date.init) {
        self.domain = domain
        self.credential = credential
        self.transport = transport
        self.now = now
    }

    // MARK: the questions

    public func shop() -> Result<ShopifyShop, ShopifyProblem> {
        ask(.shop).flatMap { reply in
            guard let shop = (reply["data"] as? [String: Any])?["shop"] as? [String: Any], let name = shop["name"] as? String else { return .failure(.unreadable) }
            return .success(ShopifyShop(name: name, domain: shop["myshopifyDomain"] as? String ?? domain,
                                        currency: shop["currencyCode"] as? String ?? "", timezone: shop["ianaTimezone"] as? String ?? ""))
        }
    }

    public func table(_ query: ShopifyQuery) -> Result<ShopifyTable, ShopifyProblem> {
        ask(query).flatMap { reply in
            guard let answer = (reply["data"] as? [String: Any])?["shopifyqlQuery"] as? [String: Any] else { return .failure(.unreadable) }
            // The query was not understood. They are fixed, so this is a fault of this app's
            // or a change at Shopify's end, and nothing the owner can mend.
            if let errors = answer["parseErrors"] as? [Any], !errors.isEmpty { return .failure(.unreadable) }
            guard let data = answer["tableData"] as? [String: Any], let columns = data["columns"] as? [[String: Any]], let rows = data["rows"] as? [Any] else { return .failure(.unreadable) }
            var kinds: [String: String] = [:]
            for column in columns { if let name = column["name"] as? String { kinds[name] = column["dataType"] as? String ?? "" } }
            // A cell is a string today. A number is taken too; anything else is as good as missing.
            let read = rows.compactMap { $0 as? [String: Any] }.map { row in
                row.compactMapValues { cell -> String? in
                    if let text = cell as? String { return text }
                    if let number = cell as? NSNumber, !(cell is Bool) { return number.stringValue }
                    return nil
                }
            }
            return .success(ShopifyTable(kinds: kinds, rows: read))
        }
    }

    // MARK: sending

    private func ask(_ query: ShopifyQuery) -> Result<[String: Any], ShopifyProblem> {
        let first = send(query)
        // A token had from a client ID and secret can be withdrawn before its day is up. It is
        // asked for once more, and only once.
        if case .failure(.refusedToken) = first, case .clientCredentials = credential, granted != nil {
            granted = nil
            return send(query)
        }
        return first
    }

    private func send(_ query: ShopifyQuery) -> Result<[String: Any], ShopifyProblem> {
        if let pausedUntil {
            if now() < pausedUntil { return .failure(.paused(until: pausedUntil)) }
            self.pausedUntil = nil
        }
        let document = query.document
        guard ShopifyQuery.permits(document), ShopifyDomain.reduce(domain) == domain,
              let url = URL(string: "https://\(domain)/admin/api/\(ShopifyQuery.apiVersion)/graphql.json") else { return .failure(.unreadable) }
        let token: String
        switch self.token() {
        case .success(let found): token = found
        case .failure(let problem): return .failure(problem)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-Shopify-Access-Token")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": document])
        sent += 1
        guard let response = transport.send(request) else { return .failure(.unreachable) }
        if let problem = problem(status: response.status, headers: response.headers) { return .failure(problem) }
        guard let reply = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] else { return .failure(.unreadable) }
        let extensions = reply["extensions"] as? [String: Any]

        if let errors = reply["errors"] as? [[String: Any]], !errors.isEmpty {
            let codes = errors.compactMap { ($0["extensions"] as? [String: Any])?["code"] as? String }
            if codes.contains("THROTTLED") {
                let until = Self.resume(errors: errors, extensions: extensions, now: now())
                pausedUntil = until
                return .failure(.paused(until: until))
            }
            if codes.contains("ACCESS_DENIED") { return .failure(.missingScope) }
            return .failure(.unreadable)
        }
        if let cost = extensions?["shopifyqlCost"] as? [String: Any] {
            spent += (cost["requestedQueryCost"] as? NSNumber)?.intValue ?? 0
            // With too little left in the window for another period's questions, wait for the next.
            if let left = (cost["currentlyAvailable"] as? NSNumber)?.intValue, left < Self.reserve,
               let reset = (cost["windowResetAt"] as? String).flatMap(Self.date), reset > now() {
                pausedUntil = reset
            }
        }
        return .success(reply)
    }

    /// The least of the ShopifyQL budget that must be left before more is asked: about what the
    /// five questions for one period cost.
    static let reserve = 40

    private func problem(status: Int, headers: [String: String]) -> ShopifyProblem? {
        switch status {
        case 200: return nil
        case 401: return .refusedToken
        case 403: return .missingScope
        case 402, 423: return .frozen
        case 404, 300..<400: return .noStore
        case 429:
            // Told how long to wait, in seconds; a minute where it does not say.
            let wait = headers["retry-after"].flatMap(Double.init) ?? 60
            let until = now().addingTimeInterval(max(1, min(wait, 3600)))
            pausedUntil = until
            return .paused(until: until)
        case 500..<600: return .shopifyFault(status)
        default: return .unreadable
        }
    }

    /// When a throttled request may be sent again. The ShopifyQL budget says when its window
    /// resets, inside the error. The shared budget gives no time, only how fast it refills, so
    /// the wait is worked out from that; failing both, a minute.
    static func resume(errors: [[String: Any]], extensions: [String: Any]?, now: Date) -> Date {
        for error in errors {
            if let cost = (error["extensions"] as? [String: Any])?["cost"] as? [String: Any],
               let reset = (cost["windowResetAt"] as? String).flatMap(date), reset > now {
                return min(reset.addingTimeInterval(1), now.addingTimeInterval(3600))
            }
        }
        if let cost = extensions?["cost"] as? [String: Any], let status = cost["throttleStatus"] as? [String: Any],
           let rate = (status["restoreRate"] as? NSNumber)?.doubleValue, rate > 0,
           let wanted = (cost["requestedQueryCost"] as? NSNumber)?.doubleValue, let left = (status["currentlyAvailable"] as? NSNumber)?.doubleValue {
            return now.addingTimeInterval(max(1, min((wanted - left) / rate + 1, 3600)))
        }
        return now.addingTimeInterval(60)
    }

    static func date(_ text: String) -> Date? { ISO8601DateFormatter().date(from: text) }

    // MARK: the token

    private func token() -> Result<String, ShopifyProblem> {
        switch credential {
        case .accessToken(let token):
            return .success(token)
        case .clientCredentials(let id, let secret):
            // Asked for again a minute before the old one runs out.
            if let granted, now() < granted.until.addingTimeInterval(-60) { return .success(granted.token) }
            return grant(id: id, secret: secret)
        }
    }

    /// The client credentials grant: the app's own ID and secret for a token, with no person in
    /// between. Shopify gives one only for a store in the same organisation as the app.
    private func grant(id: String, secret: String) -> Result<String, ShopifyProblem> {
        guard ShopifyDomain.reduce(domain) == domain, let url = URL(string: "https://\(domain)/admin/oauth/access_token") else { return .failure(.unreadable) }
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "client_credentials"), URLQueryItem(name: "client_id", value: id), URLQueryItem(name: "client_secret", value: secret)]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // A plus sign in a secret would otherwise be read as a space.
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        sent += 1
        guard let response = transport.send(request) else { return .failure(.unreachable) }
        let reply = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        guard response.status == 200 else {
            if String(data: response.body, encoding: .utf8)?.contains("shop_not_permitted") == true { return .failure(.notPermitted) }
            switch response.status {
            case 400, 401, 403: return .failure(.refusedApp)
            default: return .failure(problem(status: response.status, headers: response.headers) ?? .unreadable)
            }
        }
        guard let token = reply?["access_token"] as? String, !token.isEmpty else { return .failure(.unreadable) }
        // The token carries whatever the store granted the app. Without the one scope the
        // questions need, say so now and not at the first of them. (Shopify lists a scope to
        // write something without the one to read it, which it includes.)
        if let scopes = (reply?["scope"] as? String)?.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }),
           !scopes.contains(ShopifyQuery.scope), !scopes.contains("write_reports") {
            return .failure(.missingScope)
        }
        let lasts = (reply?["expires_in"] as? NSNumber)?.doubleValue ?? 86399
        granted = (token, now().addingTimeInterval(lasts))
        return .success(token)
    }
}
