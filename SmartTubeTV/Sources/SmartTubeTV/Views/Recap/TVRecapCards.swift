import SmartTubeCore
import SwiftUI

// MARK: - Recap cards
//
// The cards of the Recap page, side by side in one horizontal row. tvOS scrolls only to what
// can take focus, so each card is focusable itself, except Most-Watched Videos, whose videos are
// buttons. Cards with nothing to show are left out (`TVRecapCardKind.cards(for:)`).

/// A card of the Recap page, in the order they show.
enum TVRecapCardKind: Hashable, CaseIterable {
    case hero, modes, rhythm, channels, genres, videos, shorts

    /// Shorts get a card of their own from this many plays.
    static let shortsCardPlays = 10

    /// The cards `stats` has something for, in order. The hero card is always there.
    static func cards(for stats: RecapStats) -> [TVRecapCardKind] {
        allCases.filter { kind in
            switch kind {
            case .hero: true
            case .modes: stats.totalSeconds > 0
            case .rhythm: stats.series.contains { $0.totalSeconds > 0 }
            case .channels: !stats.topChannels.isEmpty
            case .genres: !stats.topGenres.isEmpty
            case .videos: !stats.topVideos.isEmpty
            case .shorts: stats.shortsPlays >= shortsCardPlays
            }
        }
    }

    /// A card whose content holds buttons isn't focusable itself.
    var isFocusable: Bool { self != .videos }
}

// MARK: - Card frame

/// A glass card of the row. Focused, it lifts a little and gets a white border.
struct TVRecapCard<Content: View>: View {
    static var width: CGFloat { 1600 }
    static var height: CGFloat { 660 }
    static var corner: CGFloat { 40 }

    let index: Int
    var isFocusable = true
    let focus: FocusState<Int?>.Binding
    @ViewBuilder let content: () -> Content

    var body: some View {
        if isFocusable {
            framed
                .focusable()
                .focused(focus, equals: index)
        } else {
            framed
        }
    }

    private var framed: some View {
        let isFocused = isFocusable && focus.wrappedValue == index
        return VStack(alignment: .leading, spacing: 28) {
            content()
        }
        .padding(56)
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.corner))
        .overlay {
            RoundedRectangle(cornerRadius: Self.corner)
                .strokeBorder(.white.opacity(isFocused ? 0.85 : 0), lineWidth: 4)
        }
        .scaleEffect(isFocused ? 1.02 : 1)
        .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 24, y: 12)
        .animation(.easeOut(duration: 0.18), value: isFocused)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.recapCard(index))
    }
}

/// A card's title.
private struct TVRecapCardTitle: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(GlassTubeTheme.Font.sectionTitle)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Hero

/// The period, its total, the headline, the persona and the summary.
struct TVRecapHeroCard: View {
    let stats: RecapStats
    let text: RecapText

