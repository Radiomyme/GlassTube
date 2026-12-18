import SmartTubeCore
import SwiftUI

// MARK: - TVRecapView
//
// Recap on Apple TV: what was watched on this device this month or this year so far. Two chips
// pick the period; below, the cards sit side by side in one horizontal row that Left and Right
// scroll through, one card at a time. The text is always the template's (Apple TV has no
// on-device language model). Everything comes from the device's own statistics.

struct TVRecapView: View {
    /// The period the page opens on (Home's capsule may open the previous month).
    let period: RecapPeriod

    @Environment(AppServices.self) private var services
    @Environment(\.videoPlayer) private var player
    @State private var model = LazyModel<RecapViewModel>()
    @FocusState private var focusedCard: Int?
    /// The card the row is scrolled to: the focused one, or the one holding the focused video.
    @State private var scrolledCard: Int?

    private static let cardSpacing: CGFloat = 40

    private var vm: RecapViewModel {
        model {
            let services = services
            let model = RecapViewModel(
                profile: services.profile, intelligence: { TemplateTasteIntelligence() },
                refineGenres: { await services.refineGenresIfDue() }, locale: .appLanguage)
            model.period = period
            return model
        }
    }

    var body: some View {
        let vm = vm
        VStack(alignment: .leading, spacing: 36) {
            header(vm)
            if vm.stats.hasEnoughData {
                cards(vm)
                footer(vm.stats)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: vm.period) { await vm.load() }
    }

    // MARK: Header

    private func header(_ vm: RecapViewModel) -> some View {
        var calendar = Calendar.autoupdatingCurrent
        calendar.locale = .appLanguage
        let periods = TVRecapPeriods.make(opened: period, now: Date(), calendar: calendar)
        return HStack(spacing: 48) {
            Label("Recap", systemImage: AppSymbol.recap)
                .font(GlassTubeTheme.Font.heroTitle)
                .accessibilityAddTraits(.isHeader)
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(periods.chips) { chip in
                        let isSelected = vm.period == chip.period
                        Button {
                            vm.period = chip.period
                        } label: {
                            Text(chip.title)
                                .font(.headline)
                        }
                        .buttonStyle(.tvChip(isSelected: isSelected))
                        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                        .accessibilityIdentifier(AccessibilityID.recapPeriodChip(chip.id))
                    }
                }
            }
        }
        .padding(.horizontal, GlassTubeTheme.sideInset)
        // Full width, so Up reaches the chips from every card.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    // MARK: Cards

    private func cards(_ vm: RecapViewModel) -> some View {
        let stats = vm.stats
        let kinds = TVRecapCardKind.cards(for: stats)
        return ScrollView(.horizontal) {
            HStack(spacing: Self.cardSpacing) {
                ForEach(Array(kinds.enumerated()), id: \.element) { index, kind in
                    TVRecapCard(index: index, isFocusable: kind.isFocusable, focus: $focusedCard) {
                        card(kind, stats: stats, text: vm.text, index: index)
                    }
                    .id(index)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 30)
        }
        .scrollIndicators(.hidden)
        // One card at a time, its left edge on the page's margin. (Paging would scroll by the
        // screen's width, which isn't a card's.)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $scrolledCard, anchor: .leading)
        .contentMargins(.horizontal, GlassTubeTheme.sideInset, for: .scrollContent)
        // The focused card lifts past the row's bounds.
        .scrollClipDisabled()
        .focusSection()
        .defaultFocus($focusedCard, 0)
        .onChange(of: focusedCard) { _, card in
            if let card { show(card) }
        }
    }

    /// Scrolls the row to `card`. The focus engine scrolls only far enough to show what has the
    /// focus, and a video of the videos card is narrower than the card: the row would stay on
    /// the card before.
    private func show(_ card: Int) {
        guard scrolledCard != card else { return }
        withAnimation(.easeOut(duration: 0.3)) { scrolledCard = card }
    }

    @ViewBuilder
    private func card(_ kind: TVRecapCardKind, stats: RecapStats, text: RecapText, index: Int) -> some View {
        switch kind {
        case .hero: TVRecapHeroCard(stats: stats, text: text)
        case .modes: TVRecapModesCard(stats: stats)
        case .rhythm: TVRecapRhythmCard(stats: stats)
        case .channels: TVRecapChannelsCard(stats: stats)
        case .genres: TVRecapGenresCard(stats: stats)
        case .videos: TVRecapVideosCard(stats: stats, onPlay: play, onFocus: { show(index) })
        case .shorts: TVRecapShortsCard(stats: stats)
        }
    }

    // MARK: Footer and empty state

    @ViewBuilder private func footer(_ stats: RecapStats) -> some View {
        if let since = stats.countingSince {
            Text("Counting since \(since.formatted(.dateTime.day().month(.wide).year().locale(.appLanguage)))")
                .font(GlassTubeTheme.Font.metadata)
                .foregroundStyle(GlassTubeTheme.tertiaryText)
                .padding(.horizontal, GlassTubeTheme.sideInset)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Your Recap fills in as you watch.", systemImage: AppSymbol.recap)
        } description: {
            Text("Come back after a few videos.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Actions

    private func play(_ video: RecapVideo) {
        player?.play(Video(id: video.id, title: video.title, channelTitle: video.channelTitle))
    }
}

// MARK: - Period chips

/// The Recap page's two chips: a month and the year.
struct TVRecapPeriods: Equatable {
    struct Chip: Equatable, Identifiable {
        /// "month" or "year" (the chip's accessibility identifier).
        let id: String
        let period: RecapPeriod
        let title: String
    }

    let chips: [Chip]

    /// The month chip is the month the page was opened on ("This Month" when it is the current
    /// one, its name otherwise); the year chip is the opened year, or the opened month's year:
    /// in early January the page opens on December, and its chip then reaches the year that just
    /// ended, not the new one. Names are in `calendar`'s locale.
    static func make(opened: RecapPeriod, now: Date, calendar: Calendar) -> TVRecapPeriods {
        let currentMonth = RecapPeriod.currentMonth(now: now, calendar: calendar)
        let currentYear = RecapPeriod.currentYear(now: now, calendar: calendar)
        let month: RecapPeriod
        let year: RecapPeriod
        switch opened {
        case .month(let openedYear, _):
            month = opened
            year = .year(openedYear)
        case .year:
            month = currentMonth
            year = opened
        }
        let monthTitle = month == currentMonth ? String(localized: "This Month") : month.title(calendar: calendar)
        let yearTitle = year == currentYear ? String(localized: "This Year") : year.title(calendar: calendar)
        return TVRecapPeriods(chips: [
            Chip(id: "month", period: month, title: monthTitle),
            Chip(id: "year", period: year, title: yearTitle),
        ])
    }
}
