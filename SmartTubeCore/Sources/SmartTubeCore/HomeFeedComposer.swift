import Foundation

// MARK: - Home feed (tvOS Home screen)
//
// The tvOS Home screen shows a few featured videos and a fixed list of rows. `HomeFeedComposer`
// builds both from the raw feeds in one pure function, so every rule (dedup, the featured mix)
// lives in one place and is unit-tested.

/// The rows of the tvOS Home screen, in display order (Settings lists them in this order too).
public enum HomeRowKind: String, CaseIterable, Codable, Sendable {
    case continueWatching
    /// "Top 10 in <country>": YouTube Music's daily top music videos, ranked (`MusicCharts`).
    case topTen
    case subscriptions
    /// Suggestions from what the user watches on this device (`SuggestionRanker`).
    case forYou
    /// YouTube Music's trending clips in the user's country.
    case trendingMusic
    case shorts
    /// "Because you watch <channel>": up to two rows, one per seed channel.
    case becauseYouWatch
    case playlists
    /// Last: an endless grid that loads more as it scrolls.
    case recommended

    /// Shown in Settings › Home rows.
    public var settingsTitle: String {
        switch self {
        case .continueWatching: return "Continue Watching"
        case .topTen: return "Top 10"
        case .trendingMusic: return "Trending Music"
        case .subscriptions: return "New from Subscriptions"
        case .forYou: return "For You"
        case .shorts: return "Shorts"
        case .becauseYouWatch: return "Because You Watch"
        case .playlists: return "Playlists"
        case .recommended: return "Recommended for You"
        }
    }

    /// Rows that need a signed-in account. Continue Watching doesn't: this device keeps its own
    /// progress.
    var isPersonal: Bool {
        switch self {
        case .playlists: return true
        // Signed out, the newest videos of this device's favorite channels.
        case .continueWatching, .subscriptions, .topTen, .forYou, .trendingMusic, .shorts, .becauseYouWatch,
            .recommended:
            return false
        }
    }
}

public struct FeaturedVideo: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case subscription
        case recommended
    }

    public let video: Video
    public let source: Source

    public init(video: Video, source: Source) {
        self.video = video
        self.source = source
    }
}

public struct HomeRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: HomeRowKind
    /// The kind's title, not localized (`displayTitle` is).
    public let title: String
    /// The channel of a "Because you watch" row; the country of Top 10 (nil: the world's).
    public var titleArgument: String?
    /// A line under the title (a "Because you watch" row's reason, when one was written; what a
    /// chart row lists).
    public var subtitle: String?
    public var videos: [Video]
    public var playlists: [PlaylistInfo]

    public init(
        id: String, kind: HomeRowKind, title: String, titleArgument: String? = nil, subtitle: String? = nil,
        videos: [Video] = [], playlists: [PlaylistInfo] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.titleArgument = titleArgument
        self.subtitle = subtitle
        self.videos = videos
        self.playlists = playlists
    }

    /// The row's header, localized: "Because you watch %@" with the channel, "Top 10 in %@"
    /// with the country, else the kind's title.
    public var displayTitle: String {
        if kind == .topTen {
            guard let titleArgument else { return String(localized: "Top 10 Worldwide") }
            return String(localized: "Top 10 in \(titleArgument)")
        }
        if let titleArgument { return String(localized: "Because you watch \(titleArgument)") }
        return String(localized: String.LocalizationValue(title))
    }
}

public struct HomeFeed: Sendable {
    public var featured: [FeaturedVideo]
    public var rows: [HomeRow]

    public init(featured: [FeaturedVideo] = [], rows: [HomeRow] = []) {
        self.featured = featured
        self.rows = rows
    }
}

