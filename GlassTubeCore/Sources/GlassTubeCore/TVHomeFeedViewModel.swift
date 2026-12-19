import Foundation
import Observation
import os

private let tvHomeLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - TVHomeFeedViewModel
//
// Loads the feeds behind the tvOS Home screen and publishes the composed `HomeFeed`.
// Subscriptions, YouTube's recommendations and the watch history come first (first paint);
// Shorts, playlists and the suggestions from the watch history (For You, "Because you watch",
// and picks mixed into Recommended: `+Suggestions.swift`) follow. The previous feed stays on
// screen during a refresh until the new first paint is ready. Hiding and other notifications:
// `+Hiding.swift`; Top 10 and Trending Music, YouTube Music's charts: `+Charts.swift`.

@MainActor
@Observable
public final class TVHomeFeedViewModel {

    public private(set) var feed = HomeFeed()
    public private(set) var isLoading = false
    /// The last time a load finished its first paint.
    public private(set) var loadedAt: Date?
    /// The rows whose request failed at the last load: Home shows a Try Again card in their
    /// place instead of leaving them out without a word.
    public internal(set) var failedRows: Set<HomeRowKind> = []
    /// The rows being loaded again (`retry`).
    public private(set) var retryingRows: Set<HomeRowKind> = []
    /// A load is still under way, up to Recommended's last page: an empty Recommended may
    /// still fill.
    public private(set) var isFillingRecommended = false
    /// Setting these recomposes the feed only when the value changes: a recompose redraws Home.
    public var enabledRows: Set<HomeRowKind> {
        didSet {
            guard enabledRows != oldValue else { return }
            recompose()
            loadChartsIfTurnedOn(wasWanted: !oldValue.isDisjoint(with: [.topTen, .trendingMusic]))
        }
    }
    public var hideShorts: Bool { didSet { if hideShorts != oldValue { recompose() } } }
    /// Channels left out of Home (`AppSettings.blockedChannels`).
    public var blockedChannelIDs: Set<String> = [] {
        didSet { if blockedChannelIDs != oldValue { recompose() } }
    }
    /// How many featured videos to pick (`HomeFeedInput.featuredCount`): 5 on Apple TV, 1 on
    /// iPhone. The others stay in their rows.
    public var featuredCount = HomeFeedComposer.maxFeaturedCount {
        didSet { if featuredCount != oldValue { recompose() } }
    }
    /// How old the videos in Recommended for You may be.
    public var recommendedAge = RecommendedAge.anyTime {
        didSet {
            guard recommendedAge != oldValue else { return }
            recompose()
            // A load under way fills Recommended itself.
            guard loadedAt != nil, !isLoading else { return }
            Task { await fillRecommendations() }
        }
    }

    /// Recommended for You is paged until this many videos show, at most
    /// `maxRecommendationPages` pages.
    static let recommendedTarget = 20
    static let maxRecommendationPages = 3
    /// One "load more" fetches until this many more Recommended videos show (two grid
    /// lines), at most `maxFetchesPerLoad` requests.
    static let loadMoreTarget = 8
    static let maxFetchesPerLoad = 10
    /// Popular this week (YouTube has no Trending page any more): each topic is searched,
    /// sorted by views. Signed out with no feed, Recommended starts with these; otherwise they are
    /// only used once related videos of the recommendations run out.
    nonisolated static let trendingTopics = ["music", "gaming", "news", "sports", "comedy", "movies", "science"]

    struct Sources {
        var subscriptions: [Video] = []
        /// What Recommended shows, only ever added to at the end so cards don't move.
        var recommendations: [Video] = []
        /// The ones among `recommendations` that were `historyPicks`.
        var historyPickIDs: Set<String> = []
        /// Related videos of the watch history, still to be mixed into `recommendations`.
        var historyPicks: ArraySlice<Video> = []
        /// This device's history merged with the account's (`merging`).
        var history: [Video] = []
        /// The account's history alone, to merge this device's again when it changes.
        var accountHistory: [Video] = []
        var shorts: [Video] = []
        var playlists: [PlaylistInfo] = []
        /// `SuggestionRanker`'s rows, and the "Because you watch" subtitles by row ID.
        var forYou: [Video] = []
        var becauseRows: [BecauseRow] = []
        var becauseSubtitles: [String: String] = [:]
        /// YouTube Music's daily chart and trending clips (`+Charts.swift`), and their region.
        var topChart: [Video] = []
        var trendingMusic: [Video] = []
        var chartRegion: String?
    }

