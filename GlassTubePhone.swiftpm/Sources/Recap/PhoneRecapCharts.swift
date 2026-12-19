import Charts
import GlassTubeKit
import SwiftUI

/// One part of the time: watching, listening or Shorts.
struct RecapSlice: Identifiable {
    enum Kind: CaseIterable {
        case watching, listening, shorts

        var title: LocalizedStringKey {
            switch self {
            case .watching: "Watching"
            case .listening: "Listening"
            case .shorts: "Shorts"
            }
        }

        /// The same name, as a string (a chart's series).
        var name: String {
            switch self {
            case .watching: String(localized: "Watching")
            case .listening: String(localized: "Listening")
            case .shorts: String(localized: "Shorts")
            }
        }

        var color: Color {
            switch self {
            case .watching: RecapStyle.watching
            case .listening: RecapStyle.listening
            case .shorts: RecapStyle.shorts
            }
        }
    }

    let kind: Kind
    let seconds: Int
    var id: Kind { kind }
}

/// Watching, listening and Shorts as a donut.
struct RecapShareDonut: View {
    let slices: [RecapSlice]

    var body: some View {
        Chart(slices) { slice in
            SectorMark(
                angle: .value(String(localized: "Watch Time"), slice.seconds),
                innerRadius: .ratio(0.62), angularInset: 2
            )
            .cornerRadius(4)
            .foregroundStyle(slice.kind.color)
            .accessibilityLabel(slice.kind.name)
            .accessibilityValue(recapDuration(slice.seconds))
        }
        .chartLegend(.hidden)
    }
}

/// A bar per day of the month (or month of the year). A year's bars stack watching and
/// listening; a month's days keep one total each, so they show it in one color.
struct RecapRhythmChart: View {
    let stats: RecapStats

    private var isYear: Bool {
        if case .year = stats.period { return true }
        return false
    }

    /// The last day of the month, or December: the chart keeps its scale as the period fills.
    private var xUpperBound: Int {
        if isYear { return 12 }
        guard case .month(let year, let month) = stats.period else { return 31 }
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
            let days = calendar.range(of: .day, in: .month, for: date)
        else { return 31 }
        return days.count
    }

    /// Listening is known per bar (a year's months).
    private var splitsListening: Bool { stats.series.contains { $0.listenSeconds > 0 } }

    var body: some View {
        let watching = RecapSlice.Kind.watching
        let listening = RecapSlice.Kind.listening
        Chart {
            ForEach(stats.series, id: \.index) { bar in
                if splitsListening {
                    BarMark(
                        x: .value(xLabel, bar.index),
                        y: .value(String(localized: "Watch Time"), Double(bar.watchSeconds) / 60)
                    )
                    .foregroundStyle(by: .value(String(localized: "Watch Time"), watching.name))
                    BarMark(
                        x: .value(xLabel, bar.index),
                        y: .value(String(localized: "Listening Time"), Double(bar.listenSeconds) / 60)
                    )
                    .foregroundStyle(by: .value(String(localized: "Watch Time"), listening.name))
                } else {
                    BarMark(
                        x: .value(xLabel, bar.index),
                        y: .value(String(localized: "Watch Time"), Double(bar.totalSeconds) / 60)
                    )
                    .foregroundStyle(watching.color)
                }
            }
        }
        .chartForegroundStyleScale([watching.name: watching.color, listening.name: listening.color])
        .chartLegend(splitsListening ? .visible : .hidden)
        .chartLegend(position: .bottom, alignment: .leading)
        .chartXScale(domain: 0.5...(Double(xUpperBound) + 0.5))
        .chartXAxis {
            if isYear {
                AxisMarks(values: Array(1...12)) { value in
                    AxisValueLabel {
                        if let month = value.as(Int.self) { Text(Self.monthInitial(month)) }
                    }
                }
            } else {
                AxisMarks(values: [1, 8, 15, 22, 29]) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let minutes = value.as(Double.self) {
                        Text(recapDuration(Int(minutes * 60)))
                    }
                }
            }
        }
    }

    /// The axis's name for VoiceOver: a day of the month, or a month.
    private var xLabel: String {
        isYear ? String(localized: "Month") : String(localized: "Day")
    }

    /// "J", "F"…: a month's shortest name, in the user's language. Recap's months are
    /// Gregorian whatever calendar the iPhone uses, so its names are too.
    static func monthInitial(_ month: Int) -> String {
        var calendar = RecapPeriod.gregorianCalendar(matching: .autoupdatingCurrent)
        calendar.locale = .appLanguage
        let symbols = calendar.veryShortStandaloneMonthSymbols
        return symbols.indices.contains(month - 1) ? symbols[month - 1] : ""
    }
}

/// The top genres as horizontal bars, each with its symbol and share.
struct RecapGenreChart: View {
    let genres: [RecapGenre]

    var body: some View {
        let byName = Dictionary(
            genres.map { ($0.genre.displayName, $0.genre) }, uniquingKeysWith: { first, _ in first })
        Chart(genres, id: \.genre) { genre in
            BarMark(
                x: .value(String(localized: "Top Genres"), genre.share),
                y: .value(String(localized: "Top Genres"), genre.genre.displayName)
            )
            .foregroundStyle(RecapStyle.barGradient)
            .cornerRadius(4)
            .annotation(position: .trailing, alignment: .leading) {
                Text(recapPercent(genre.share))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .chartXAxis(.hidden)
        .chartXScale(domain: 0...max(genres.map(\.share).max() ?? 1, 0.01) * 1.25)
        .chartYAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let name = value.as(String.self) {
                        Label {
                            Text(name)
                        } icon: {
                            Image(systemName: AppSymbol.genre(byName[name] ?? .other))
                        }
                        .font(.caption)
                    }
                }
            }
        }
    }
}