public struct HomeFeedInput: Sendable {
    public var subscriptions: [Video]
    public var recommendations: [Video]
    /// The ones among `recommendations` that come from the watch history, not from YouTube's
    /// feed. They load later, so they aren't featured: the featured videos would change.
    public var historyPickIDs: Set<String>
    public var history: [Video]
    public var shorts: [Video]
    public var playlists: [PlaylistInfo]
    public var isSignedIn: Bool
    public var enabledRows: Set<HomeRowKind>
    /// Filters Recommended for You. Not the featured videos, which shouldn't change as more
    /// recommendations load.
    public var recommendedAge: RecommendedAge
    /// Channels whose videos Home leaves out everywhere (`AppSettings.blockedChannels`).
    public var blockedChannelIDs: Set<String>
    /// How many featured videos Home shows (the iPhone has room for one). Videos not featured
    /// stay in their rows.
    public var featuredCount: Int
    /// `SuggestionRanker`'s rows.
    public var forYou: [Video]
    public var becauseRows: [BecauseRow]
    /// A "Because you watch" row's subtitle by row ID (`BecauseRow.rowID`).
    public var becauseSubtitles: [String: String]
    /// Not Interested on this device: left out of every row but Continue Watching (a video
    /// started here stays there to finish).
    public var notInterestedVideoIDs: Set<String>
    /// Disliked on this device: left out of the suggestions alone (For You, "Because you watch",
    /// Recommended and the featured videos). Subscriptions and Continue Watching keep them: a
    /// signed-in dislike is the account's vote, not a wish to hide the video.
    public var dislikedVideoIDs: Set<String>
    /// YouTube Music's daily chart, in rank order (Top 10 shows its first ten).
    public var topChart: [Video]
    /// YouTube Music's trending clips.
    public var trendingMusic: [Video]
    /// The charts' country, named in the app's language; nil for the world's charts.
    public var chartRegionName: String?

    public init(
        subscriptions: [Video] = [],
        recommendations: [Video] = [],
        historyPickIDs: Set<String> = [],
        history: [Video] = [],
        shorts: [Video] = [],
        playlists: [PlaylistInfo] = [],
        isSignedIn: Bool,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases),
        recommendedAge: RecommendedAge = .anyTime,
        blockedChannelIDs: Set<String> = [],
        featuredCount: Int = HomeFeedComposer.maxFeaturedCount,
        forYou: [Video] = [],
        becauseRows: [BecauseRow] = [],
        becauseSubtitles: [String: String] = [:],
        notInterestedVideoIDs: Set<String> = [],
        dislikedVideoIDs: Set<String> = [],
        topChart: [Video] = [],
        trendingMusic: [Video] = [],
        chartRegionName: String? = nil
    ) {
        self.subscriptions = subscriptions
        self.recommendations = recommendations
        self.historyPickIDs = historyPickIDs
        self.history = history
        self.shorts = shorts
        self.playlists = playlists
        self.isSignedIn = isSignedIn
        self.enabledRows = enabledRows
        self.recommendedAge = recommendedAge
        self.blockedChannelIDs = blockedChannelIDs
        self.featuredCount = featuredCount
        self.forYou = forYou
        self.becauseRows = becauseRows
        self.becauseSubtitles = becauseSubtitles
        self.notInterestedVideoIDs = notInterestedVideoIDs
        self.dislikedVideoIDs = dislikedVideoIDs
        self.topChart = topChart
        self.trendingMusic = trendingMusic
        self.chartRegionName = chartRegionName
    }
}

public enum HomeFeedComposer {
    /// How many featured videos, and the subscription/recommendation pattern they follow.
    static let featuredPattern: [FeaturedVideo.Source] = [
        .subscription, .recommended, .subscription, .recommended, .subscription,
    ]
    /// The most featured videos Home can ask for (`HomeFeedInput.featuredCount`).
    public static var maxFeaturedCount: Int { featuredPattern.count }
    /// Continue Watching: started but not finished.
    static let continueWatchingRange: ClosedRange<Double> = 0.05...0.95
    /// This much of a long video counts as started even under 5 % (5 % of a 3-hour video is
    /// 9 minutes).
    static let continueWatchingMinimumTime: TimeInterval = 60
    /// A "Because you watch" row left with fewer videos (the others show in rows above) is dropped.
    static let becauseMinimumShown = 4
    /// Trending Music left with fewer videos (the others show in rows above) is dropped.
    static let trendingMinimumShown = 4