    /// The region whose charts Top 10 and Trending Music show (`MusicCharts.requestRegion`).
    public var musicChartRegion = MusicCharts.requestRegion()
    /// The chart playlists per region, for a day.
    @ObservationIgnored var chartCache: MusicChartCache
    /// The last complete chart load, reused for `chartVideosLifetime`.
    @ObservationIgnored var chartMemo: ChartVideos?

    /// Learn from what is watched on this device: For You and "Because you watch" rows
    /// (`AppSettings.personalizationEnabled`). Off, Recommended mixes in related videos of the
    /// latest watched videos only, and only signed in.
    public var usesLocalProfile = true {
        didSet { if usesLocalProfile != oldValue { forgetSuggestions() } }
    }
    /// Watch History is on (`AppSettings.historyState`). Off, no video of this device's history
    /// seeds a related-video request, whatever `usesLocalProfile` says.
    public var historyEnabled = true {
        didSet { if historyEnabled != oldValue { forgetSuggestions() } }
    }
    /// Writes the "Because you watch" subtitles (on-device intelligence), by row ID
    /// (`BecauseRow.rowID`). Rows without one show none.
    @ObservationIgnored public var becauseLineWriter: (@MainActor ([BecauseRow]) async -> [String: String])?

    let api: any InnerTubeAPIProtocol
    /// The device's taste, history seconds and votes.
    @ObservationIgnored let profile: LocalProfile
    /// Related videos already at hand (the player's preload cache), before any request.
    @ObservationIgnored let relatedLookup: @Sendable (String) async -> [Video]?
    @ObservationIgnored let now: () -> Date
    /// Related videos fetched per seed video ID, and when: reused for `relatedMemoLifetime`.
    @ObservationIgnored var relatedMemo: [String: (fetchedAt: Date, videos: [Video])] = [:]
    /// The "Because you watch" subtitles written so far, by row ID, for the app's lifetime.
    @ObservationIgnored var becauseSubtitleCache: [String: String] = [:]
    /// Bumped each time the written subtitles are forgotten: a write still running then keeps
    /// none of its lines (`writeBecauseSubtitles`).
    @ObservationIgnored var subtitleWriterEpoch = 0
    /// Bumped when this device's history is cleared: suggestions built from it meanwhile drop
    /// their "Because you watch" rows.
    @ObservationIgnored var historyClears = 0
    /// Videos started on this device, newest first, with their progress here. YouTube doesn't
    /// reliably credit the app's playback to the account's history, so Continue Watching
    /// starts with these.
    private let localHistory: @MainActor () async -> [Video]
    var hasAuthToken = false
    private var authToken: String?
    /// The last load's signed-in requests failed (e.g. an expired token after the TV slept).
    private var lastLoadFailed = false
    var sources = Sources()
    private var recommendationsToken: String?
    /// Videos whose related videos already went into Recommended. YouTube's TV feed ends after
    /// a page or two; Recommended then continues with the remaining `historyPicks`, then with
    /// related videos of the recommendations themselves.
    private var usedRelatedSeeds = Set<String>()
    /// The next of `trendingTopics` to fetch.
    private var nextTrendingTopic = 0
    private var isLoadingMoreRecommended = false
    private var loadTask: Task<Void, Never>?
    /// Bumped by every `load()`. Work started for an earlier load (a Recommended page, Continue
    /// Watching, a subscription refetch) checks it after each request and drops its answer:
    /// it may carry an old continuation token or the previous account's videos.
    private(set) var loadGeneration = 0
    var observerTasks: [Task<Void, Never>] = []
    /// `refresh()` calls waiting for the next first paint.
    private var firstPaintWaiters: [CheckedContinuation<Void, Never>] = []
    /// This device's history was cleared during a load, which may have read it before: the
    /// load merges it again after its first paint.
    private var localHistoryClearedWhileLoading = false