    var body: some View {
        Text(TVRecapFormat.title(of: stats.period))
            .font(GlassTubeTheme.Font.sectionTitle)
            .foregroundStyle(GlassTubeTheme.secondaryText)
        VStack(alignment: .leading, spacing: 8) {
            Text(TVRecapFormat.duration(stats.totalSeconds))
                .font(.system(size: 110, weight: .heavy))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let change = stats.change {
                Text("\(TVRecapFormat.percent(change))% vs last month")
                    .font(GlassTubeTheme.Font.metadata)
                    .foregroundStyle(GlassTubeTheme.secondaryText)
            }
        }
        Text(text.headline)
            .font(.system(size: 46, weight: .bold))
            .lineLimit(2)
        Label(text.persona ?? stats.persona.displayName, systemImage: AppSymbol.sparkles)
            .font(GlassTubeTheme.Font.bodyEmphasis)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .glassEffect(.regular.tint(GlassTubeTheme.accent.opacity(0.5)), in: Capsule())
        Text(text.summary)
            .font(GlassTubeTheme.Font.body)
            .foregroundStyle(GlassTubeTheme.secondaryText)
            .lineLimit(4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Watching, listening, Shorts

struct TVRecapModesCard: View {
    let stats: RecapStats

    var body: some View {
        TVRecapCardTitle(title: "Watch Time", symbol: AppSymbol.tvPlay)
        HStack(spacing: 80) {
            TVRecapModesDonut(stats: stats)
                .frame(width: 380, height: 380)
            VStack(alignment: .leading, spacing: 36) {
                row("Watching", AppSymbol.tvPlay, stats.watchSeconds, TVRecapPalette.watching)
                row("Listening", AppSymbol.listening, stats.listenSeconds, TVRecapPalette.listening)
                row("Shorts", AppSymbol.play, stats.shortsSeconds, TVRecapPalette.shorts)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ seconds: Int, _ color: Color) -> some View {
        let share = stats.totalSeconds > 0 ? Double(seconds) / Double(stats.totalSeconds) : 0
        return HStack(alignment: .lastTextBaseline, spacing: 24) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(GlassTubeTheme.Font.metadata)
                    .foregroundStyle(GlassTubeTheme.secondaryText)
                Text(TVRecapFormat.duration(seconds))
                    .font(.system(size: 44, weight: .bold))
            }
            Text(TVRecapFormat.percentText(share))
                .font(GlassTubeTheme.Font.bodyEmphasis)
                .foregroundStyle(GlassTubeTheme.tertiaryText)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Rhythm

struct TVRecapRhythmCard: View {
    let stats: RecapStats

    var body: some View {
        TVRecapCardTitle(title: "Your Rhythm", symbol: AppSymbol.stats)
        TVRecapRhythmChart(stats: stats)
            .frame(maxHeight: .infinity)
        HStack(spacing: 60) {
            if let peakHour = stats.peakHour {
                Label("Most often around \(TVRecapFormat.hour(peakHour))", systemImage: AppSymbol.clock)
            }
            if stats.longestStreak > 0 {
                Label("Longest streak: ^[\(stats.longestStreak) day](inflect: true)", systemImage: AppSymbol.published)
            }
        }
        .font(GlassTubeTheme.Font.bodyEmphasis)
    }
}

// MARK: - Top channels

struct TVRecapChannelsCard: View {
    let stats: RecapStats

    private var otherChannels: Int { max(stats.channelCount - stats.topChannels.count, 0) }

    var body: some View {
        TVRecapCardTitle(title: "Top Channels", symbol: AppSymbol.channel)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(stats.topChannels.enumerated()), id: \.element.key) { rank, channel in
                row(rank: rank + 1, channel)
            }
        }
        Spacer(minLength: 0)
        if otherChannels > 0 {
            Text("and \(otherChannels) other channels")
                .font(GlassTubeTheme.Font.metadata)
                .foregroundStyle(GlassTubeTheme.secondaryText)
        }
    }

    private func row(rank: Int, _ channel: RecapChannel) -> some View {
        HStack(spacing: 24) {
            Text(verbatim: "\(rank)")  // verbatim: a rank number, no words to translate
                .font(.system(size: 34, weight: .heavy))
                .monospacedDigit()
                .frame(width: 44)
            avatar(channel)
            Text(channel.title)
                .font(GlassTubeTheme.Font.bodyEmphasis)
                .lineLimit(1)
            Spacer(minLength: 30)
            Text("^[\(channel.plays) play](inflect: true)")
                .foregroundStyle(GlassTubeTheme.tertiaryText)
            Text(TVRecapFormat.duration(channel.seconds))
                .frame(minWidth: 220, alignment: .trailing)
            Text(TVRecapFormat.percentText(channel.share))
                .foregroundStyle(GlassTubeTheme.secondaryText)
                .frame(minWidth: 90, alignment: .trailing)
        }
        .font(GlassTubeTheme.Font.metadata)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    /// A frame of one of the channel's videos, in a circle: the channel's picture isn't kept.
    private func avatar(_ channel: RecapChannel) -> some View {
        let url = channel.sampleVideoId.flatMap { Video(id: $0, title: "", channelTitle: "").mqThumbnailURL }
        return ThumbnailImage(urls: url.map { [$0] } ?? [], maxPointSize: 64) { _ in
            Color.secondary.opacity(0.25)
                .overlay {
                    Image(systemName: AppSymbol.personFill)
                        .foregroundStyle(.secondary)
                }
        }
        .frame(width: 64, height: 64)
        .clipShape(Circle())
    }
}

// MARK: - Top genres

struct TVRecapGenresCard: View {
    let stats: RecapStats

    var body: some View {
        TVRecapCardTitle(title: "Top Genres", symbol: AppSymbol.stackLayers)
        TVRecapGenreBars(genres: stats.topGenres)
            .padding(.top, 20)
    }
}

// MARK: - Most-watched videos

/// The period's most-watched videos, side by side; each is a button that plays it.
struct TVRecapVideosCard: View {
    let stats: RecapStats
    let onPlay: (RecapVideo) -> Void
    /// A video took the focus.
    let onFocus: () -> Void
    @FocusState private var focusedVideo: String?

    private static let tileWidth: CGFloat = 268
    private static let tileSpacing: CGFloat = 36

    var body: some View {
        TVRecapCardTitle(title: "Most-Watched Videos", symbol: AppSymbol.play)
        HStack(alignment: .top, spacing: Self.tileSpacing) {
            ForEach(stats.topVideos, id: \.id) { video in
                Button {
                    onPlay(video)
                } label: {
                    tile(video)
                }
                .buttonStyle(.borderless)
                .focused($focusedVideo, equals: video.id)
            }
        }
        .padding(.top, 20)
        .onChange(of: focusedVideo) { _, video in
            if video != nil { onFocus() }
        }
    }

    private func tile(_ video: RecapVideo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ThumbnailImage(
                urls: Video(id: video.id, title: "", channelTitle: "").thumbnailFallbackURLs,
                maxPointSize: Self.tileWidth * 1.2
            ) { _ in
                Color.secondary.opacity(0.25)
            }
            .frame(width: Self.tileWidth, height: Self.tileWidth * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: GlassTubeTheme.cardCorner))
            .hoverEffect(.highlight)
            Text(video.title)
                .font(.system(size: 24, weight: .semibold))
                .lineLimit(2, reservesSpace: true)
            Text(video.channelTitle)
                .font(.system(size: 22))
                .foregroundStyle(GlassTubeTheme.secondaryText)
                .lineLimit(1)
            Text(TVRecapFormat.duration(video.seconds))
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(GlassTubeTheme.tertiaryText)
                .monospacedDigit()
        }
        .frame(width: Self.tileWidth, alignment: .leading)
    }
}

// MARK: - Shorts

struct TVRecapShortsCard: View {
    let stats: RecapStats

    var body: some View {
        TVRecapCardTitle(title: "Shorts", symbol: AppSymbol.play)
        Spacer(minLength: 0)
        Text(TVRecapFormat.duration(stats.shortsSeconds))
            .font(.system(size: 110, weight: .heavy))
            .foregroundStyle(TVRecapPalette.shorts)
        Text("^[\(stats.shortsPlays) play](inflect: true)")
            .font(.system(size: 46, weight: .bold))
        Spacer(minLength: 0)
    }
}
