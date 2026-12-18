import SmartTubeKit
import SwiftUI

/// A Recap card: an optional title, then its content, on glass.
struct RecapCard<Content: View>: View {
    var title: LocalizedStringKey?
    var symbol: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                if let symbol {
                    Label(title, systemImage: symbol).font(.headline)
                } else {
                    Text(title).font(.headline)
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(in: .rect(cornerRadius: 24))
    }
}

/// "12 plays": the noun agrees with the count (automatic grammar agreement).
func recapPlays(_ count: Int) -> String {
    String(AttributedString(localized: "^[\(count) play](inflect: true)").characters)
}

// MARK: - Watching, listening, Shorts

/// Watching vs listening vs Shorts: three figures and a donut.
struct RecapTimeSplitCard: View {
    let stats: RecapStats

    private var slices: [RecapSlice] {
        [
            RecapSlice(kind: .watching, seconds: stats.watchSeconds),
            RecapSlice(kind: .listening, seconds: stats.listenSeconds),
            RecapSlice(kind: .shorts, seconds: stats.shortsSeconds),
        ]
    }

    var body: some View {
        RecapCard(title: "Watch Time", symbol: AppSymbol.tvPlay) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(slices) { slice in
                        HStack(spacing: 8) {
                            Circle().fill(slice.kind.color).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(slice.kind.title).font(.caption).foregroundStyle(.secondary)
                                Text(recapDuration(slice.seconds)).font(.headline.monospacedDigit())
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                RecapShareDonut(slices: slices.filter { $0.seconds > 0 })
                    .frame(width: 130, height: 130)
            }
        }
    }
}

// MARK: - Rhythm

/// The days (or months) as stacked bars, the peak hour and the longest streak.
struct RecapRhythmCard: View {
    let stats: RecapStats

    var body: some View {
        RecapCard(title: "Your Rhythm", symbol: AppSymbol.stats) {
            RecapRhythmChart(stats: stats).frame(height: 170)
            if let peakHour = stats.peakHour, let hour = Self.hourText(peakHour) {
                Text("Most often around \(hour)").font(.subheadline)
            }
            if stats.longestStreak > 1 {
                Text(AttributedString(localized: "Longest streak: ^[\(stats.longestStreak) day](inflect: true)"))
                    .font(.subheadline)
            }
        }
    }

    /// "9 PM" or "21 h", in the app's language; nil if the hour can't be built. Set on 1 January
    /// 2001, a day with no daylight-saving change: on today's, a skipped hour (2 AM in Europe in
    /// March) would print as the next one.
    static func hourText(_ hour: Int) -> String? {
        let calendar = RecapPeriod.gregorianCalendar(matching: .autoupdatingCurrent)
        guard let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour)) else {
            return nil
        }
        let style = Date.FormatStyle(locale: .appLanguage, calendar: calendar, timeZone: calendar.timeZone)
        return date.formatted(style.hour())
    }
}

// MARK: - Top channels

/// The most watched channels: their picture, time and plays, and how many others.
struct RecapTopChannelsCard: View {
    let stats: RecapStats
    @Environment(\.navigate) private var navigate
    /// Avatars of the channels followed on this device, by channel ID.
    @State private var avatars: [String: URL] = [:]

    var body: some View {
        RecapCard(title: "Top Channels", symbol: AppSymbol.channel) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(stats.topChannels, id: \.key) { channel in
                    Button {
                        navigate(.channel(id: channel.key))
                    } label: {
                        row(channel)
                    }
                    .buttonStyle(.plain)
                    // A key that isn't a channel ID ("t:" + name) has no page to open.
                    .disabled(!channel.key.hasPrefix("UC"))
                }
                let others = stats.channelCount - stats.topChannels.count
                if others > 0 {
                    Text("and \(others) other channels").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .task {
            let followed = await LocalSubscriptionStore.shared.allChannels()
            avatars = Dictionary(
                followed.compactMap { channel in channel.thumbnailURL.map { (channel.id, $0) } },
                uniquingKeysWith: { first, _ in first })
        }
    }

    private func row(_ channel: RecapChannel) -> some View {
        HStack(spacing: 12) {
            ChannelAvatar(url: avatarURL(channel), size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.title.isEmpty ? String(localized: "Unknown channel") : channel.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text([recapDuration(channel.seconds), recapPlays(channel.plays)].joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(channel.share, format: .percent.precision(.fractionLength(0)))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }

    /// The channel's avatar when it is followed here, else a frame of one of its videos.
    private func avatarURL(_ channel: RecapChannel) -> URL? {
        if let avatar = avatars[channel.key] { return avatar }
        return channel.sampleVideoId.flatMap { URL(string: "https://i.ytimg.com/vi/\($0)/mqdefault.jpg") }
    }
}

// MARK: - Top genres

struct RecapTopGenresCard: View {
    let genres: [RecapGenre]

    var body: some View {
        RecapCard(title: "Top Genres", symbol: AppSymbol.sparkles) {
            RecapGenreChart(genres: genres)
                .frame(height: CGFloat(genres.count) * 38)
        }
    }
}

// MARK: - Top videos

/// The most watched videos; a tap plays one.
struct RecapTopVideosCard: View {
    let videos: [RecapVideo]
    @Environment(PlayerPresenter.self) private var player

    var body: some View {
        RecapCard(title: "Most-Watched Videos", symbol: AppSymbol.play) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(videos, id: \.id) { recapVideo in
                    let video = Video(id: recapVideo.id, title: recapVideo.title, channelTitle: recapVideo.channelTitle)
                    Button {
                        player.play(video)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            VideoThumbnail(video: video, maxPixelSize: 320).frame(width: 120)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(recapVideo.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Text(recapVideo.channelTitle)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text(recapDuration(recapVideo.seconds))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Shorts

struct RecapShortsCard: View {
    let stats: RecapStats

    var body: some View {
        RecapCard(title: "Shorts", symbol: AppSymbol.stackLayers) {
            HStack(alignment: .firstTextBaseline) {
                Text(recapDuration(stats.shortsSeconds)).font(.title2.bold().monospacedDigit())
                Spacer()
                Text(recapPlays(stats.shortsPlays)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