    /// Started and not finished: 5–95 % watched, or at least `continueWatchingMinimumTime` of
    /// a long video.
    static func isInProgress(_ video: Video) -> Bool {
        guard let progress = video.watchProgress, progress <= continueWatchingRange.upperBound else { return false }
        if progress >= continueWatchingRange.lowerBound { return true }
        guard let duration = video.duration, duration > 0 else { return false }
        return progress * duration >= continueWatchingMinimumTime
    }
    public static let watchLaterPlaylistID = "WL"

    public static func compose(_ input: HomeFeedInput) -> HomeFeed {
        let input = removingHidden(input)
        var seen = Set<String>()
        /// The videos not shown yet, each once.
        func unseen(_ videos: [Video]) -> [Video] {
            var shown = seen
            return videos.filter { shown.insert($0.id).inserted }
        }

        let signedIn = input.isSignedIn
        // Newest first, like Library › Subscriptions: YouTube's TV feed mixes ages
        // ("4 hours ago, 3 days ago, 1 day ago"). Undated videos keep their place at the end.
        // Signed out, the subscriptions are this device's favorite channels.
        let subscriptionVideos = input.subscriptions.filter { !$0.isShort }.enumerated()
            .sorted { a, b in
                let (da, db) = (a.element.publishedAt ?? .distantPast, b.element.publishedAt ?? .distantPast)
                return da != db ? da > db : a.offset < b.offset
            }
            .map(\.element)
        // Like YouTube's home: subscribed channels too (Subscriptions has the newest uploads;
        // `take` keeps a video in one row only). Finished videos aren't recommended again.
        let recommendedVideos = input.recommendations.filter { !$0.isShort && !$0.isFinishedRemotely }

        // Featured: new (unstarted) uploads and recommendations, interleaved; one source fills
        // the other's slots when it runs short.
        var newUploads = subscriptionVideos.filter {
            ($0.watchProgress ?? 0) < continueWatchingRange.lowerBound && !isInProgress($0)
                && !input.dislikedVideoIDs.contains($0.id)
        }[...]
        var picks = recommendedVideos.filter { !input.historyPickIDs.contains($0.id) }[...]
        var featured: [FeaturedVideo] = []
        for wanted in featuredPattern.prefix(max(input.featuredCount, 0)) {
            let order: [FeaturedVideo.Source] =
                wanted == .subscription ? [.subscription, .recommended] : [.recommended, .subscription]
            for source in order {
                let candidate =
                    source == .subscription
                    ? popUnseen(&newUploads, seen: seen) : popUnseen(&picks, seen: seen)
                if let candidate {
                    seen.insert(candidate.id)
                    featured.append(FeaturedVideo(video: candidate, source: source))
                    break
                }
            }
        }

        var rows: [HomeRow] = []
        /// Adds the row with the videos not shown yet, when at least `minimum` are left. A
        /// ranked row keeps every video (a rank must not go missing), shown above or not.
        func add(
            _ kind: HomeRowKind, title: String, videos: [Video], evenIfEmpty: Bool = false,
            because: BecauseRow? = nil, minimum: Int = 1, ranked: Bool = false,
            titleArgument: String? = nil, subtitle: String? = nil
        ) {
            guard input.enabledRows.contains(kind), signedIn || !kind.isPersonal else { return }
            let kept = ranked ? videos : unseen(videos)
            guard evenIfEmpty || kept.count >= minimum else { return }
            seen.formUnion(kept.map(\.id))
            let id = because?.rowID ?? kind.rawValue
            rows.append(
                HomeRow(
                    id: id, kind: kind, title: title, titleArgument: because?.channelTitle ?? titleArgument,
                    subtitle: because.flatMap { input.becauseSubtitles[$0.rowID] } ?? subtitle, videos: kept))
        }

        add(
            .continueWatching, title: HomeRowKind.continueWatching.settingsTitle,
            videos: input.history.filter {
                !$0.isShort && isInProgress($0)
            })
        add(
            .topTen, title: HomeRowKind.topTen.settingsTitle,
            videos: Array(uniqued(input.topChart.filter { !$0.isShort }).prefix(MusicCharts.topCount)), ranked: true,
            titleArgument: input.chartRegionName,
            subtitle: String(localized: "Today's most-played music videos on YouTube"))
        add(
            .subscriptions, title: signedIn ? HomeRowKind.subscriptions.settingsTitle : "New from Favorites",
            videos: subscriptionVideos)
        add(.forYou, title: HomeRowKind.forYou.settingsTitle, videos: input.forYou.filter { !$0.isShort })
        add(
            .trendingMusic, title: HomeRowKind.trendingMusic.settingsTitle,
            videos: Array(input.trendingMusic.filter { !$0.isShort }.prefix(MusicCharts.trendingCount)),
            minimum: trendingMinimumShown,
            subtitle: String(localized: "The music videos rising fastest on YouTube"))
        add(
            .shorts, title: HomeRowKind.shorts.settingsTitle,
            videos: input.shorts + input.subscriptions.filter(\.isShort))
        for row in input.becauseRows {
            add(
                .becauseYouWatch, title: HomeRowKind.becauseYouWatch.settingsTitle,
                videos: row.videos.filter { !$0.isShort }, because: row, minimum: becauseMinimumShown)
        }

        if input.enabledRows.contains(.playlists), signedIn, !input.playlists.isEmpty {
            let playlists =
                input.playlists.filter { $0.id == watchLaterPlaylistID }
                + input.playlists.filter { $0.id != watchLaterPlaylistID }
            rows.append(
                HomeRow(
                    id: HomeRowKind.playlists.rawValue, kind: .playlists,
                    title: HomeRowKind.playlists.settingsTitle, playlists: playlists))
        }

        // The row's header has the age filter's button, so filtering everything out keeps the row.
        add(
            .recommended, title: HomeRowKind.recommended.settingsTitle,
            videos: recommendedVideos.filter(input.recommendedAge.includes),
            evenIfEmpty: input.recommendedAge != .anyTime && !recommendedVideos.isEmpty)

        return HomeFeed(featured: featured, rows: rows)
    }

