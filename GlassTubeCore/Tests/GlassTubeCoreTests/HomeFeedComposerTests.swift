import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - HomeFeedComposerTests
//
// The tvOS Home screen: featured videos plus rows, built from the raw feeds by one pure function.

@Suite("Home feed composer")
struct HomeFeedComposerTests {

    // MARK: - Helpers

    private func video(
        _ id: String, channel: String = "other", short: Bool = false, progress: Double? = nil
    ) -> Video {
        Video(
            id: id, title: "Title \(id)", channelTitle: channel, channelId: channel, isShort: short,
            watchProgress: progress)
    }

    private func input(
        subscriptions: [Video] = [],
        recommendations: [Video] = [],
        history: [Video] = [],
        shorts: [Video] = [],
        playlists: [PlaylistInfo] = [],
        isSignedIn: Bool = true,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases),
        historyPickIDs: Set<String> = []
    ) -> HomeFeedInput {
        HomeFeedInput(
            subscriptions: subscriptions, recommendations: recommendations, historyPickIDs: historyPickIDs,
            history: history, shorts: shorts, playlists: playlists, isSignedIn: isSignedIn, enabledRows: enabledRows)
    }

    private func row(_ kind: HomeRowKind, in feed: HomeFeed) -> HomeRow? {
        feed.rows.first { $0.kind == kind }
    }

    // MARK: - Featured

    @Test("Featured alternates 3 new subscription uploads with the top 2 recommendations")
    func featuredMix() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...5).map { video("s\($0)", channel: "sub") },
                recommendations: (1...5).map { video("r\($0)") }))
        #expect(feed.featured.map(\.video.id) == ["s1", "r1", "s2", "r2", "s3"])
        #expect(
            feed.featured.map(\.source) == [.subscription, .recommended, .subscription, .recommended, .subscription])
    }

    @Test("Featured skips started uploads and Shorts")
    func featuredSkips() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [
                    video("s1", channel: "sub", progress: 0.5), video("s2", channel: "sub", short: true),
                    video("s3", channel: "sub"),
                ],
                recommendations: [video("r1", channel: "sub"), video("r2")]))
        #expect(feed.featured.map(\.video.id) == ["s3", "r1", "r2"])
    }

    @Test("When one source runs short, the other fills the featured slots")
    func featuredFallback() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("s1", channel: "sub")],
                recommendations: (1...6).map { video("r\($0)") }))
        #expect(feed.featured.map(\.video.id) == ["s1", "r1", "r2", "r3", "r4"])
    }

    @Test("With one featured slot (iPhone), the videos not featured stay in their rows")
    func featuredCountOne() {
        var oneFeatured = input(
            subscriptions: (1...5).map { video("s\($0)", channel: "sub") },
            recommendations: (1...5).map { video("r\($0)") })
        oneFeatured.featuredCount = 1
        let feed = HomeFeedComposer.compose(oneFeatured)
        #expect(feed.featured.map(\.video.id) == ["s1"])
        #expect(row(.subscriptions, in: feed)?.videos.map(\.id) == ["s2", "s3", "s4", "s5"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r1", "r2", "r3", "r4", "r5"])
    }

    // MARK: - Rows

    @Test("Rows appear in the fixed order, Recommended last, and empty rows are hidden")
    func rowOrder() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...8).map { video("s\($0)", channel: "sub") },
                recommendations: (1...8).map { video("r\($0)") },
                history: [video("h1", progress: 0.4)],
                shorts: [video("x1", short: true)],
                playlists: [PlaylistInfo(id: "PL1", title: "Mix")]))
        #expect(feed.rows.map(\.kind) == [.continueWatching, .subscriptions, .shorts, .playlists, .recommended])
    }

    @Test("A video shows once: featured first, then the higher row")
    func dedupAcrossPage() {
        let shared = video("dup", channel: "sub")
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [shared] + (1...4).map { video("s\($0)", channel: "sub") },
                recommendations: [shared] + (1...8).map { video("r\($0)") }))
        let all = feed.featured.map(\.video.id) + feed.rows.flatMap { $0.videos.map(\.id) }
        #expect(all.count == Set(all).count)
        #expect(feed.featured.first?.video.id == "dup")
    }

    @Test("Videos picked for the watch history show under Recommended but aren't featured")
    func historyPicksNotFeatured() {
        let feed = HomeFeedComposer.compose(
            input(
                recommendations: ["r1", "h1", "r2", "h2", "r3"].map { video($0) },
                historyPickIDs: ["h1", "h2"]))
        #expect(feed.featured.map(\.video.id) == ["r1", "r2", "r3"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["h1", "h2"])
    }

    @Test("Finished videos are neither featured nor recommended")
    func finishedNotRecommended() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("s-done", channel: "sub", progress: 0.99), video("s1", channel: "sub")],
                recommendations: [video("r-done", progress: 0.95)] + (1...8).map { video("r\($0)") }
                    + [video("h-done", progress: 1)],
                historyPickIDs: ["h-done"]))
        let featured = feed.featured.map(\.video.id)
        let recommended = row(.recommended, in: feed)?.videos.map(\.id) ?? []
        #expect(featured == ["s1", "r1", "r2", "r3", "r4"])
        #expect(recommended == ["r5", "r6", "r7", "r8"])
    }

    @Test("Continue watching keeps only videos between 5 % and 95 % watched")
    func continueWatchingWindow() {
        let feed = HomeFeedComposer.compose(
            input(history: [
                video("none"), video("barely", progress: 0.02), video("half", progress: 0.5),
                video("done", progress: 0.97),
            ]))
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["half"])
    }

    @Test("A minute or more of a long video counts as started even under 5 %")
    func continueWatchingLongVideo() {
        func long(_ id: String, minutesWatched: Double, duration: TimeInterval?) -> Video {
            var video = video(id, progress: minutesWatched * 60 / 11_158)
            video.duration = duration
            return video
        }
        let feed = HomeFeedComposer.compose(
            input(history: [
                long("five", minutesWatched: 5, duration: 11_158),
                long("seconds", minutesWatched: 0.5, duration: 11_158),
                long("unknownLength", minutesWatched: 5, duration: nil),
            ]))
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["five"])
    }

    @Test("A long video started for a few minutes is no longer a new upload")
    func startedLongVideoNotFeatured() {
        var started = video("started", channel: "sub", progress: 0.02)
        started.duration = 3_600
        let feed = HomeFeedComposer.compose(input(subscriptions: [started], history: [started]))
        #expect(!feed.featured.map(\.video.id).contains("started"))
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["started"])
    }

    private func recommended(_ id: String, daysOld: Double?) -> Video {
        var video = video(id)
        video.publishedAt = daysOld.map { Date(timeIntervalSinceNow: -$0 * 86_400) }
        return video
    }

    @Test("The age filter leaves only recent videos under Recommended, and doesn't touch the featured ones")
    func recommendedAgeFilter() {
        var input = input(
            recommendations: (1...5).map { recommended("featured\($0)", daysOld: 900) } + [
                recommended("new", daysOld: 29), recommended("old", daysOld: 30), recommended("undated", daysOld: nil),
            ])
        #expect(
            row(.recommended, in: HomeFeedComposer.compose(input))?.videos.map(\.id) == ["new", "old", "undated"])

        input.recommendedAge = .thirtyDays
        let feed = HomeFeedComposer.compose(input)
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["new"])
        #expect(feed.featured.count == 5)
    }

    @Test("An age no recommendation passes keeps the empty row: its header has the filter button")
    func recommendedAgeFilterKeepsRow() {
        var input = input(recommendations: (1...8).map { recommended("r\($0)", daysOld: 900) })
        input.recommendedAge = .sevenDays
        #expect(row(.recommended, in: HomeFeedComposer.compose(input))?.videos.isEmpty == true)

        input.enabledRows.remove(.recommended)
        #expect(row(.recommended, in: HomeFeedComposer.compose(input)) == nil)
    }

    @Test("A live video has no date but passes every age")
    func liveVideoPassesAge() {
        var live = video("live")
        live.isLive = true
        #expect(RecommendedAge.allCases.allSatisfy { $0.includes(live) })
    }

    @Test("Interleaving takes turns between the lists, each video once")
    func interleaving() {
        let lists = [["a1", "a2", "a3"], ["a1", "b1"], ["c1", "c2"]].map { $0.map { video($0) } }
        #expect(HomeFeedComposer.interleaved(lists).map(\.id) == ["a1", "b1", "c1", "a2", "c2", "a3"])
    }

    @Test("Subscription uploads are newest first, whatever order the feed sent")
    func subscriptionsNewestFirst() {
        let now = Date()
        func upload(_ id: String, hoursAgo: Double?) -> Video {
            var v = video(id, channel: "sub")
            v.publishedAt = hoursAgo.map { now.addingTimeInterval(-$0 * 3600) }
            return v
        }
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [
                    upload("old", hoursAgo: 72), upload("undated", hoursAgo: nil), upload("new", hoursAgo: 4),
                    upload("mid", hoursAgo: 24),
                ]))
        let order = feed.featured.map(\.video.id) + (row(.subscriptions, in: feed)?.videos.map(\.id) ?? [])
        #expect(order == ["new", "mid", "old", "undated"])
    }

    @Test("Shorts stay out of video rows and go to the Shorts row")
    func shortsSeparate() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...8).map { video("s\($0)", channel: "sub") } + [
                    video("ss", channel: "sub", short: true)
                ],
                shorts: [video("x1", short: true)]))
        #expect(row(.subscriptions, in: feed)?.videos.contains { $0.isShort } == false)
        #expect(row(.shorts, in: feed)?.videos.map(\.id) == ["x1", "ss"])
    }

    @Test("Disabled rows are hidden")
    func disabledRows() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...6).map { video("s\($0)", channel: "sub") },
                shorts: [video("x1", short: true)],
                enabledRows: [.subscriptions]))
        #expect(feed.rows.map(\.kind) == [.subscriptions])
    }

    @Test("Watch Later comes first in the playlists row")
    func watchLaterFirst() {
        let feed = HomeFeedComposer.compose(
            input(playlists: [PlaylistInfo(id: "PL1", title: "Mix"), PlaylistInfo(id: "WL", title: "Watch Later")]))
        #expect(row(.playlists, in: feed)?.playlists.map(\.id) == ["WL", "PL1"])
    }

    // MARK: - Signed out

    @Test("Signed out: no account rows; Continue Watching from this device's progress; recommendations unfiltered")
    func signedOut() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [],
                recommendations: (1...7).map { video("r\($0)", channel: "sub") },
                history: [video("h1", progress: 0.5)],
                shorts: [video("x1", short: true)],
                playlists: [PlaylistInfo(id: "WL", title: "Watch Later")],
                isSignedIn: false))
        #expect(feed.featured.map(\.video.id) == ["r1", "r2", "r3", "r4", "r5"])
        #expect(feed.rows.map(\.kind) == [.continueWatching, .shorts, .recommended])
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["h1"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r6", "r7"])
    }

    @Test("Signed out, the favorite channels' videos fill New from Favorites")
    func signedOutFavorites() {
        var favoritesInput = input(
            subscriptions: [video("s1", channel: "fav"), video("x2", short: true)],
            recommendations: (1...3).map { video("r\($0)") }, isSignedIn: false)
        favoritesInput.featuredCount = 0
        let feed = HomeFeedComposer.compose(favoritesInput)
        let favorites = row(.subscriptions, in: feed)
        #expect(favorites?.title == "New from Favorites")
        #expect(favorites?.videos.map(\.id) == ["s1"])
        #expect(row(.playlists, in: feed) == nil)
    }

    // MARK: - For You and "Because you watch"

    private func because(_ channel: String, _ ids: [String]) -> BecauseRow {
        BecauseRow(
            seed: video("seed-\(channel)", channel: channel), channelTitle: "Name \(channel)",
            videos: ids.map { video($0, channel: "c-\($0)") })
    }

    private func suggestionsInput(
        forYou: [Video], becauseRows: [BecauseRow], recommendations: [Video] = [],
        subtitles: [String: String] = [:], notInterested: Set<String> = [], disliked: Set<String> = []
    ) -> HomeFeedInput {
        HomeFeedInput(
            subscriptions: [video("s1", channel: "sub")], recommendations: recommendations,
            history: [video("h1", progress: 0.5)], shorts: [video("x1", short: true)],
            playlists: [PlaylistInfo(id: "WL", title: "Watch Later")], isSignedIn: true, featuredCount: 0,
            forYou: forYou, becauseRows: becauseRows, becauseSubtitles: subtitles,
            notInterestedVideoIDs: notInterested, dislikedVideoIDs: disliked)
    }

    @Test("For You and the Because rows take their places, with because.<channel> IDs and their reason")
    func suggestionRowsOrder() {
        let feed = HomeFeedComposer.compose(
            suggestionsInput(
                forYou: (1...3).map { video("f\($0)") },
                becauseRows: [because("A", ["a1", "a2", "a3", "a4"]), because("B", ["b1", "b2", "b3", "b4"])],
                recommendations: [video("r1")], subtitles: ["because.A": "Long reads"]))
        #expect(
            feed.rows.map(\.kind) == [
                .continueWatching, .subscriptions, .forYou, .shorts, .becauseYouWatch, .becauseYouWatch, .playlists,
                .recommended,
            ])
        #expect(
            feed.rows.map(\.id) == [
                "continueWatching", "subscriptions", "forYou", "shorts", "because.A", "because.B", "playlists",
                "recommended",
            ])
        let rowA = feed.rows.first { $0.id == "because.A" }
        #expect(rowA?.titleArgument == "Name A")
        #expect(rowA?.subtitle == "Long reads")
        #expect(feed.rows.first { $0.id == "because.B" }?.subtitle == nil)
        #expect(rowA?.displayTitle == "Because you watch Name A")
        #expect(row(.forYou, in: feed)?.displayTitle == "For You")
    }

    @Test("A video shows in one row only: For You wins over the Because rows and Recommended")
    func suggestionsNoDuplicates() {
        let feed = HomeFeedComposer.compose(
            suggestionsInput(
                forYou: [video("f1"), video("a1")],
                becauseRows: [because("A", ["a1", "a2", "a3", "a4", "a5"])],
                recommendations: [video("f1"), video("a2"), video("r1")]))
        let ids = feed.rows.flatMap(\.videos).map(\.id)
        #expect(ids.count == Set(ids).count)
        #expect(row(.forYou, in: feed)?.videos.map(\.id) == ["f1", "a1"])
        #expect(row(.becauseYouWatch, in: feed)?.videos.map(\.id) == ["a2", "a3", "a4", "a5"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r1"])
    }

    @Test("A Because row left with fewer than 4 videos is dropped, and its videos stay for Recommended")
    func shortBecauseRowDropped() {
        let feed = HomeFeedComposer.compose(
            suggestionsInput(
                forYou: [video("a1"), video("a2")],
                becauseRows: [because("A", ["a1", "a2", "a3", "a4", "a5"])],
                recommendations: [video("a3")]))
        #expect(!feed.rows.contains { $0.kind == .becauseYouWatch })
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["a3"])
    }

    @Test("Not Interested videos leave every row and the featured ones, but Continue Watching")
    func notInterestedRemovedButContinueWatching() {
        let hidden: Set<String> = ["gone", "s1", "h1", "x1", "r1"]
        var input = suggestionsInput(
            forYou: [video("f1"), video("gone")],
            becauseRows: [because("A", ["a1", "a2", "a3", "a4", "gone"])],
            recommendations: (1...6).map { video("r\($0)") } + [video("gone")], notInterested: hidden)
        input.featuredCount = HomeFeedComposer.maxFeaturedCount
        let feed = HomeFeedComposer.compose(input)
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["h1"])
        let ids =
            feed.featured.map(\.video.id)
            + feed.rows.filter { $0.kind != .continueWatching }.flatMap(\.videos).map(\.id)
        #expect(ids.allSatisfy { !hidden.contains($0) })
        #expect(row(.becauseYouWatch, in: feed)?.videos.map(\.id) == ["a1", "a2", "a3", "a4"])
    }

    @Test("Signed in, a disliked video leaves the suggestions but stays in Subscriptions and Continue Watching")
    func signedInDislike() {
        let input = suggestionsInput(
            forYou: [video("f1"), video("d1")], becauseRows: [because("A", ["a1", "a2", "a3", "a4", "d2"])],
            recommendations: [video("r1"), video("d3")], disliked: ["s1", "h1", "d1", "d2", "d3"])
        let feed = HomeFeedComposer.compose(input)
        #expect(row(.subscriptions, in: feed)?.videos.map(\.id) == ["s1"])
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["h1"])
        #expect(row(.forYou, in: feed)?.videos.map(\.id) == ["f1"])
        #expect(row(.becauseYouWatch, in: feed)?.videos.map(\.id) == ["a1", "a2", "a3", "a4"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r1"])
    }

    @Test("Signed out, a disliked video leaves the suggestions and the featured ones but stays in Continue Watching")
    func signedOutDislike() {
        var input = suggestionsInput(
            forYou: [video("f1"), video("d1")], becauseRows: [],
            recommendations: [video("d1"), video("r1"), video("r2")], disliked: ["d1", "h1"])
        input.isSignedIn = false
        input.subscriptions = []
        input.featuredCount = 1
        let feed = HomeFeedComposer.compose(input)
        #expect(feed.featured.map(\.video.id) == ["r1"])
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["h1"])
        #expect(row(.forYou, in: feed)?.videos.map(\.id) == ["f1"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r2"])
    }

    @Test("A disliked new upload isn't featured")
    func dislikedUploadNotFeatured() {
        var input = suggestionsInput(
            forYou: [], becauseRows: [], recommendations: [video("r1")], disliked: ["s1"])
        input.featuredCount = 1
        let feed = HomeFeedComposer.compose(input)
        #expect(feed.featured.map(\.video.id) == ["r1"])
        #expect(row(.subscriptions, in: feed)?.videos.map(\.id) == ["s1"])
    }

    @Test("Turning For You and Because You Watch off removes their rows")
    func suggestionRowsDisabled() {
        var input = suggestionsInput(
            forYou: [video("f1")], becauseRows: [because("A", ["a1", "a2", "a3", "a4"])],
            recommendations: [video("r1")])
        input.enabledRows.subtract([.forYou, .becauseYouWatch])
        let feed = HomeFeedComposer.compose(input)
        #expect(!feed.rows.contains { $0.kind == .forYou || $0.kind == .becauseYouWatch })
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r1"])
    }
}
