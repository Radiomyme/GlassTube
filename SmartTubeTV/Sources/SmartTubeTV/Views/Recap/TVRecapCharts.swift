import Charts
import SmartTubeCore
import SwiftUI

// MARK: - Recap charts
//
// Recap's charts on Apple TV: display only (nothing in them takes focus), with large axis labels,
// and the figures printed beside them by the cards, since a chart can't be explored with the
// remote.

/// The colours of watching, listening and Shorts, the same in every chart.
enum TVRecapPalette {
    static let watching = GlassTubeTheme.accent
    static let listening = Color(red: 0.42, green: 0.68, blue: 1.0)
    static let shorts = GlassTubeTheme.warning
    static let bar = Color.white.opacity(0.85)
}

// MARK: Watching, listening, Shorts

/// A donut of the period's watching, listening and Shorts time.
struct TVRecapModesDonut: View {
    let stats: RecapStats

    private struct Slice: Identifiable {
        let id: String
        let seconds: Int
        let color: Color
    }

    private var slices: [Slice] {
        [
            Slice(id: "watching", seconds: stats.watchSeconds, color: TVRecapPalette.watching),
            Slice(id: "listening", seconds: stats.listenSeconds, color: TVRecapPalette.listening),
            Slice(id: "shorts", seconds: stats.shortsSeconds, color: TVRecapPalette.shorts),
        ]
        .filter { $0.seconds > 0 }
    }

    var body: some View {
        Chart(slices) { slice in
            SectorMark(
                angle: .value(slice.id, slice.seconds), innerRadius: .ratio(0.62), angularInset: 3
            )
            .cornerRadius(6)
            .foregroundStyle(slice.color)
        }
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }
}

// MARK: Rhythm

/// One bar per day of the month, or per month of the year: watching and listening stacked.
struct TVRecapRhythmChart: View {
    let stats: RecapStats

    private var isYear: Bool {
        if case .year = stats.period { return true }
        return false
    }

    private struct Segment: Identifiable {
        let id: String
        let index: Int
        let minutes: Double
        let mode: String
    }

    /// A year's month bars split watching and listening. A month's day bars can't: the store keeps
    /// one total per day (all of it in `watchSeconds`), so they are one neutral series rather than
    /// listening drawn in the Watching colour.
    private var segments: [Segment] {
        guard isYear else {
            return stats.series.map { bar in
                Segment(id: "t\(bar.index)", index: bar.index, minutes: Double(bar.totalSeconds) / 60, mode: "total")
            }
        }
        return stats.series.flatMap { bar in
            [
                Segment(id: "w\(bar.index)", index: bar.index, minutes: Double(bar.watchSeconds) / 60, mode: "watch"),
                Segment(id: "l\(bar.index)", index: bar.index, minutes: Double(bar.listenSeconds) / 60, mode: "listen"),
            ]
        }
    }

    var body: some View {
        Chart(segments) { segment in
            BarMark(
                x: .value("index", segment.index),
                y: .value("minutes", segment.minutes),
                width: .fixed(isYear ? 60 : 28)
            )
            .cornerRadius(4)
            .foregroundStyle(by: .value("mode", segment.mode))
        }
        .chartForegroundStyleScale([
            "watch": TVRecapPalette.watching, "listen": TVRecapPalette.listening, "total": TVRecapPalette.bar,
        ])
        .chartLegend(.hidden)
        .chartXScale(domain: 0.5...(Double(xUpperBound) + 0.5))
        .chartXAxis {
            AxisMarks(values: xTicks) { value in
                AxisValueLabel {
                    if let index = value.as(Int.self) {
                        Text(xLabel(index))
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(GlassTubeTheme.secondaryText)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.15))
                AxisValueLabel {
                    if let minutes = value.as(Double.self) {
                        Text(TVRecapFormat.duration(Int(minutes * 60)))
                            .font(.system(size: 20))
                            .foregroundStyle(GlassTubeTheme.tertiaryText)
                    }
                }
            }
        }
        .accessibilityHidden(true)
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

    private var xTicks: [Int] {
        isYear ? Array(1...12) : [1, 5, 10, 15, 20, 25, xUpperBound]
    }

    private func xLabel(_ index: Int) -> String {
        guard isYear else { return "\(index)" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .appLanguage
        let symbols = calendar.shortStandaloneMonthSymbols
        return symbols.indices.contains(index - 1) ? symbols[index - 1] : "\(index)"
    }
}

// MARK: Genres

/// The top genres as horizontal bars: each genre's symbol and name, its bar (the largest share
/// fills the width) and its share printed beside it. Plain shapes rather than a chart: Charts'
/// axis labels and annotations don't lay out reliably at this size on Apple TV.
struct TVRecapGenreBars: View {
    let genres: [RecapGenre]

    private static let labelWidth: CGFloat = 380
    private static let shareWidth: CGFloat = 110

    var body: some View {
        let largest = max(genres.map(\.share).max() ?? 1, 0.01)
        VStack(alignment: .leading, spacing: 26) {
            ForEach(genres, id: \.genre) { item in
                HStack(spacing: 24) {
                    Label(item.genre.displayName, systemImage: AppSymbol.genre(item.genre))
                        .font(GlassTubeTheme.Font.metadata)
                        .lineLimit(1)
                        .frame(width: Self.labelWidth, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule()
                            .fill(TVRecapPalette.bar)
                            .frame(width: max(proxy.size.width * item.share / largest, 12))
                    }
                    .frame(height: 34)
                    Text(TVRecapFormat.percentText(item.share))
                        .font(GlassTubeTheme.Font.bodyEmphasis)
                        .monospacedDigit()
                        .frame(width: Self.shareWidth, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
