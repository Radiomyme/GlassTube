import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - TVHomeFeedViewModelTests

@Suite("tvOS Home feed view model")
@MainActor
struct TVHomeFeedViewModelTests {

    private func video(
        _ id: String, channel: String = "other", short: Bool = false, progress: Double? = nil
    )
        -> Video
    {
        Video(
            id: id, title: id, channelTitle: channel, channelId: channel, isShort: short, watchProgress: progress)
    }

    /// The mock answers synchronously, so yielding lets every queued task finish.
    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    private func signedInMock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: (1...6).map { video("s\($0)", channel: "sub") })
        mock.homeRowsResult = [
            VideoGroup(title: "Home", videos: [video("r-sub", channel: "sub")] + (1...6).map { video("r\($0)") })
        ]
        mock.channelsResult = [Channel(id: "sub", title: "Sub")]
        mock.shortsResult = VideoGroup(title: "Shorts", videos: [video("x1", short: true)])
        mock.historyResult = VideoGroup(title: "History", videos: [video("h1", progress: 0.5)])
        mock.relatedResults = ["h1": [video("rel1"), video("rel-sub", channel: "sub")]]
        mock.playlistsResult = [PlaylistInfo(id: "WL", title: "Watch Later")]
        return mock
    }

    @Test("Signed in: every row appears, Recommended last and with subscribed channels too")
    func signedInRows() async {
        let mock = signedInMock()
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        #expect(
            vm.feed.rows.map(\.kind) == [
                .continueWatching, .subscriptions, .shorts, .playlists, .recommended,
            ])
        let shown = vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(shown.contains("r-sub"))
        #expect(shown.contains("rel-sub"))
        #expect(vm.feed.featured.count == 5)
        #expect(vm.loadedAt != nil)
    }

    @Test("Signed out: no account requests; this device's Continue Watching, Shorts and recommendations")
    func signedOut() async {
        let mock = signedInMock()
        let vm = makeHomeViewModel(api: mock, localHistory: { [self.video("dev1", progress: 0.5)] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.feed.rows.contains { $0.kind == .shorts } }

        let methods = Set(mock.calls.map(\.method))
        #expect(!methods.contains("fetchSubscriptions"))
        #expect(!methods.contains("fetchHistory"))
        #expect(!methods.contains("fetchUserPlaylists"))
        #expect(vm.feed.rows.map(\.kind) == [.continueWatching, .shorts, .recommended])
        #expect(vm.feed.rows.first?.videos.map(\.id) == ["dev1"])
    }

    @Test("Signed out: videos watched on this device aren't recommended")
    func signedOutLeavesOutWatched() async {
        let vm = makeHomeViewModel(api: signedInMock(), localHistory: { [self.video("r2")] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.feed.rows.contains { $0.kind == .shorts } }

        let ids = vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(ids.contains("r1"))
        #expect(!ids.contains("r2"))
        #expect(!vm.feed.rows.contains { $0.kind == .continueWatching })
    }

    @Test("Hide Shorts removes the Shorts row")
    func hideShorts() async {
        let vm = makeHomeViewModel(api: signedInMock(), hideShorts: true)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        #expect(!vm.feed.rows.contains { $0.kind == .shorts })
    }

    @Test("Not interested removes the video from the page")
    func hideVideo() async {
        let vm = makeHomeViewModel(api: signedInMock())
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        // The observer subscribes when its task starts, so post until it has handled one.
        await waitForTasks {
            if !vm.feed.rows.flatMap(\.videos).contains(where: { $0.id == "s6" }) { return true }
            NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": "s6"])
            return false
        }

        let ids = vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(!ids.contains("s6"))
    }

    @Test("A refreshed token reloads Home after a load that failed with the expired one")
    func reloadAfterFailedLoad() async {
        let mock = signedInMock()
        mock.errorToThrow = APIError.httpError(401)
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("expired")
        await settle { vm.loadedAt != nil }
        #expect(!vm.feed.rows.contains { $0.kind == .subscriptions })

        mock.errorToThrow = nil
        await vm.updateAuthToken("fresh")
        await settle { vm.feed.rows.contains { $0.kind == .subscriptions } }
        #expect(vm.feed.rows.contains { $0.kind == .subscriptions })
    }

    @Test("A routine token refresh after a good load doesn't reload Home")
    func noReloadOnRoutineRefresh() async {
        let mock = signedInMock()
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        await vm.updateAuthToken("token2")
        await settle { false }
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 1)
    }

    @Test("Another account reloads Home; after a sign-out without the account's rows")
    func accountChangeReloads() async {
        let mock = signedInMock()
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        vm.reloadForAccountChange(signedIn: true)
        await settle { mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 2 }
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 2)

        let homeLoads = mock.calls.filter { $0.method == "fetchHomeRows" }.count
        vm.reloadForAccountChange(signedIn: false)
        await settle { mock.calls.filter { $0.method == "fetchHomeRows" }.count > homeLoads && !vm.isLoading }
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == 2)
        #expect(!vm.feed.rows.contains { $0.kind == .playlists })
    }

    @Test("Recommended alternates YouTube's picks with picks for many watched videos, not just the last one")
    func recommendedMixesInHistoryPicks() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(
            title: "History",
            videos: [
                video("h1", channel: "A"), video("h2", channel: "A"), video("short", channel: "S", short: true),
                video("h3", channel: "B"), video("h4", channel: "C"),
            ])
        mock.homeRowsResult = [
            VideoGroup(title: "Home", videos: ["r1", "r2", "h3", "r3", "r4", "r5"].map { video($0) })
        ]
        mock.relatedResults = [
            "h1": [video("h4", channel: "C"), video("a1"), video("a2")], "h2": [video("same-channel")],
            "short": [video("from-short")], "h3": [], "h4": [video("r5"), video("c1")],
        ]
        let vm = makeHomeViewModel(api: mock)
        vm.usesLocalProfile = false
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        // One watched video per channel takes turns (a1, c1, a2); h3 and h4 were watched already.
        // r1 and r2 are featured, and stay so when the history picks arrive.
        #expect(vm.feed.featured.filter { $0.source == .recommended }.map(\.video.id) == ["r1", "r2"])
        #expect(
            vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id)
                == ["a1", "c1", "r3", "a2", "r4", "r5"])
    }

    @Test("When YouTube's feed ends, the remaining history picks come next, and cards already shown stay put")
    func recommendedContinuesWithHistoryPicks() async {
        let mock = signedInMock()
        mock.relatedResults = ["h1": (1...30).map { video("pick\($0)") }]
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }
        await settle { false }
        let before = recommended()

        vm.loadMoreRecommended()
        await settle { recommended().count > before.count }
        #expect(recommended().starts(with: before))
        #expect(recommended().dropFirst(before.count).allSatisfy { $0.hasPrefix("pick") })
    }

    @Test("Without YouTube's feed, Recommended still shows the history picks")
    func recommendedWithoutYouTubeFeed() async {
        let mock = signedInMock()
        mock.homeRowsResult = []
        mock.relatedResults = ["h1": (1...10).map { video("pick\($0)") }]
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos ?? [] }
        await settle { !recommended().isEmpty }
        #expect(recommended().first?.id == "pick1")
    }

    @Test("With an age filter, Recommended loads on until enough recent videos show; without it, all are back")
    func recommendedAgeFilter() async {
        let mock = signedInMock()
        // One history pick in ten is recent.
        mock.relatedResults = [
            "h1": (1...200).map { index in
                var pick = video("\(index.isMultiple(of: 10) ? "new" : "old")\(index)")
                pick.publishedAt = Date(timeIntervalSinceNow: index.isMultiple(of: 10) ? -86_400 : -86_400 * 900)
                return pick
            }
        ]
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }
        await vm.updateAuthToken("token")
        await settle { recommended().count >= TVHomeFeedViewModel.recommendedTarget }
        await settle { false }
        let unfiltered = recommended()

        vm.recommendedAge = .thirtyDays
        await settle { recommended().count >= 8 }
        #expect(recommended().count >= 8)
        #expect(recommended().allSatisfy { $0.hasPrefix("new") })

        vm.recommendedAge = .anyTime
        #expect(recommended().starts(with: unfiltered))
    }

    @Test("Personalization off: at most relatedSourceCount watched videos are looked up")
    func historyPickSourceLimit() async {
        let mock = signedInMock()
        let limit = TVHomeFeedViewModel.relatedSourceCount
        mock.historyResult = VideoGroup(
            title: "History", videos: (1...limit + 5).map { video("h\($0)", channel: "channel\($0)") })
        let vm = makeHomeViewModel(api: mock)
        vm.usesLocalProfile = false
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }

        let lookedUp = mock.calls.filter { $0.method == "fetchNextInfo" }.compactMap(\.args.first)
            .filter { $0.hasPrefix("h") }
        #expect(Set(lookedUp) == Set((1...limit).map { "h\($0)" }))
    }

    @Test("When YouTube's feed ends, Recommended continues with related videos, not trending")
    func recommendedContinuesWithRelatedBeforeTrending() async {
        let mock = signedInMock()
        mock.searchResult = VideoGroup(title: "Trending", videos: (1...10).map { video("t\($0)") })
        mock.relatedResults["r-sub"] = (1...10).map { video("more\($0)") }
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }
        let before = recommended()

        // Related videos of the first recommendation (not of watch history) come first.
        vm.loadMoreRecommended()
        await settle { recommended().count > before.count }
        #expect(Array(recommended().dropFirst(before.count)).prefix(10) == ArraySlice((1...10).map { "more\($0)" }))
        #expect(!recommended().contains("t1"))
    }

    @Test("A fetch that adds nothing visible doesn't stop paging")
    func emptyFetchKeepsPaging() async {
        let mock = signedInMock()
        mock.relatedResults["r-sub"] = [video("r2")]  // already shown
        mock.relatedResults["r1"] = (1...8).map { video("next\($0)") }
        let vm = makeHomeViewModel(api: mock)
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await settle { vm.feed.rows.contains { $0.kind == .playlists } }
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos.map(\.id) ?? [] }

        // Related of r-sub (nothing new), then related of r1.
        vm.loadMoreRecommended()
        await settle { recommended().contains("next8") }

        #expect(recommended().contains("next8"))
    }

    @Test("Continue Watching starts with this device's videos and their progress here")
    func continueWatchingUsesDeviceHistory() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(
            title: "History", videos: [video("acc1", progress: 0.4), video("both", progress: 0.1)])
        let local = [video("dev1", progress: 0.5), video("both", progress: 0.6)]
        let vm = makeHomeViewModel(api: mock, localHistory: { local })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let continueWatching = { vm.feed.rows.first { $0.kind == .continueWatching }?.videos ?? [] }
        await settle { continueWatching().count == 3 }

        #expect(continueWatching().map(\.id) == ["dev1", "both", "acc1"])
        #expect(continueWatching().first { $0.id == "both" }?.watchProgress == 0.6)
    }

    @Test("Back from the player, Continue Watching picks up the position saved as it closed")
    func refreshReadsProgressAgain() async {
        let mock = signedInMock()
        mock.historyResult = VideoGroup(title: "History", videos: [video("acc1", progress: 0.4)])
        let reads = ReadCounter()
        // The first read after closing still has the old position; the player's save lands after.
        let vm = makeHomeViewModel(
            api: mock,
            localHistory: {
                reads.count += 1
                return [video("just", progress: reads.count >= 3 ? 0.5 : 0.01)]
            })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let continueWatching = { vm.feed.rows.first { $0.kind == .continueWatching }?.videos ?? [] }
        await settle { vm.loadedAt != nil }
        #expect(continueWatching().map(\.id) == ["acc1"])

        vm.refreshContinueWatching()
        await settle { continueWatching().first?.id == "just" }
        #expect(continueWatching().map(\.id) == ["just", "acc1"])
    }

    @Test("Merging keeps the account's progress when this device has none")
    func mergingFallsBackToAccountProgress() {
        let merged = TVHomeFeedViewModel.merging(
            local: [video("a")], account: [video("a", progress: 0.3), video("b", progress: 0.2)])
        #expect(merged.map(\.id) == ["a", "b"])
        #expect(merged.first?.watchProgress == 0.3)
    }

    @Test("a video finished on this device stays finished over the account's older progress")
    func mergingKeepsLocallyFinished() {
        let merged = TVHomeFeedViewModel.merging(
            local: [video("a", progress: 1)], account: [video("a", progress: 0.4)])
        #expect(merged.first?.watchProgress == 1)
        #expect(!HomeFeedComposer.isInProgress(merged[0]))
    }

    // MARK: - Suggestions from this device's history

    private func hasRow(_ vm: TVHomeFeedViewModel, _ kind: HomeRowKind) -> Bool {
        vm.feed.rows.contains { $0.kind == kind }
    }

    @Test("Signed out with enough watched videos: For You and Because rows, at most 8 related lookups")
    func signedOutSuggestions() async {
        let (profile, history) = seededHomeProfile(10)
        let mock = homeSuggestionsMock(history)
        let vm = makeHomeViewModel(api: mock, localHistory: { profile.history.videos }, profile: profile)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { hasRow(vm, .becauseYouWatch) }

        let kinds = vm.feed.rows.map(\.kind)
        #expect(kinds.contains(.forYou))
        #expect(kinds.filter { $0 == .becauseYouWatch }.count == 2)
        #expect(kinds.last == .recommended)
        // Seed 1's best videos went to For You: its row would be too short.
        let becauseRows = vm.feed.rows.filter { $0.kind == .becauseYouWatch }
        #expect(becauseRows.map(\.id) == ["because.c2", "because.c3"])
        #expect(becauseRows.map(\.titleArgument) == ["c2", "c3"])
        let lookups = homeSeedLookups(mock, history)
        #expect(lookups.count == SeedPicker.maxSeeds)
        #expect(Set(lookups).count == lookups.count)
        let shown = vm.feed.rows.flatMap(\.videos).map(\.id)
        #expect(shown.count == Set(shown).count)
    }

    @Test("Videos watched long ago (past Continue Watching's 50) or finished here are never suggested")
    func olderHistoryExcluded() async {
        let (profile, history) = seededHomeProfile(60)
        let mock = homeSuggestionsMock(history)
        let old = history[59]
        let finished = Video(id: "finished-\(UUID().uuidString)", title: "f", channelTitle: "fc", channelId: "fc")
        await VideoStateStore.shared.save(videoId: finished.id, position: 600, duration: 600)
        mock.relatedResults["seed1"] = [old, finished] + (mock.relatedResults["seed1"] ?? [])
        let vm = makeHomeViewModel(
            api: mock, localHistory: { Array(profile.history.videos.prefix(50)) }, profile: profile)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { hasRow(vm, .becauseYouWatch) && !vm.isFillingRecommended }

        let suggested = vm.feed.rows.filter { [.forYou, .becauseYouWatch, .recommended].contains($0.kind) }
        #expect(!suggested.flatMap(\.videos).contains { $0.id == old.id || $0.id == finished.id })
        #expect(hasRow(vm, .forYou))
        await VideoStateStore.shared.clear(videoId: finished.id)
    }

    @Test("Related videos already in the preload cache need no request")
    func relatedLookupHit() async {
        let (profile, history) = seededHomeProfile(4)
        let mock = homeSuggestionsMock(history)
        let cached = (1...12).map { video("cached\($0)", channel: "cc\($0)") }
        let vm = makeHomeViewModel(
            api: mock, localHistory: { profile.history.videos }, profile: profile,
            relatedLookup: { $0 == "seed1" ? cached : nil })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { hasRow(vm, .forYou) }

        #expect(Set(homeSeedLookups(mock, history)) == ["seed2", "seed3", "seed4"])
        #expect(vm.feed.rows.flatMap(\.videos).contains { $0.id.hasPrefix("cached") })
    }

    @Test("A reload within 30 minutes reuses the related videos; after that it fetches them again")
    func relatedMemo() async {
        let clock = TestClock(Date(timeIntervalSinceReferenceDate: 800_000_000))
        let (profile, history) = seededHomeProfile(4, now: { clock.date })
        let mock = homeSuggestionsMock(history)
        let vm = makeHomeViewModel(
            api: mock, localHistory: { profile.history.videos }, profile: profile, now: { clock.date })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { hasRow(vm, .forYou) && !vm.isFillingRecommended }
        #expect(homeSeedLookups(mock, history).count == 4)

        clock.date += 29 * 60
        await vm.refresh()
        await waitForTasks { hasRow(vm, .forYou) && !vm.isFillingRecommended }
        #expect(homeSeedLookups(mock, history).count == 4)

        clock.date += 2 * 60
        await vm.refresh()
        await waitForTasks { hasRow(vm, .forYou) && !vm.isFillingRecommended }
        #expect(homeSeedLookups(mock, history).count == 8)
    }

    @Test("Not Interested on this device takes the video out of For You at once")
    func feedbackHidesForYouVideo() async throws {
        let (profile, history) = seededHomeProfile(4)
        let vm = makeHomeViewModel(
            api: homeSuggestionsMock(history), localHistory: { profile.history.videos }, profile: profile)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { hasRow(vm, .forYou) }
        let target = try #require(vm.feed.rows.first { $0.kind == .forYou }?.videos.first)

        profile.feedback.markNotInterested(target)
        let shown = { vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id) }
        await waitForTasks { !shown().contains(target.id) }
        #expect(!shown().contains(target.id))
    }

    @Test("Erasing the taste data removes For You and the Because rows")
    func eraseRemovesSuggestions() async {
        let (profile, history) = seededHomeProfile(10)
        let vm = makeHomeViewModel(
            api: homeSuggestionsMock(history), localHistory: { profile.history.videos }, profile: profile)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { hasRow(vm, .becauseYouWatch) }

        profile.eraseAll()
        await waitForTasks { !hasRow(vm, .forYou) && !hasRow(vm, .becauseYouWatch) }
        #expect(!hasRow(vm, .forYou))
    }

    @Test("The Because rows show the subtitles the writer gives")
    func becauseSubtitles() async {
        let (profile, history) = seededHomeProfile(10)
        let vm = makeHomeViewModel(
            api: homeSuggestionsMock(history), localHistory: { profile.history.videos }, profile: profile)
        vm.becauseLineWriter = { rows in
            Dictionary(uniqueKeysWithValues: rows.map { ($0.rowID, "Why \($0.channelTitle)") })
        }
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.feed.rows.contains { $0.subtitle != nil } }
        #expect(vm.feed.rows.filter { $0.kind == .becauseYouWatch }.map(\.subtitle) == ["Why c2", "Why c3"])
    }

    @Test("Signed out with personalization off: no suggestion rows and no request seeded by the history")
    func personalizationOff() async {
        let (profile, history) = seededHomeProfile(10)
        let mock = homeSuggestionsMock(history)
        let vm = makeHomeViewModel(api: mock, localHistory: { profile.history.videos }, profile: profile)
        vm.usesLocalProfile = false
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.loadedAt != nil && !vm.isFillingRecommended }

        #expect(!hasRow(vm, .forYou))
        #expect(!hasRow(vm, .becauseYouWatch))
        #expect(mock.calls.filter { $0.method == "fetchNextInfo" }.isEmpty)
        #expect(vm.feed.rows.flatMap(\.videos).allSatisfy { !$0.id.hasPrefix("rel") })
    }

    @Test("Under 3 watched videos, related videos only go to Recommended")
    func coldStart() async {
        let (profile, history) = seededHomeProfile(2)
        let mock = homeSuggestionsMock(history)
        let vm = makeHomeViewModel(api: mock, localHistory: { profile.history.videos }, profile: profile)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        let recommended = { vm.feed.rows.first { $0.kind == .recommended }?.videos ?? [] }
        await waitForTasks { recommended().contains { $0.id.hasPrefix("rel") } }

        #expect(!hasRow(vm, .forYou))
        #expect(!hasRow(vm, .becauseYouWatch))
    }
}

