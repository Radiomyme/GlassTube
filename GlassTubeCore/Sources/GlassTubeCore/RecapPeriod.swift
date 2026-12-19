import Foundation

// MARK: - RecapPeriod
//
// The span a Recap covers: one Gregorian month, or one Gregorian year (so far). Months and years
// are Gregorian whatever the user's calendar setting, like the month keys `WatchStatsStore`
// writes ("yyyy-MM"), so a period always names the months it reads.

public enum RecapPeriod: Hashable, Codable, Sendable {
    case month(year: Int, month: Int)
    case year(Int)

    /// The month `now` falls in (Gregorian, in `calendar`'s time zone).
    public static func currentMonth(now: Date, calendar: Calendar) -> RecapPeriod {
        let parts = Self.gregorianCalendar(matching: calendar).dateComponents([.year, .month], from: now)
        return .month(year: parts.year ?? 0, month: parts.month ?? 1)
    }

    /// The year `now` falls in (Gregorian, in `calendar`'s time zone).
    public static func currentYear(now: Date, calendar: Calendar) -> RecapPeriod {
        .year(Self.gregorianCalendar(matching: calendar).component(.year, from: now))
    }

    /// A stable identifier, e.g. "m-2026-12" or "y-2026" (text cache keys).
    public var key: String {
        switch self {
        case .month(let year, let month): "m-" + Self.monthKey(year: year, month: month)
        case .year(let year): String(format: "y-%04d", year)
        }
    }

    /// The `WatchStatsStore` keys ("yyyy-MM") of the months in the period, oldest first: one for a
    /// month, January to December for a year.
    public func monthKeys() -> [String] {
        switch self {
        case .month(let year, let month): [Self.monthKey(year: year, month: month)]
        case .year(let year): (1...12).map { Self.monthKey(year: year, month: $0) }
        }
    }

    /// The month before (for "vs last month"); nil for a year.
    public func previous() -> RecapPeriod? {
        guard case .month(let year, let month) = self else { return nil }
        return month <= 1 ? .month(year: year - 1, month: 12) : .month(year: year, month: month - 1)
    }

    /// "December 2026" or "2026", in `calendar`'s locale (the system's when it has none). Formatted
    /// by Foundation, so it needs no string catalog key. Capitalized as a heading ("Mars 2026" in
    /// French, where months are lowercase mid-sentence).
    public func title(calendar: Calendar) -> String {
        var gregorian = Self.gregorianCalendar(matching: calendar)
        gregorian.locale = calendar.locale ?? .autoupdatingCurrent
        var style = Date.FormatStyle(
            date: .omitted, time: .omitted, locale: gregorian.locale ?? .autoupdatingCurrent,
            calendar: gregorian, timeZone: gregorian.timeZone)
        style.capitalizationContext = .beginningOfSentence
        let parts: DateComponents
        switch self {
        case .month(let year, let month):
            style = style.year().month(.wide)
            parts = DateComponents(year: year, month: month, day: 15, hour: 12)
        case .year(let year):
            style = style.year()
            parts = DateComponents(year: year, month: 6, day: 15, hour: 12)
        }
        guard let date = gregorian.date(from: parts) else { return key }
        return date.formatted(style)
    }

    /// The Gregorian year and month numbers of `monthKeys()`, oldest first.
    var months: [(year: Int, month: Int)] {
        switch self {
        case .month(let year, let month): [(year, month)]
        case .year(let year): (1...12).map { (year, $0) }
        }
    }

    /// Gregorian, in `calendar`'s time zone: the calendar `WatchStatsStore` buckets with (see its
    /// `recapCalendar(matching:)`, which is main-actor isolated; this one isn't, so stats can be
    /// computed anywhere).
    public static func gregorianCalendar(matching calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }

    static func monthKey(year: Int, month: Int) -> String {
        String(format: "%04d-%02d", year, month)
    }
}
