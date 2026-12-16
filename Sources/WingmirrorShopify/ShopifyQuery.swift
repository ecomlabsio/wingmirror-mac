import Foundation

/// The address of a store, always in the one form `<name>.myshopify.com`.
public enum ShopifyDomain {
    public static let suffix = ".myshopify.com"

    /// Brings what the owner typed or pasted down to the store's own address: a bare name, the
    /// full address, a link to the store, or a link into its admin at admin.shopify.com. Nil
    /// for anything that is not plainly one of those, so that a token can never be sent to an
    /// address that only looks like a store's.
    public static func reduce(_ text: String) -> String? {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where rest.hasPrefix(scheme) { rest.removeFirst(scheme.count) }
        // Whatever follows the host: a path, a query or a fragment.
        let end = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
        let host = String(rest[..<end])
        let path = rest[end...].prefix { $0 != "?" && $0 != "#" }.split(separator: "/").map(String.init)
        // A host with a name and password, or a port, is nothing the owner would paste.
        guard !host.isEmpty, !host.contains("@"), !host.contains(":") else { return nil }
        let name: String
        if host == "admin.shopify.com" {
            guard path.count >= 2, path[0] == "store" else { return nil }
            name = path[1]
        } else if host.hasSuffix(suffix) {
            name = String(host.dropLast(suffix.count))
        } else if !host.contains("."), end == rest.endIndex {
            name = host
        } else {
            return nil
        }
        guard isName(name) else { return nil }
        return name + suffix
    }

    /// A store's name is letters, digits and hyphens, and starts with a letter or digit.
    static func isName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= 60 else { return false }
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        return plain.contains(first) && name.unicodeScalars.allSatisfy { plain.contains($0) || $0 == "-" }
    }

    /// The part before `.myshopify.com`, for showing beside it.
    public static func name(of domain: String) -> String {
        domain.hasSuffix(suffix) ? String(domain.dropLast(suffix.count)) : domain
    }
}

/// The three spans of time the widget shows. Each is compared with the span of the same length
/// just before it.
public enum ShopifyPeriod: String, CaseIterable, Sendable {
    case today, week, month

    /// The span in ShopifyQL. `week` is the last seven days and `month` the last thirty, each
    /// counting today, in the store's own days.
    var range: String {
        switch self {
        case .today: return "SINCE today UNTIL today"
        case .week: return "SINCE -6d UNTIL today"
        case .month: return "SINCE -29d UNTIL today"
        }
    }

    /// What the span is cut into for the chart.
    var step: String { self == .today ? "hour" : "day" }
}

/// Every question this app can put to Shopify. There is no other way to make a request: the
/// client takes one of these and nothing else, so it cannot be handed a mutation, or a query
/// for anything but the store's name and its totals.
public enum ShopifyQuery: Hashable, Sendable {
    case shop
    case salesTotals(ShopifyPeriod)
    case sessionsTotals(ShopifyPeriod)
    case salesSeries(ShopifyPeriod)
    case sessionsSeries(ShopifyPeriod)
    case products(ShopifyPeriod)

    public static let apiVersion = "2026-10"
    /// The one scope the queries need.
    public static let scope = "read_reports"

    /// The five questions asked for a period, in the order they are asked.
    public static func figures(_ period: ShopifyPeriod) -> [ShopifyQuery] {
        [.salesTotals(period), .sessionsTotals(period), .salesSeries(period), .sessionsSeries(period), .products(period)]
    }

    public static let all: [ShopifyQuery] = [.shop] + ShopifyPeriod.allCases.flatMap(figures)

    /// A short name for the question, which is also the name of its fixture file.
    public var name: String {
        switch self {
        case .shop: return "shop"
        case .salesTotals(let period): return "sales-totals-\(period.rawValue)"
        case .sessionsTotals(let period): return "sessions-totals-\(period.rawValue)"
        case .salesSeries(let period): return "sales-series-\(period.rawValue)"
        case .sessionsSeries(let period): return "sessions-series-\(period.rawValue)"
        case .products(let period): return "products-\(period.rawValue)"
        }
    }

    /// The ShopifyQL, for every question but the one about the store itself.
    var shopifyQL: String? {
        switch self {
        case .shop:
            return nil
        case .salesTotals(let period):
            return "FROM sales SHOW total_sales, orders, average_order_value \(period.range) COMPARE TO previous_period"
        case .sessionsTotals(let period):
            return "FROM sessions SHOW sessions, conversion_rate \(period.range) COMPARE TO previous_period"
        case .salesSeries(let period):
            return "FROM sales SHOW total_sales, orders, average_order_value TIMESERIES \(period.step) \(period.range) COMPARE TO previous_period"
        case .sessionsSeries(let period):
            return "FROM sessions SHOW sessions, conversion_rate TIMESERIES \(period.step) \(period.range) COMPARE TO previous_period"
        case .products(let period):
            // Five are asked for and three shown: a sale with no product to its name (postage
            // charged by itself, say) comes back as a row with no title, and is left out.
            return "FROM sales SHOW total_sales GROUP BY product_title \(period.range) ORDER BY total_sales DESC LIMIT 5"
        }
    }

    /// The GraphQL document that is sent.
    public var document: String {
        guard let shopifyQL else { return "{ shop { name myshopifyDomain currencyCode ianaTimezone } }" }
        return "{ shopifyqlQuery(query: \"\(shopifyQL)\") { tableData { columns { name dataType displayName } rows } parseErrors } }"
    }

    /// Whether a document is one of the fixed set. The client asks this of everything it is
    /// about to send, so a document from anywhere else is refused before it leaves.
    public static func permits(_ document: String) -> Bool {
        all.contains { $0.document == document }
    }
}
