import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - HomeChartRowsTests
//
// Top 10 and Trending Music: YouTube Music's charts as Home rows, signed in or out.

@Suite("Home chart rows")
@MainActor
struct HomeChartRowsTests {

    private func video(
        _ id: String, channel: String = "other", short: Bool = false, progress: Double? = nil
    )
        -> Video
    {
        Video(id: id, title: id, channelTitle: channel, channelId: channel, isShort: short, watchProgress: progress)
    }

    private func videos(_ prefix: String, _ count: Int) -> [Video] {
        (1...count).map { video("\(prefix)\($0)") }
    }

    private func row(_ kind: HomeRowKind, in feed: HomeFeed) -> HomeRow? {
        feed.rows.first { $0.kind == kind }
    }

    // MARK: - Composer

    @Test("Top 10: the chart's first ten in rank order, even those shown above")
    func topTenKeepsRanks() {
        let chart = videos("t", 12)
        let feed = HomeFeedComposer.compose(
            HomeFeedInput(
                history: [video("t1", progress: 0.5)], isSignedIn: false, topChart: chart,
                chartRegionName: "France"))
        let top = row(.topTen, in: feed)
        #expect(top?.videos.map(\.id) == (1...10).map { "t\($0)" })
        #expect(top?.displayTitle == "Top 10 in France")
        #expect(top?.subtitle != nil)
        #expect(feed.rows.map(\.kind) == [.continueWatching, .topTen])
    }

    @Test("Top 10 leaves out blocked channels, Not Interested videos and Shorts, then ranks the rest")
    func topTenFilters() {
        var chart = videos("t", 12)
        chart[0] = video("t1", channel: "blocked")
        chart[1] = video("t2", short: true)
        let feed = HomeFeedComposer.compose(
            HomeFeedInput(
                isSignedIn: true, blockedChannelIDs: ["blocked"], notInterestedVideoIDs: ["t3"], topChart: chart))
        #expect(row(.topTen, in: feed)?.videos.map(\.id) == ["t4", "t5", "t6", "t7", "t8", "t9", "t10", "t11", "t12"])
        #expect(row(.topTen, in: feed)?.displayTitle == "Top 10 Worldwide")
    }

    @Test("Trending Music leaves out what Top 10 shows, and goes when too little is left")
    func trendingDedups() {
        let chart = videos("t", 10)
        let feed = HomeFeedComposer.compose(
            HomeFeedInput(
                isSignedIn: false, topChart: chart, trendingMusic: Array(chart.prefix(6)) + videos("m", 5)))
        #expect(row(.trendingMusic, in: feed)?.videos.map(\.id) == ["m1", "m2", "m3", "m4", "m5"])

        let overlapping = HomeFeedComposer.compose(
            HomeFeedInput(isSignedIn: false, topChart: chart, trendingMusic: Array(chart.prefix(8)) + videos("m", 3)))
        #expect(row(.trendingMusic, in: overlapping) == nil)
    }

    @Test("Chart rows turned off in Settings don't show")
    func chartRowsOff() {
        let feed = HomeFeedComposer.compose(
            HomeFeedInput(
                isSignedIn: true, enabledRows: Set(HomeRowKind.allCases).subtracting([.topTen, .trendingMusic]),
                topChart: videos("t", 10), trendingMusic: videos("m", 10)))
        #expect(feed.rows.isEmpty)
    }