    /// The input without blocked channels' videos in every list, without Not Interested videos
    /// but in Continue Watching, and without disliked videos in the suggestions.
    private static func removingHidden(_ input: HomeFeedInput) -> HomeFeedInput {
        var input = input
        let blocked = input.blockedChannelIDs
        let notInterested = input.notInterestedVideoIDs
        let unsuggested = notInterested.union(input.dislikedVideoIDs)
        func kept(_ videos: [Video], hiding hidden: Set<String>) -> [Video] {
            let visible = videos.excludingChannels(blocked)
            return hidden.isEmpty ? visible : visible.filter { !hidden.contains($0.id) }
        }
        input.subscriptions = kept(input.subscriptions, hiding: notInterested)
        input.recommendations = kept(input.recommendations, hiding: unsuggested)
        input.history = kept(input.history, hiding: [])
        input.shorts = kept(input.shorts, hiding: notInterested)
        input.forYou = kept(input.forYou, hiding: unsuggested)
        input.topChart = kept(input.topChart, hiding: notInterested)
        input.trendingMusic = kept(input.trendingMusic, hiding: notInterested)
        for index in input.becauseRows.indices {
            input.becauseRows[index].videos = kept(input.becauseRows[index].videos, hiding: unsuggested)
        }
        return input
    }

    /// The lists' videos taking turns (the first of each, then the second of each, …), each
    /// video once.
    static func interleaved(_ lists: [[Video]]) -> [Video] {
        var seen = Set<String>()
        var queues = lists.map { $0[...] }
        var result: [Video] = []
        while queues.contains(where: { !$0.isEmpty }) {
            for index in queues.indices {
                guard let video = popUnseen(&queues[index], seen: seen) else { continue }
                seen.insert(video.id)
                result.append(video)
            }
        }
        return result
    }

    /// Each video once, in order.
    private static func uniqued(_ videos: [Video]) -> [Video] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.id).inserted }
    }

    private static func popUnseen(_ queue: inout ArraySlice<Video>, seen: Set<String>) -> Video? {
        while let candidate = queue.popFirst() {
            if !seen.contains(candidate.id) { return candidate }
        }
        return nil
    }
}
