import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TVHomeFeedViewModelRefreshTests
//
// Home's reloads as the iPhone drives them: pull to refresh, the screen showing again during
// the first load, Settings › Clear Watch History, and one featured video.

@Suite("Home feed view model: refreshes")
@MainActor
struct TVHomeFeedViewModelRefreshTests {

    private func video(_ id: String, progress: Double? = nil) -> Video {
        Video(id: id, title: id, channelTitle: "other", channelId: "other", watchProgress: progress)
    }

    private func mock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: (1...6).map { video("s\($0)") })
        mock.homeRowsResult = [VideoGroup(title: "Home", videos: (1...6).map { video("r\($0)") })]
        mock.historyResult = VideoGroup(title: "History", videos: [video("acc1", progress: 0.4)])
        return mock
    }

    private func subscriptionFetches(_ mock: MockInnerTubeAPI) -> Int {
        mock.calls.filter { $0.method == "fetchSubscriptions" }.count
    }

    @Test("Pull to refresh returns once the new feed shows")
    func refreshWaitsForFirstPaint() async {
        let mock = mock()
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { vm.loadedAt != nil }
        let firstLoad = vm.loadedAt

        await vm.refresh()

        #expect(!vm.isLoading)
        #expect(vm.loadedAt != firstLoad)
        #expect(subscriptionFetches(mock) == 2)
    }

    @Test("Showing Home again during the first load doesn't start it over")
    func firstLoadNotRestarted() async {
        let mock = mock()
        let gate = Gate()
        mock.feedGate = { method, _ in
            guard method == "fetchSubscriptions" else { return }
            while !gate.isOpen { await Task.yield() }
        }
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { subscriptionFetches(mock) == 1 }

        await vm.updateAuthToken("token")
        gate.isOpen = true
        await waitForTasks { vm.loadedAt != nil }

        #expect(subscriptionFetches(mock) == 1)
    }

    @Test("Clearing this device's history drops its videos from Continue Watching; the account's stay")
    func clearedLocalHistory() async {
        let local = LocalVideos(videos: [video("dev1", progress: 0.5)])
        let vm = TVHomeFeedViewModel(api: mock(), localHistory: { local.videos })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        let continueWatching = { vm.feed.rows.first { $0.kind == .continueWatching }?.videos.map(\.id) ?? [] }
        await waitForTasks { continueWatching() == ["dev1", "acc1"] }

        local.videos = []
        vm.localHistoryDidClear()
        await waitForTasks { continueWatching() == ["acc1"] }

        #expect(continueWatching() == ["acc1"])
    }

    @Test("History cleared while a load runs, after it read the history, still leaves Continue Watching")
    func clearedDuringLoad() async {
        let mock = mock()
        let gate = Gate()
        mock.feedGate = { method, _ in
            guard method == "fetchSubscriptions" else { return }
            while !gate.isOpen { await Task.yield() }
        }
        let local = LocalVideos(videos: [video("dev1", progress: 0.5)])
        let vm = TVHomeFeedViewModel(
            api: mock,
            localHistory: {
                local.reads += 1
                return local.videos
            })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { local.reads == 1 && subscriptionFetches(mock) == 1 }

        local.videos = []
        vm.localHistoryDidClear()
        gate.isOpen = true
        let continueWatching = { vm.feed.rows.first { $0.kind == .continueWatching }?.videos.map(\.id) ?? [] }
        await waitForTasks { vm.loadedAt != nil && continueWatching() == ["acc1"] }

        #expect(continueWatching() == ["acc1"])
    }

    @Test("Recommended counts as filling from the load's start until its paging ends")
    func fillingRecommended() async {
        let mock = mock()
        let gate = Gate()
        mock.feedGate = { method, _ in
            guard method == "fetchSubscriptions" else { return }
            while !gate.isOpen { await Task.yield() }
        }
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        #expect(!vm.isFillingRecommended)
        await vm.updateAuthToken("token")
        await waitForTasks { subscriptionFetches(mock) == 1 }
        #expect(vm.isFillingRecommended)

        gate.isOpen = true
        await waitForTasks { !vm.isFillingRecommended }

        #expect(vm.loadedAt != nil)
    }

    @Test("With one featured video, the others stay in their rows")
    func oneFeatured() async {
        let vm = TVHomeFeedViewModel(api: mock(), localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { vm.loadedAt != nil }
        #expect(vm.feed.featured.count == 5)

        vm.featuredCount = 1

        #expect(vm.feed.featured.map(\.video.id) == ["s1"])
        #expect(vm.feed.rows.first { $0.kind == .subscriptions }?.videos.first?.id == "s2")
    }
}

@MainActor
private final class Gate {
    var isOpen = false
}

@MainActor
private final class LocalVideos {
    var videos: [Video]
    var reads = 0

    init(videos: [Video]) {
        self.videos = videos
    }
}
