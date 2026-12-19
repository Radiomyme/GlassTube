import GlassTubeKit
import SwiftUI

/// Recap: what was watched on this iPhone this month or this year, as glass cards. The text
/// shows from the templates at once; with Apple Intelligence on, the model's text replaces it.
/// Everything is read from this device's own statistics.
struct PhoneRecapView: View {
    /// The period the page opens on (the route's).
    let period: RecapPeriod
    @Environment(AppServices.self) private var services
    @State private var model = LazyModel<RecapViewModel>()
    @State private var width: CGFloat = 0

    /// The widest the cards get together, in two columns.
    private static let maxWidth: CGFloat = 1100

    private var vm: RecapViewModel {
        model {
            let services = services
            let made = RecapViewModel(
                profile: services.profile, intelligence: { services.intelligence.active },
                refineGenres: { await services.refineGenresIfDue() }, locale: .appLanguage)
            made.period = period
            return made
        }
    }

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(spacing: 16) {
                Picker("Recap", selection: $vm.period) {
                    Text(monthLabel).tag(monthChoice)
                    Text(yearLabel).tag(yearChoice)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                if vm.stats.hasEnoughData {
                    PhoneRecapCards(
                        stats: vm.stats, text: vm.text, isWriting: vm.isWriting,
                        isWide: width >= AdaptiveLayout.wideWidth)
                } else {
                    ContentUnavailableView(
                        "Your Recap fills in as you watch.", systemImage: AppSymbol.recap,
                        description: Text("Come back after a few videos.")
                    )
                    .padding(.top, 40)
                    RecapCountingSince(stats: vm.stats)
                }
            }
            .padding()
            .onWidthChange { width = $0 }
            .readableWidth(Self.maxWidth)
        }
        .navigationTitle("Recap")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: vm.period) { await vm.load() }
    }

    // MARK: Periods

    /// The month the picker offers: the one shown, else this month.
    private var monthChoice: RecapPeriod {
        if case .month = vm.period { return vm.period }
        return .currentMonth(now: Date(), calendar: .autoupdatingCurrent)
    }

    /// The year the picker offers: the one shown, else the shown month's.
    private var yearChoice: RecapPeriod {
        switch vm.period {
        case .year: vm.period
        case .month(let year, _): .year(year)
        }
    }

    /// "This Month", or the month's name when it is an earlier one (last month's Recap).
    private var monthLabel: String {
        guard monthChoice != .currentMonth(now: Date(), calendar: .autoupdatingCurrent),
            case .month(let year, let month) = monthChoice
        else { return String(localized: "This Month") }
        return RecapEntry.monthName(year: year, month: month)
    }

    /// "This Year", or the year when it is an earlier one.
    private var yearLabel: String {
        guard yearChoice != .currentYear(now: Date(), calendar: .autoupdatingCurrent) else {
            return String(localized: "This Year")
        }
        return yearChoice.title(calendar: .appLanguage)
    }
}

/// The cards of a Recap with enough data, in order; a card with nothing to show is left out.
/// `isWide`: under the first card, the others in two columns.
struct PhoneRecapCards: View {
    let stats: RecapStats
    let text: RecapText
    let isWriting: Bool
    var isWide = false

    /// Shorts get their own card from this many plays.
    static let shortsCardPlays = 10
    private static let spacing: CGFloat = 16

    var body: some View {
        RecapHeroCard(stats: stats, text: text, isWriting: isWriting)
        if isWide {
            HStack(alignment: .top, spacing: Self.spacing) {
                VStack(spacing: Self.spacing) {
                    RecapTimeSplitCard(stats: stats)
                    topChannels
                    topVideos
                }
                VStack(spacing: Self.spacing) {
                    rhythm
                    topGenres
                    shorts
                }
            }
        } else {
            RecapTimeSplitCard(stats: stats)
            rhythm
            topChannels
            topGenres
            topVideos
            shorts
        }
        RecapCountingSince(stats: stats)
    }

    @ViewBuilder private var rhythm: some View {
        if stats.series.contains(where: { $0.totalSeconds > 0 }) {
            RecapRhythmCard(stats: stats)
        }
    }

    @ViewBuilder private var topChannels: some View {
        if !stats.topChannels.isEmpty {
            RecapTopChannelsCard(stats: stats)
        }
    }

    @ViewBuilder private var topGenres: some View {
        if !stats.topGenres.isEmpty {
            RecapTopGenresCard(genres: stats.topGenres)
        }
    }

    @ViewBuilder private var topVideos: some View {
        if !stats.topVideos.isEmpty {
            RecapTopVideosCard(videos: stats.topVideos)
        }
    }

    @ViewBuilder private var shorts: some View {
        if stats.shortsPlays >= Self.shortsCardPlays {
            RecapShortsCard(stats: stats)
        }
    }
}

/// The first card: the period, its total, the headline, the persona and the summary.
private struct RecapHeroCard: View {
    let stats: RecapStats
    let text: RecapText
    let isWriting: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(stats.period.title(calendar: .appLanguage))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text(recapDuration(stats.totalSeconds))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let change = stats.change {
                Text("\(Int((change * 100).rounded()))% vs last month")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            Text(text.headline).font(.title3.bold())
            personas
            summary
            if text.source == .appleIntelligence {
                Label(
                    DeviceWording.text(
                        iPhone: "Written on this iPhone by Apple Intelligence",
                        iPad: "Written on this iPad by Apple Intelligence"),
                    systemImage: AppSymbol.sparkles
                )
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RecapBackdrop())
        .clipShape(.rect(cornerRadius: 28))
    }

    /// The persona (the model's name for it, else the rules'), then the other matching ones.
    private var personas: some View {
        let main = text.persona ?? stats.persona.displayName
        let others = stats.traits.map(\.displayName).filter { $0 != main }
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                RecapChip(title: main, isMain: true)
                ForEach(others, id: \.self) { RecapChip(title: $0, isMain: false) }
            }
        }
        .scrollIndicators(.hidden)
    }

    /// While the model writes, the template's summary pulses, hidden.
    @ViewBuilder private var summary: some View {
        let summaryText = Text(text.summary).font(.body).fixedSize(horizontal: false, vertical: true)
        if isWriting {
            summaryText.redacted(reason: .placeholder)
                .phaseAnimator([1.0, 0.45]) { content, opacity in
                    content.opacity(opacity)
                } animation: { _ in
                    .easeInOut(duration: 0.8)
                }
        } else {
            summaryText
        }
    }
}

/// A persona as a capsule.
private struct RecapChip: View {
    let title: String
    let isMain: Bool

    var body: some View {
        Text(title)
            .font(.footnote.weight(isMain ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(.white.opacity(isMain ? 1 : 0.75))
            .glassEffect(isMain ? .clear.tint(.white.opacity(0.18)) : .clear, in: .capsule)
    }
}

/// "Counting since 3 December 2026": the statistics start when this version first measured.
private struct RecapCountingSince: View {
    let stats: RecapStats

    var body: some View {
        if let since = stats.countingSince {
            Text("Counting since \(since.formatted(.dateTime.day().month(.wide).year().locale(.appLanguage)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
        }
    }
}
