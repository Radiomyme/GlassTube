import SmartTubeCore
import SwiftUI

// MARK: - TVRecapCapsule
//
// The way into Recap: a glass capsule on Home ("Your month so far · 12 hr, 40 min") and a row at
// the top of Library's History. It shows once the month has enough data, signed in or out. In
// the first days of a month that has too little yet, it offers the previous month's Recap.

/// Which Recap the capsule opens, and what it says.
struct TVRecapEntry: Equatable {
    /// For this many days into a month, the previous month's Recap is offered while the new one
    /// fills in.
    static let previousMonthDays = 7

    let period: RecapPeriod
    let totalSeconds: Int
    /// False: the previous month's Recap, offered in the first days of a month.
    let isCurrentMonth: Bool

    /// The entry for `now`: this month when it has enough data; else, in its first
    /// `previousMonthDays` days, the previous month when that one has; else none.
    static func make(
        now: Date, calendar: Calendar, stats: (RecapPeriod) -> RecapStats
    ) -> TVRecapEntry? {
        let current = RecapPeriod.currentMonth(now: now, calendar: calendar)
        let currentStats = stats(current)
        if currentStats.hasEnoughData {
            return TVRecapEntry(period: current, totalSeconds: currentStats.totalSeconds, isCurrentMonth: true)
        }
        let day = RecapPeriod.gregorianCalendar(matching: calendar).component(.day, from: now)
        guard day <= previousMonthDays, let previous = current.previous() else { return nil }
        let previousStats = stats(previous)
        guard previousStats.hasEnoughData else { return nil }
        return TVRecapEntry(period: previous, totalSeconds: previousStats.totalSeconds, isCurrentMonth: false)
    }

    /// "Your month so far · 12 hr, 40 min", or "Your November Recap".
    func title(locale: Locale, calendar: Calendar) -> String {
        if isCurrentMonth {
            return String(localized: "Your month so far") + " · " + TVRecapFormat.duration(totalSeconds, locale: locale)
        }
        let month = TVRecapFormat.monthName(of: period, locale: locale, calendar: calendar)
        return String(localized: "Your \(month) Recap")
    }
}

/// Home's capsule: opens the entry's Recap.
struct TVRecapCapsule: View {
    let entry: TVRecapEntry
    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate?(.recap(entry.period))
        } label: {
            HStack(spacing: 18) {
                Image(systemName: AppSymbol.recap)
                    .font(.system(size: 30))
                Text(entry.title(locale: .appLanguage, calendar: .autoupdatingCurrent))
                    .font(.system(size: 26, weight: .medium))
                    .lineLimit(1)
                Image(systemName: AppSymbol.chevronRight)
                    .font(.system(size: 22, weight: .semibold))
            }
        }
        .buttonStyle(GlassTubePrimaryButtonStyle())
        .accessibilityIdentifier(AccessibilityID.homeRecapCapsule)
    }
}

extension LocalProfile {
    /// Home's and Library's Recap entry now, if any. Reads the statistics, so a view that calls
    /// it updates as they grow.
    var recapEntry: TVRecapEntry? {
        let calendar = Calendar.autoupdatingCurrent
        let now = Date()
        return TVRecapEntry.make(now: now, calendar: calendar) { recapStats($0, now: now, calendar: calendar) }
    }
}

// MARK: - Formatting

/// Recap's figures, in the app's language.
enum TVRecapFormat {
    /// "12 hr, 40 min" / "12 h 40 min".
    static func duration(_ seconds: Int, locale: Locale = .appLanguage) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
    }

    /// A share as a whole percentage: 0.42 → 42.
    static func percent(_ share: Double) -> Int {
        Int((share * 100).rounded())
    }

    /// A share as text: 0.42 → "42%" / "42 %".
    static func percentText(_ share: Double, locale: Locale = .appLanguage) -> String {
        share.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// The month's name alone ("November", "novembre").
    static func monthName(of period: RecapPeriod, locale: Locale, calendar: Calendar) -> String {
        guard case .month(let year, let month) = period else { return period.title(calendar: calendar) }
        var gregorian = RecapPeriod.gregorianCalendar(matching: calendar)
        gregorian.locale = locale
        guard let date = gregorian.date(from: DateComponents(year: year, month: month, day: 15, hour: 12)) else {
            return period.title(calendar: calendar)
        }
        let style = Date.FormatStyle(
            date: .omitted, time: .omitted, locale: locale, calendar: gregorian, timeZone: gregorian.timeZone
        ).month(.wide)
        return date.formatted(style)
    }

    /// The hour of the day ("9 PM", "21 h").
    static func hour(_ hour: Int, locale: Locale = .appLanguage) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour)) ?? Date()
        let style = Date.FormatStyle(
            date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return date.formatted(style.hour())
    }

    /// The period's heading ("December 2026", "2026") in the app's language.
    static func title(of period: RecapPeriod) -> String {
        var calendar = Calendar.autoupdatingCurrent
        calendar.locale = .appLanguage
        return period.title(calendar: calendar)
    }
}
