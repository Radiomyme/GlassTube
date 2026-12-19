import Foundation
import Observation
import os

private let profileLog = Logger(subsystem: appSubsystem, category: "LocalProfile")

// MARK: - LocalProfile
//
// The device's own picture of the user, signed in or out: Recap's month statistics, the local
// votes and Not Interested choices, the channel genres and the local watch history. Each store
// keeps its own data; this facade takes the player's slices, gives the taste profile its inputs,
// and erases the Recap and taste data at once. Nothing here leaves the device, and signing in or
// out never touches it.

/// A channel the on-device model may classify: its key, name and up to 3 recent video titles.
public struct ChannelSample: Sendable, Equatable {
    public var key: String
    public var title: String
    public var recentTitles: [String]

    public init(key: String, title: String, recentTitles: [String]) {
        self.key = key
        self.title = title
        self.recentTitles = recentTitles
    }
}

@Observable
@MainActor
public final class LocalProfile: WatchSliceSink {
    public static let shared = LocalProfile()

    /// Where `RecapViewModel` caches the written Recap text; erased with the rest.
    public static let recapTextCacheKey = "st_recap_text"
    /// A channel needs this many seconds this year before the on-device model classifies it.
    static let refinementMinimumSeconds = 600
    /// A rules genre below this confidence may be refined.
    static let refinementConfidence = 0.6
    /// How many of a channel's history titles a sample carries.
    static let sampleTitleCount = 3

    public let stats: WatchStatsStore
    public let feedback: LocalFeedbackStore
    public let channelGenres: ChannelGenreStore
    public let history: LocalWatchHistoryStore

    @ObservationIgnored private let followedChannelIDs: @Sendable () async -> Set<String>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date

    public init(
        stats: WatchStatsStore = .shared, feedback: LocalFeedbackStore = .shared,
        channelGenres: ChannelGenreStore = .shared, history: LocalWatchHistoryStore = .shared,
        followedChannelIDs: @escaping @Sendable () async -> Set<String> = LocalProfile.locallyFollowedChannelIDs,
        defaults: UserDefaults = .standard,
        calendar: Calendar = .autoupdatingCurrent, now: @escaping () -> Date = Date.init
    ) {
        self.stats = stats
        self.feedback = feedback
        self.channelGenres = channelGenres
        self.history = history
        self.followedChannelIDs = followedChannelIDs
        // Remove from History reaches Recap's Most-Watched Videos; Clear Watch History keeps Recap.
        history.didRemoveVideo = { [weak stats] videoId in stats?.forgetVideo(videoId) }
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
    }

    /// The channels followed on this device (`LocalSubscriptionStore`).
    nonisolated public static func locallyFollowedChannelIDs() async -> Set<String> {
        Set(await LocalSubscriptionStore.shared.allChannels().map(\.id))
    }

    // MARK: Recording

    /// The player's slice: Recap's statistics and the history entry's seconds. Callers gate on
    /// the settings (Watch History and "Learn From What I Watch"). The history gets whole seconds,
    /// rounded as the statistics round them: a full-precision Double takes about 18 characters in
    /// its JSON, a whole number 6 at most, and the history lives in Apple TV's small UserDefaults.
    public func record(_ slice: WatchSlice) {
        stats.record(slice)
        let seconds = slice.watchSeconds.rounded() + slice.listenSeconds.rounded()
        history.addWatchTime(videoId: slice.context.videoId, seconds: seconds)
    }

    /// Writes what the statistics and the history's seconds haven't written yet (both throttle).
    public func persistNow() {
        stats.persistNow()
        history.persistNow()
    }

    /// Notes one video's genre guess (rules or category) for its channel.
    public func noteGenre(_ guess: GenreGuess, channelKey: String) {
        guard !channelKey.isEmpty else { return }
        channelGenres.note(guess, channelKey: channelKey)
    }

    // MARK: Taste

    /// What the taste profile is built from, as the stores hold it now.
    public func tasteInputs() async -> TasteInputs {
        let followed = await followedChannelIDs()
        return TasteInputs(
            months: stats.months, feedback: feedback.entries, followedChannelIDs: followed,
            channelGenres: channelGenres.genres.mapValues(\.genre), now: now())
    }

    public func taste() async -> TasteProfile {
        TasteProfile.build(await tasteInputs(), calendar: calendar)
    }

    /// Channels of this year's tallies with at least 10 minutes whose genre is missing, or comes
    /// from the rules with a confidence under 0.6: the most watched first, up to `limit`.
    public func channelsNeedingRefinement(limit: Int) -> [ChannelSample] {
        guard limit > 0 else { return [] }
        let recapCalendar = WatchStatsStore.recapCalendar(matching: calendar)
        let thisMonth = WatchStatsStore.monthKey(for: now(), calendar: recapCalendar)
        let yearPrefix = String(thisMonth.prefix(5))  // "yyyy-"
        var seconds: [String: Int] = [:]
        var titles: [String: (month: String, title: String)] = [:]
        for (monthKey, month) in stats.months where monthKey.hasPrefix(yearPrefix) {
            for (channelKey, tally) in month.channels where !channelKey.isEmpty {
                seconds[channelKey, default: 0] += tally.seconds
                // The latest month's name: channels get renamed.
                if !tally.title.isEmpty, monthKey >= titles[channelKey]?.month ?? "" {
                    titles[channelKey] = (monthKey, tally.title)
                }
            }
        }
        let keys = seconds.filter { key, total in
            guard total >= Self.refinementMinimumSeconds else { return false }
            guard let genre = channelGenres.genre(for: key) else { return true }
            return genre.source == .rules && genre.confidence < Self.refinementConfidence
        }
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        .prefix(limit)
        .map(\.key)
        guard !keys.isEmpty else { return [] }

        var recentTitles: [String: [String]] = [:]
        let wanted = Set(keys)
        for entry in history.entries where !entry.video.title.isEmpty {
            let key = entry.video.channelKey
            guard wanted.contains(key), recentTitles[key, default: []].count < Self.sampleTitleCount else { continue }
            recentTitles[key, default: []].append(entry.video.title)
        }
        return keys.map { key in
            ChannelSample(key: key, title: titles[key]?.title ?? "", recentTitles: recentTitles[key] ?? [])
        }
    }

    // MARK: Erasing

    /// "Erase Recap and Taste Data": the statistics, the votes and Not Interested choices, the
    /// channel genres and the cached Recap text. The watch history is kept.
    public func eraseAll() {
        stats.clear()
        feedback.clear()
        channelGenres.clear()
        defaults.removeObject(forKey: Self.recapTextCacheKey)
        profileLog.notice("Erased the Recap and taste data")
        NotificationCenter.default.post(name: .localProfileDidChange, object: self)
    }
}

extension Notification.Name {
    /// Posted by `LocalProfile.eraseAll()`; the object is the profile.
    public static let localProfileDidChange = Notification.Name("com.radiomyme.glasstube.localProfileDidChange")
}
