import GlassTubeKit
import SwiftUI

/// The Recap a shortcut opens (Home's entry card, Library's History row): this month's once it
/// has enough data; in the first days of a month that has too little, last month's.
struct RecapEntry: Equatable {
    /// In the first this-many days of a month, last month's Recap stands in for a thin one.
    static let previousMonthDays = 7

    let period: RecapPeriod
    /// The period's total watch, listening and Shorts time.
    let totalSeconds: Int
    /// The period is the month `now` falls in.
    let isCurrentMonth: Bool

    /// The Recap to offer now, or nil when neither month has enough data.
    @MainActor static func current(
        profile: LocalProfile, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent
    ) -> RecapEntry? {
        let thisMonth = RecapPeriod.currentMonth(now: now, calendar: calendar)
        let stats = profile.recapStats(thisMonth, now: now, calendar: calendar)
        if stats.hasEnoughData {
            return RecapEntry(period: thisMonth, totalSeconds: stats.totalSeconds, isCurrentMonth: true)
        }
        let day = RecapPeriod.gregorianCalendar(matching: calendar).component(.day, from: now)
        guard day <= previousMonthDays, let lastMonth = thisMonth.previous() else { return nil }
        let previous = profile.recapStats(lastMonth, now: now, calendar: calendar)
        guard previous.hasEnoughData else { return nil }
        return RecapEntry(period: lastMonth, totalSeconds: previous.totalSeconds, isCurrentMonth: false)
    }

    /// "Your month so far", or "Your December Recap" for last month.
    var title: String {
        guard !isCurrentMonth, case .month(let year, let month) = period else {
            return String(localized: "Your month so far")
        }
        return String(localized: "Your \(Self.monthName(year: year, month: month)) Recap")
    }

    /// "December", in the user's language (Foundation's name: no catalog key).
    static func monthName(year: Int, month: Int) -> String {
        let calendar = RecapPeriod.gregorianCalendar(matching: .autoupdatingCurrent)
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 15, hour: 12)) else {
            return ""
        }
        var style = Date.FormatStyle(locale: .appLanguage, calendar: calendar, timeZone: calendar.timeZone).month(.wide)
        style.capitalizationContext = .standalone
        return date.formatted(style)
    }
}

/// "Your month so far · 12 h 40 min", then "See Your Recap", on Home under the featured video.
struct PhoneRecapEntryCard: View {
    let entry: RecapEntry
    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate(.recap(entry.period))
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                    Text(recapDuration(entry.totalSeconds))
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Image(systemName: AppSymbol.sparkles)
                    Text("See Your Recap")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.clear, in: .capsule)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RecapBackdrop())
            .clipShape(.rect(cornerRadius: 22))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// "12 h 40 min": hours and minutes, abbreviated, in the user's language.
func recapDuration(_ seconds: Int) -> String {
    Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(.appLanguage))
}

/// "42 %": a share, in the app's language (`Text(_:format:)` would take the device's locale).
func recapPercent(_ share: Double) -> String {
    share.formatted(.percent.precision(.fractionLength(0)).locale(.appLanguage))
}
