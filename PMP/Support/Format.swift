import Foundation

/// Display helpers. The API sends calendar dates as "yyyy-MM-dd" and instants as ISO 8601.
enum Format {
    static func money(_ money: Money?) -> String {
        guard let money else { return "—" }
        return money.amount.formatted(.currency(code: money.currency))
    }

    static func money(_ amount: Decimal, currency: String) -> String {
        amount.formatted(.currency(code: currency))
    }

    /// For estimates and axes: no cents.
    static func whole(_ amount: Decimal, currency: String) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(0)))
    }

    /// "2027-03-01" -> "Mar 1, 2027", as a calendar day: never shifted by the time zone.
    static func day(_ iso: String?) -> String {
        guard let date = calendarDate(iso) else { return iso ?? "—" }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt))
    }

    static func calendarDate(_ iso: String?) -> Date? {
        guard let iso, iso.count >= 10 else { return nil }
        let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func instant(_ iso: String?) -> Date? {
        guard let iso else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: iso) { return date }
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: iso)
    }

    static func dateTime(_ iso: String?) -> String {
        guard let date = instant(iso) else { return iso ?? "—" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "PENDING_APPROVAL" -> "Pending approval"
    static func label(_ constant: String?) -> String {
        guard let constant, !constant.isEmpty else { return "—" }
        let words = constant.lowercased().replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Today as "yyyy-MM-dd" in the phone's time zone.
    static func today(_ now: Date = .now, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
