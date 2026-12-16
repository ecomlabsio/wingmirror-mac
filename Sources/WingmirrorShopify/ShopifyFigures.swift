import Foundation

/// Makes what the `shopify` topic carries for one period out of the five tables asked for it.
///
/// Everything is read by column name. A column Shopify has added is ignored; one that is
/// missing, and a cell that is null, leave that figure as null, which the widget shows as not
/// in yet. Nothing here can fail.
public enum ShopifyFigures {
    /// The tables for one period, each nil if it could not be had.
    public struct Tables {
        public var salesTotals: ShopifyTable?
        public var sessionsTotals: ShopifyTable?
        public var salesSeries: ShopifyTable?
        public var sessionsSeries: ShopifyTable?
        public var products: ShopifyTable?

        public init(salesTotals: ShopifyTable? = nil, sessionsTotals: ShopifyTable? = nil, salesSeries: ShopifyTable? = nil, sessionsSeries: ShopifyTable? = nil, products: ShopifyTable? = nil) {
            self.salesTotals = salesTotals
            self.sessionsTotals = sessionsTotals
            self.salesSeries = salesSeries
            self.sessionsSeries = sessionsSeries
            self.products = products
        }
    }

    /// The store's own clock. Days and hours are the store's, whatever the Mac is set to.
    public static func calendar(timezone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezone) ?? TimeZone(identifier: "UTC")!
        return calendar
    }

    public static func period(_ period: ShopifyPeriod, tables: Tables, timezone: String, now: Date) -> [String: Any] {
        let before = ShopifyTable.before
        func pair(_ table: ShopifyTable?, _ column: String) -> (value: Decimal?, before: Decimal?) {
            (table?.number(column), table?.number(before(column)))
        }
        var sales = pair(tables.salesTotals, "total_sales")
        var orders = pair(tables.salesTotals, "orders")
        let average = pair(tables.salesTotals, "average_order_value")
        var sessions = pair(tables.sessionsTotals, "sessions")
        let conversion = pair(tables.sessionsTotals, "conversion_rate")

        let rows = tables.salesSeries?.rows.count ?? 0
        var series: [String: Any] = ["values": [Any](), "before": [Any](), "now": NSNull(), "ticks": [Any]()]
        var sparks: [String: [Decimal?]] = [
            "orders": tables.salesSeries?.numbers("orders") ?? [],
            "average_order": tables.salesSeries?.numbers("average_order_value") ?? [],
            "sessions": tables.sessionsSeries?.numbers("sessions") ?? [],
            "conversion": tables.sessionsSeries?.numbers("conversion_rate") ?? [],
        ]

        if period == .today {
            // The rows are the hours of the store's day, in order. How far into it the store
            // is comes from the clock in the store's own timezone, never from the rows: the
            // hours still to come are there too, as noughts.
            let parts = calendar(timezone: timezone).dateComponents([.hour, .minute], from: now)
            let hour = max(0, min(parts.hour ?? 0, max(rows - 1, 0)))
            let part = Decimal(parts.minute ?? 0) / 60
            // Yesterday's whole day is what Shopify compares today with. What reads fairly is
            // yesterday up to this time of day: the hours gone by, and this hour's share of
            // the hour it was yesterday.
            func byNow(_ table: ShopifyTable?, _ column: String) -> Decimal? {
                guard let table, table.has(before(column)), table.rows.count > hour else { return nil }
                let hours = table.numbers(before(column))
                return hours[..<hour].reduce(Decimal(0)) { $0 + ($1 ?? 0) } + (hours[hour] ?? 0) * part
            }
            if let fair = byNow(tables.salesSeries, "total_sales") { sales.before = fair }
            if let fair = byNow(tables.salesSeries, "orders") { orders.before = fair }
            if let fair = byNow(tables.sessionsSeries, "sessions") { sessions.before = fair }

            if let table = tables.salesSeries, table.has("total_sales"), rows > 0 {
                // A running total: nought at midnight, then the total at the end of each hour
                // gone by, then where it stands now. Yesterday's runs the whole day.
                func running(_ column: String, through last: Int) -> [Decimal] {
                    var total = Decimal(0), points = [Decimal(0)]
                    for value in table.numbers(column)[...last] { total += value ?? 0; points.append(total) }
                    return points
                }
                let today = running("total_sales", through: hour)
                var values: [Any] = today.dropLast().map { $0 as NSDecimalNumber }
                values += [Any](repeating: NSNull(), count: rows + 1 - values.count)
                series["values"] = values
                series["before"] = table.has(before("total_sales")) ? running(before("total_sales"), through: rows - 1).map { $0 as NSDecimalNumber } : []
                series["now"] = ["at": (Decimal(hour) + part) as NSDecimalNumber, "value": (today.last ?? 0) as NSDecimalNumber]
                series["ticks"] = stride(from: 0, through: rows, by: 6).map { ["at": $0, "label": String(format: "%02d:00", $0 == rows ? 24 : $0)] as [String: Any] }
            }
            // The small lines stop at this hour as well.
            sparks = sparks.mapValues { Array($0.prefix(hour + 1)) }
        } else if let table = tables.salesSeries, table.has("total_sales"), rows > 0 {
            series["values"] = json(table.numbers("total_sales"))
            series["before"] = table.has(before("total_sales")) ? json(table.numbers(before("total_sales"))) : []
            let days = (0..<rows).map { table.text("day", in: $0) }
            let marked = period == .week ? Array(0..<rows) : Array(Set(stride(from: 0, to: rows - 3, by: 7)).union([rows - 1])).sorted()
            series["ticks"] = marked.compactMap { index -> [String: Any]? in
                guard let label = days[index].flatMap({ dayLabel($0, weekday: period == .week) }) else { return nil }
                return ["at": index, "label": label]
            }
        }
        series["kind"] = period == .today ? "running" : "each"

        // Sales with no product to their name are left out, and three are kept.
        var products: [[String: Any]] = []
        if let table = tables.products {
            for row in table.rows.indices where products.count < 3 {
                guard let title = table.text("product_title", in: row), !title.isEmpty, let amount = table.number("total_sales", in: row) else { continue }
                products.append(["title": title, "sales": amount as NSDecimalNumber])
            }
        }

        func figure(_ pair: (value: Decimal?, before: Decimal?)) -> [String: Any] {
            ["value": pair.value.map { $0 as NSDecimalNumber } ?? NSNull(), "before": pair.before.map { $0 as NSDecimalNumber } ?? NSNull()]
        }
        return [
            "sales": figure(sales), "orders": figure(orders), "sessions": figure(sessions),
            "conversion": figure(conversion), "average_order": figure(average),
            "series": series, "sparks": sparks.mapValues(json), "products": products,
        ]
    }

    private static func json(_ numbers: [Decimal?]) -> [Any] {
        numbers.map { $0.map { $0 as NSDecimalNumber } ?? NSNull() }
    }

    /// `2026-11-27` as `Fri` or as `27 Nov`. A day's name does not depend on any timezone.
    static func dayLabel(_ day: String, weekday: Bool) -> String? {
        let parts = day.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        if weekday { return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][calendar.component(.weekday, from: date) - 1] }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return "\(parts[2]) \(months[max(1, min(parts[1], 12)) - 1])"
    }
}