@MainActor
private final class ReadCounter {
    var count = 0
}

@MainActor
private final class TestClock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

/// `count` history videos of distinct channels, each watched 5 minutes, newest first.
@MainActor
func seededHomeProfile(_ count: Int, now: @escaping () -> Date = Date.init) -> (LocalProfile, [Video]) {
    let profile = scratchHomeProfile(now: now)
    let history = (1...count).map {
        Video(id: "seed\($0)", title: "seed\($0)", channelTitle: "c\($0)", channelId: "c\($0)", duration: 600)
    }
    for video in history.reversed() { profile.history.record(video) }
    for video in history { profile.history.addWatchTime(videoId: video.id, seconds: 300) }
    return (profile, history)
}

/// Signed out: YouTube's feed, Shorts, and 12 related videos of distinct channels per seed.
@MainActor
func homeSuggestionsMock(_ seeds: [Video]) -> MockInnerTubeAPI {
    func video(_ id: String, channel: String = "other", short: Bool = false) -> Video {
        Video(id: id, title: id, channelTitle: channel, channelId: channel, isShort: short)
    }
    let mock = MockInnerTubeAPI()
    mock.homeRowsResult = [VideoGroup(title: "Home", videos: (1...8).map { video("r\($0)") })]
    mock.shortsResult = VideoGroup(title: "Shorts", videos: [video("x1", short: true)])
    for (index, seed) in seeds.enumerated() {
        mock.relatedResults[seed.id] = (1...12).map { video("rel\(index + 1)-\($0)", channel: "rc\(index + 1)-\($0)") }
    }
    return mock
}