    public init(
        api: any InnerTubeAPIProtocol,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases),
        hideShorts: Bool = false,
        localHistory: @escaping @MainActor () async -> [Video] = TVHomeFeedViewModel.deviceHistory,
        profile: LocalProfile? = nil,
        relatedLookup: @escaping @Sendable (String) async -> [Video]? = TVHomeFeedViewModel.preloadedRelated,
        now: @escaping () -> Date = Date.init,
        chartDefaults: UserDefaults? = nil
    ) {
        self.api = api
        chartCache = MusicChartCache(defaults: chartDefaults)
        self.localHistory = localHistory
        self.profile = profile ?? .shared
        self.relatedLookup = relatedLookup
        self.now = now
        self.enabledRows = enabledRows
        self.hideShorts = hideShorts
        observeFeedHideNotifications()
    }

    // MARK: - Loading

    /// Signs in or out; reloads when the signed-in state changes, and on a token refresh
    /// after a load that failed (the old token had expired). The first load starts here, unless
    /// it runs already: a screen showing again must not start it over.
    public func updateAuthToken(_ token: String?) async {
        let wasSignedIn = hasAuthToken
        let tokenChanged = token != authToken
        hasAuthToken = token != nil
        authToken = token
        await api.setAuthToken(token)
        let firstLoad = loadedAt == nil && !isLoading
        // The account's history fed the suggestions: they wait for the new one.
        if hasAuthToken != wasSignedIn { dropSuggestionRows() }
        if hasAuthToken != wasSignedIn || firstLoad || (tokenChanged && lastLoadFailed) { load() }
    }

    /// Pull to refresh: reloads, and returns once the new feed shows (its first paint), so the
    /// spinner stays until then.
    public func refresh() async {
        load()
        await withCheckedContinuation { firstPaintWaiters.append($0) }
    }

    private func resumeFirstPaintWaiters() {
        let waiters = firstPaintWaiters
        firstPaintWaiters = []
        waiters.forEach { $0.resume() }
    }

    public func load() {
        loadTask?.cancel()
        loadGeneration += 1
        // A page still loading for the previous feed must not hold up this one's.
        isLoadingMoreRecommended = false
        isLoading = true
        isFillingRecommended = true
        localHistoryClearedWhileLoading = false
        let generation = loadGeneration
        let signedIn = hasAuthToken
        let api = self.api
        loadTask = Task {
            defer { if generation == loadGeneration { isFillingRecommended = false } }
            // First paint: subscriptions, recommendations, watch history (what was watched
            // isn't recommended).
            // Signed out, the channels starred on this device stand in for subscriptions.
            async let subscriptions = signedIn ? Self.subscriptions(api) : Self.favorites(api)
            async let accountHistory = signedIn ? Self.history(api) : [Video]?.some([])
            async let recommendations = Self.recommendations(api, token: nil, trendingTopic: Self.trendingTopics[0])
            async let shorts = Self.shorts(api)
            async let charts = fetchCharts()
            // Signed out too: what was watched on this device isn't recommended either.
            let localVideos = await localHistory()
            let (subsResult, watchedResult, recs) = await (subscriptions, accountHistory, recommendations)
            guard !Task.isCancelled else { return }
            let subs = subsResult ?? []
            let watched = watchedResult ?? []
            lastLoadFailed = signedIn && subsResult == nil
            var failed: Set<HomeRowKind> = []
            if signedIn, subsResult == nil { failed.insert(.subscriptions) }
            if signedIn, watchedResult == nil { failed.insert(.continueWatching) }
            if recs.failed { failed.insert(.recommended) }
            failedRows = failed
            retryingRows = []
            var next = Sources()
            next.subscriptions = subs
            next.accountHistory = watched
            next.history = Self.merging(local: localVideos, account: watched)
            // This device's suggestions stay put until this load's own replace them (a refresh
            // must not take the row under focus away), less what was watched since.
            let historyIDs = Set(next.history.map(\.id))
            next.forYou = sources.forYou.filter { !historyIDs.contains($0.id) }
            next.becauseRows = sources.becauseRows
            next.becauseSubtitles = sources.becauseSubtitles
            (next.topChart, next.trendingMusic, next.chartRegion) = (
                sources.topChart, sources.trendingMusic, sources.chartRegion
            )
            recommendationsToken = recs.token
            usedRelatedSeeds = []
            nextTrendingTopic = recs.usedTrending ? 1 : 0
            sources = next
            appendRecommendations(recs.videos)
            recompose()
            isLoading = false
            loadedAt = Date()
            resumeFirstPaintWaiters()
            if localHistoryClearedWhileLoading {
                localHistoryClearedWhileLoading = false
                await mergeLocalHistory(generation: generation)
            }
            let newestSubs = subs.prefix(3).map { $0.publishedTimeText ?? "?" }.joined(separator: ", ")
            tvHomeLog.notice(
                "first paint: subs=\(subs.count) (newest: \(newestSubs, privacy: .public)) recs=\(recs.videos.count) history=\(self.sources.history.count) failed=\(self.lastLoadFailed)"
            )

            let shortsResult = await shorts
            guard !Task.isCancelled else { return }
            sources.shorts = shortsResult ?? []
            if shortsResult == nil { failedRows.insert(.shorts) }
            applyCharts(await charts)
            recompose()

            async let playlists: [PlaylistInfo]? = signedIn ? Self.playlists(api) : nil
            let suggestions = await buildSuggestions(generation: generation, signedIn: signedIn)
            let userPlaylists = await playlists
            guard !Task.isCancelled, generation == loadGeneration else { return }
            // Mixed into what is already there, once: from here on cards stay put.
            let shown = sources.recommendations
            sources.recommendations = []
            sources.historyPicks = suggestions.leftovers[...]
            sources.forYou = suggestions.forYou
            sources.becauseRows = suggestions.because
            appendRecommendations(shown)
            sources.playlists = userPlaylists ?? []
            if signedIn, userPlaylists == nil { failedRows.insert(.playlists) }
            recompose()
            // Written text may take seconds (on-device intelligence): Recommended doesn't wait.
            Task { await writeBecauseSubtitles(generation: generation) }
            await fillRecommendations()
        }
    }

    /// Loads one failed row again, leaving the others as they are. Recommended reloads the whole
    /// feed: the featured videos come from it too.
    public func retry(_ kind: HomeRowKind) {
        guard failedRows.contains(kind), !retryingRows.contains(kind) else { return }
        if kind == .recommended {
            load()
            return
        }
        retryingRows.insert(kind)
        let api = self.api
        let generation = loadGeneration
        Task {
            var succeeded = false
            switch kind {
            case .subscriptions:
                if let videos = await Self.subscriptions(api), generation == loadGeneration {
                    sources.subscriptions = videos
                    lastLoadFailed = false
                    succeeded = true
                }
            case .continueWatching:
                if let videos = await Self.history(api), generation == loadGeneration {
                    sources.accountHistory = videos
                    sources.history = Self.merging(local: await localHistory(), account: videos)
                    succeeded = true
                }
            case .shorts:
                if let videos = await Self.shorts(api), generation == loadGeneration {
                    sources.shorts = videos
                    succeeded = true
                }
            case .playlists:
                if let lists = await Self.playlists(api), generation == loadGeneration {
                    sources.playlists = lists
                    succeeded = true
                }
            case .topTen, .trendingMusic:
                if let charts = await fetchCharts(), generation == loadGeneration {
                    applyCharts(charts)
                    succeeded = !charts.failed
                }
            case .recommended, .forYou, .becauseYouWatch:
                break
            }
            guard generation == loadGeneration else { return }
            retryingRows.remove(kind)
            if succeeded { failedRows.remove(kind) }
            recompose()
        }
    }

    /// Reloads when the last load is older than `threshold` (default 15 min). The first
    /// load belongs to `updateAuthToken`, which knows whether the user is signed in.
    public func refreshIfStale(threshold: TimeInterval = 15 * 60) {
        guard !isLoading, let loadedAt else { return }
        if Date().timeIntervalSince(loadedAt) > threshold { load() }
    }

    /// Updates Continue Watching after a video was watched (back from the player): this
    /// device's progress first, then, signed in, the account's history again.
    public func refreshContinueWatching() {
        guard loadedAt != nil else { return }
        let api = self.api
        let generation = loadGeneration
        let signedIn = hasAuthToken
        Task {
            await mergeLocalHistory(generation: generation)
            guard signedIn else { return }
            if let account = await Self.history(api), !account.isEmpty, generation == loadGeneration {
                sources.accountHistory = account
            }
            // Read again: the player saves the final position as it closes, which can land
            // after the first read.
            await mergeLocalHistory(generation: generation)
        }
    }

    /// Settings › Clear Watch History: this device's videos leave Continue Watching at once;
    /// the account's stay.
    func localHistoryDidClear() {
        if isLoading { localHistoryClearedWhileLoading = true }
        guard loadedAt != nil else { return }
        let generation = loadGeneration
        Task { await mergeLocalHistory(generation: generation) }
    }

    /// Reads this device's history again and merges it with the account's.
    private func mergeLocalHistory(generation: Int) async {
        let local = await localHistory()
        guard generation == loadGeneration else { return }
        sources.history = Self.merging(local: local, account: sources.accountHistory)
        recompose()
    }

    /// This device's history first (newest first), then the account's videos not in it. A
    /// video's progress on this device wins: the account's lags behind or is missing.
    nonisolated static func merging(local: [Video], account: [Video]) -> [Video] {
        let localIDs = Set(local.map(\.id))
        let accountByID = Dictionary(account.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = local.map { video in
            guard let fromAccount = accountByID[video.id] else { return video }
            var merged = fromAccount
            merged.watchProgress = video.watchProgress ?? fromAccount.watchProgress
            return merged
        }
        return merged + account.filter { !localIDs.contains($0.id) }
    }

    /// The default `localHistory`: `LocalWatchHistoryStore`'s videos with their saved
    /// progress from `VideoStateStore` (1 when finished here, nil when none is saved).
    public static func deviceHistory() async -> [Video] {
        var videos: [Video] = []
        for entry in LocalWatchHistoryStore.shared.entries.prefix(localHistoryLimit) {
            var video = entry.video
            video.watchProgress = await VideoStateStore.shared.state(for: video.id)?.watchedFraction
            videos.append(video)
        }
        return videos
    }

    /// How many of this device's recent videos Continue Watching looks at.
    static let localHistoryLimit = 50

    /// Called when the Recommended row nears its end.
    public func loadMoreRecommended() {
        // While a load replaces the feed, a page of the old one would mix into the new one.
        guard !isLoadingMoreRecommended, !isLoading, hasMoreRecommendations else { return }
        Task { await loadNextRecommendationPage() }
    }

    private var hasMoreRecommendations: Bool {
        recommendationsToken != nil || !sources.historyPicks.isEmpty || nextRelatedSeed() != nil
            || nextTrendingTopic < Self.trendingTopics.count
    }

    private var visibleRecommendedCount: Int { feed.rows.first { $0.kind == .recommended }?.videos.count ?? 0 }

    /// The next recommendation to fetch related videos for.
    private func nextRelatedSeed() -> Video? {
        sources.recommendations.first {
            !$0.isShort && !usedRelatedSeeds.contains($0.id)
        }
    }

    public func cancel() {
        loadTask?.cancel()
        observerTasks.forEach { $0.cancel() }
        isFillingRecommended = false
        resumeFirstPaintWaiters()
    }

    // MARK: - Composition

    func recompose() {
        var rows = enabledRows
        if hideShorts { rows.remove(.shorts) }
        feed = HomeFeedComposer.compose(
            HomeFeedInput(
                subscriptions: sources.subscriptions,
                recommendations: sources.recommendations,
                historyPickIDs: sources.historyPickIDs,
                history: sources.history,
                shorts: hideShorts ? [] : sources.shorts,
                playlists: sources.playlists,
                isSignedIn: hasAuthToken,
                enabledRows: rows,
                recommendedAge: recommendedAge,
                blockedChannelIDs: blockedChannelIDs,
                featuredCount: featuredCount,
                forYou: sources.forYou,
                becauseRows: sources.becauseRows,
                becauseSubtitles: sources.becauseSubtitles,
                notInterestedVideoIDs: profile.feedback.notInterestedVideoIDs,
                dislikedVideoIDs: profile.feedback.dislikedVideoIDs,
                topChart: sources.topChart,
                trendingMusic: sources.trendingMusic,
                chartRegionName: sources.chartRegion.flatMap { MusicCharts.regionName($0) }))
    }

    /// Adds new videos (no Shorts, nothing already watched or there) to Recommended, a watch
    /// history pick after each.
    func appendRecommendations(_ videos: [Video]) {
        var known = Set((sources.recommendations + sources.history).map(\.id))
        for video in videos.filter({ !$0.isShort && known.insert($0.id).inserted }) {
            sources.recommendations.append(video)
            appendHistoryPick(known: &known)
        }
    }

    /// Adds the next watch history pick that isn't `known` to Recommended and returns it.
    @discardableResult
    private func appendHistoryPick(known: inout Set<String>) -> Video? {
        while let pick = sources.historyPicks.popFirst() {
            guard known.insert(pick.id).inserted else { continue }
            sources.recommendations.append(pick)
            sources.historyPickIDs.insert(pick.id)
            return pick
        }
        return nil
    }

    /// Pages recommendations until enough show. An age filter can need more than YouTube's feed
    /// and the watch history picks.
    private func fillRecommendations() async {
        let generation = loadGeneration
        var pages = 1
        while pages < Self.maxRecommendationPages, generation == loadGeneration,
            recommendationsToken != nil || !sources.historyPicks.isEmpty
                || (recommendedAge != .anyTime && hasMoreRecommendations),
            !Task.isCancelled
        {
            guard visibleRecommendedCount < Self.recommendedTarget else { return }
            await loadNextRecommendationPage()
            pages += 1
        }
    }

    /// Fetches until two more grid lines show: YouTube's next page while there is one, then
    /// the watch history picks, then related videos. A fetch whose videos are all filtered out
    /// doesn't end paging (no new card would appear to ask for more).
    private func loadNextRecommendationPage() async {
        guard !isLoadingMoreRecommended else { return }
        isLoadingMoreRecommended = true
        let generation = loadGeneration
        // A newer load has reset the flag and may have set it again for its own page.
        defer { if generation == loadGeneration { isLoadingMoreRecommended = false } }
        let before = visibleRecommendedCount
        for _ in 0..<Self.maxFetchesPerLoad where !Task.isCancelled {
            let videos: [Video]
            let source: String
            let hasTrending = nextTrendingTopic < Self.trendingTopics.count
            if let token = recommendationsToken {
                let page = await Self.recommendations(api, token: token, trendingTopic: nil)
                guard generation == loadGeneration else { return }
                recommendationsToken = page.token
                videos = page.videos
                source = "feed page"
            } else if !sources.historyPicks.isEmpty {
                var known = Set((sources.recommendations + sources.history).map(\.id))
                var shown = 0
                while shown < Self.loadMoreTarget, let pick = appendHistoryPick(known: &known) {
                    if recommendedAge.includes(pick) { shown += 1 }
                }
                videos = []
                source = "watch history"
            } else if let seed = nextRelatedSeed() {
                // Related videos of the recommendations come first: they follow the viewer's
                // taste. Trending (most viewed this week, worldwide) is only a last resort.
                usedRelatedSeeds.insert(seed.id)
                let related = (try? await api.fetchNextInfo(videoId: seed.id).relatedVideos) ?? []
                guard generation == loadGeneration else { return }
                videos = related
                source = "related"
            } else if hasTrending {
                let topic = Self.trendingTopics[nextTrendingTopic]
                nextTrendingTopic += 1
                let trending = await Self.trending(api, topic: topic)
                guard generation == loadGeneration else { return }
                videos = trending
                source = "trending \(topic)"
            } else {
                break
            }
            appendRecommendations(videos)
            recompose()
            tvHomeLog.notice(
                "recommendations \(source, privacy: .public): \(videos.count) videos, visible=\(self.visibleRecommendedCount)"
            )
            if visibleRecommendedCount >= before + Self.loadMoreTarget { break }
        }
    }
}