    @Test("Chart rows sit after Continue Watching and around For You")
    func chartRowsOrder() {
        let feed = HomeFeedComposer.compose(
            HomeFeedInput(
                subscriptions: videos("s", 8).map { video($0.id, channel: "sub") },
                history: [video("h", progress: 0.5)],
                isSignedIn: true, featuredCount: 0, forYou: videos("f", 5), topChart: videos("t", 10),
                trendingMusic: videos("m", 10)))
        #expect(
            feed.rows.map(\.kind) == [.continueWatching, .topTen, .subscriptions, .forYou, .trendingMusic])
    }

    // MARK: - View model

    private func chartMock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.musicChartsResult = MusicChartPlaylists(region: "FR", dailyTopID: "PLdaily", trendingID: "OLAK5uy_t")
        mock.playlistVideosByID = [
            "PLdaily": VideoGroup(title: "Daily", videos: videos("t", 15)),
            "OLAK5uy_t": VideoGroup(title: "Trending", videos: videos("m", 20)),
        ]
        return mock
    }

    private func makeViewModel(
        _ mock: MockInnerTubeAPI, now: @escaping () -> Date = Date.init
    )
        -> TVHomeFeedViewModel
    {
        let vm = TVHomeFeedViewModel(
            api: mock, localHistory: { [] }, profile: scratchHomeProfile(), relatedLookup: { _ in nil }, now: now)
        vm.musicChartRegion = "FR"
        return vm
    }

    private func chartCalls(_ mock: MockInnerTubeAPI) -> Int {
        mock.calls.filter { $0.method == "fetchMusicChartPlaylists" }.count
    }

    @Test("Signed out, Home shows the region's Top 10 and Trending Music")
    func viewModelLoadsCharts() async {
        let mock = chartMock()
        let vm = makeViewModel(mock)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.feed.rows.contains { $0.kind == .trendingMusic } }

        #expect(mock.calls.contains(MockInnerTubeAPI.Call(method: "fetchMusicChartPlaylists", args: ["FR"])))
        #expect(row(.topTen, in: vm.feed)?.videos.map(\.id) == (1...10).map { "t\($0)" })
        #expect(row(.topTen, in: vm.feed)?.titleArgument != nil)
        #expect(row(.trendingMusic, in: vm.feed)?.videos.map(\.id) == (1...20).map { "m\($0)" })
    }

    @Test("A reload within the hour reuses the charts; after it, only their videos are asked again")
    func viewModelReusesCharts() async {
        let mock = chartMock()
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let vm = makeViewModel(mock, now: { clock })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.feed.rows.contains { $0.kind == .trendingMusic } && !vm.isFillingRecommended }
        let playlistCalls = { mock.calls.filter { $0.method == "fetchPlaylistVideos" }.count }
        #expect(playlistCalls() == 2)

        await vm.refresh()
        await waitForTasks { !vm.isFillingRecommended }
        #expect(chartCalls(mock) == 1)
        #expect(playlistCalls() == 2)

        clock += TVHomeFeedViewModel.chartVideosLifetime
        await vm.refresh()
        await waitForTasks { playlistCalls() == 4 && !vm.isFillingRecommended }
        #expect(chartCalls(mock) == 1)
    }

    @Test("With both chart rows off, no chart is asked for; turning one on loads them")
    func viewModelChartsOff() async {
        let mock = chartMock()
        let vm = makeViewModel(mock)
        defer { vm.cancel() }
        vm.enabledRows.subtract([.topTen, .trendingMusic])
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.loadedAt != nil && !vm.isFillingRecommended }
        #expect(chartCalls(mock) == 0)

        vm.enabledRows.insert(.topTen)
        await waitForTasks { vm.feed.rows.contains { $0.kind == .topTen } }
        #expect(chartCalls(mock) == 1)
    }

    @Test("A failed charts request is reported for both rows, and retry brings them back")
    func viewModelChartsRetry() async {
        let mock = chartMock()
        mock.musicChartsError = URLError(.timedOut)
        let vm = makeViewModel(mock)
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.failedRows.contains(.topTen) }
        #expect(vm.failedRows.isSuperset(of: [.topTen, .trendingMusic]))

        mock.musicChartsError = nil
        vm.retry(.topTen)
        await waitForTasks { vm.retryingRows.isEmpty && vm.feed.rows.contains { $0.kind == .topTen } }
        #expect(vm.failedRows.isDisjoint(with: [.topTen, .trendingMusic]))
    }

    // MARK: - Settings

    @Test("Settings saved before the chart rows turn them on")
    func settingsTurnChartsOn() throws {
        let olderKinds = HomeRowKind.allCases.map(\.rawValue).filter { $0 != "topTen" && $0 != "trendingMusic" }
        let known = try #require(String(data: JSONEncoder().encode(olderKinds), encoding: .utf8))
        let json = Data(#"{"tvHomeRows": ["subscriptions"], "tvHomeRowsKnown": \#(known)}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.tvHomeRows == [.subscriptions, .topTen, .trendingMusic])
    }
}