/// The related-video requests made for `seeds`.
@MainActor
func homeSeedLookups(_ mock: MockInnerTubeAPI, _ seeds: [Video]) -> [String] {
    let ids = Set(seeds.map(\.id))
    return mock.calls.filter { $0.method == "fetchNextInfo" }.compactMap(\.args.first).filter(ids.contains)
}

/// Scratch local stores: Home tests never read or change the device's own profile.
@MainActor
func scratchHomeProfile(now: @escaping () -> Date = Date.init) -> LocalProfile {
    let defaults = scratchDefaults("TVHomeFeed")
    return LocalProfile(
        stats: WatchStatsStore(defaults: defaults, now: now),
        feedback: LocalFeedbackStore(defaults: defaults, now: now),
        channelGenres: ChannelGenreStore(defaults: defaults, now: now),
        history: LocalWatchHistoryStore(defaults: defaults, now: now), followedChannelIDs: { [] }, defaults: defaults,
        now: now)
}

/// A Home view model on scratch local stores and without the player's preload cache.
@MainActor
func makeHomeViewModel(
    api: any InnerTubeAPIProtocol, hideShorts: Bool = false,
    localHistory: @escaping @MainActor () async -> [Video] = { [] },
    profile: LocalProfile? = nil,
    relatedLookup: @escaping @Sendable (String) async -> [Video]? = { _ in nil },
    now: @escaping () -> Date = Date.init
) -> TVHomeFeedViewModel {
    TVHomeFeedViewModel(
        api: api, hideShorts: hideShorts, localHistory: localHistory, profile: profile ?? scratchHomeProfile(),
        relatedLookup: relatedLookup, now: now)
}
