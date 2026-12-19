import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - LibraryViewModelTests
//
// The Library tab's sections, sign-in reloads, paging, and that a replaced load can neither
// show its answer nor end the newer load's spinner.

@Suite("LibraryViewModel")
@MainActor
struct LibraryViewModelTests {

    private func video(_ id: String, short: Bool = false) -> Video {
        Video(id: id, title: id, channelTitle: "C", isShort: short)
    }

    private func emptyLocalHistory() -> LocalWatchHistoryStore {
        LocalWatchHistoryStore(defaults: scratchDefaults("hist"))
    }

    private func subscriptionsVM(_ mock: MockInnerTubeAPI) -> LibraryViewModel {
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subvid_AAAA")], nextPageToken: "page2")
        return LibraryViewModel(api: mock)
    }

    // MARK: Sections

    @Test("signed in, Subscriptions shows the account's feed")
    func subscriptions() async {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subvid_AAAA")])
        let vm = LibraryViewModel(api: mock)
        await vm.updateAuthToken("fake-token")
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(mock.calls.contains { $0.method == "fetchSubscriptions" })
        #expect(vm.videos.map(\.id) == ["subvid_AAAA"])
        #expect(!vm.isLoading)
        #expect(vm.loadedAt != nil)
    }

    @Test("signed in, History shows the account's history")
    func history() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA")])
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: emptyLocalHistory())
        await vm.updateAuthToken("token")
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.map(\.id) == ["histvid_AAAA"])
    }

    @Test("signed in, History: this device's history first, then the account's without repeats (#150)")
    func historyMergesLocalFirst() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA"), video("histvid_BBBB")])
        let local = emptyLocalHistory()
        local.record(video("histvid_BBBB"))
        local.record(video("localonly_CCCC"))
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: local)
        await vm.updateAuthToken("token")
        await waitForTasks(until: { vm.videos.count == 3 })

        #expect(vm.videos.map(\.id) == ["localonly_CCCC", "histvid_BBBB", "histvid_AAAA"])
    }

    @Test("signed out, History lists this device's history and asks YouTube for nothing")
    func historySignedOut() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA")], nextPageToken: "page2")
        let local = emptyLocalHistory()
        local.record(video("localonly_BBBB"))
        local.record(video("localonly_CCCC"))
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: local)
        vm.loadIfNeeded()
        await vm.loadTask?.value
        vm.loadMore()

        #expect(vm.videos.map(\.id) == ["localonly_CCCC", "localonly_BBBB"])
        #expect(vm.loadedAt != nil)
        #expect(vm.error == nil)
        #expect(!mock.calls.contains { $0.method == "fetchHistory" })
    }

    @Test("signed out with nothing watched, History loads empty without an error")
    func historySignedOutEmpty() async {
        let mock = MockInnerTubeAPI()
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: emptyLocalHistory())
        vm.loadIfNeeded()
        await vm.loadTask?.value

        #expect(vm.videos.isEmpty)
        #expect(!vm.isAwaitingContent)
        #expect(vm.error == nil)
        #expect(!mock.calls.contains { $0.method == "fetchHistory" })
    }

    @Test("a video watched while History shows empty reloads it; a History that shows videos stays")
    func historyLocalChangeReloadsEmpty() async {
        let mock = MockInnerTubeAPI()
        let local = emptyLocalHistory()
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: local)
        vm.loadIfNeeded()
        await vm.loadTask?.value
        #expect(vm.videos.isEmpty)

        local.record(video("localonly_AAAA"))
        vm.localHistoryDidChange()
        await vm.loadTask?.value
        #expect(vm.videos.map(\.id) == ["localonly_AAAA"])

        let loadedAt = vm.loadedAt
        local.record(video("localonly_BBBB"))
        vm.localHistoryDidChange()
        #expect(vm.loadedAt == loadedAt)
        #expect(vm.videos.map(\.id) == ["localonly_AAAA"])
        #expect(!mock.calls.contains { $0.method == "fetchHistory" })
    }

    @Test("signing out reloads History without the account's part")
    func historySignOutDropsAccount() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA")])
        let local = emptyLocalHistory()
        local.record(video("localonly_BBBB"))
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: local)
        await vm.updateAuthToken("token")
        await vm.loadTask?.value
        #expect(vm.videos.map(\.id) == ["localonly_BBBB", "histvid_AAAA"])
        let historyFetches = mock.calls.filter { $0.method == "fetchHistory" }.count

        await vm.updateAuthToken(nil)
        await vm.loadTask?.value

        #expect(vm.videos.map(\.id) == ["localonly_BBBB"])
        #expect(mock.calls.filter { $0.method == "fetchHistory" }.count == historyFetches)
    }

    @Test("signed in, History: this device's history shows when the account's fails (#150)")
    func historyLocalOnly() async {
        struct Failure: Error {}
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = Failure()
        let local = emptyLocalHistory()
        local.record(video("localonly_CCCC"))
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: local)
        await vm.updateAuthToken("token")
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.map(\.id) == ["localonly_CCCC"])
        #expect(vm.error == nil)
    }

    @Test("History off in Settings: History shows nothing and fetches nothing")
    func historyOff() async {
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("histvid_AAAA")])
        let vm = LibraryViewModel(api: mock, section: .history, localHistory: emptyLocalHistory())
        vm.updateHistoryEnabled(false)
        vm.loadIfNeeded()
        await waitForTasks(until: { vm.loadedAt != nil })

        #expect(vm.videos.isEmpty)
        #expect(!mock.calls.contains { $0.method == "fetchHistory" })
    }

    @Test("Playlists show as cards whose ID is the playlist's")
    func playlists() async {
        let mock = MockInnerTubeAPI()
        mock.playlistsResult = [PlaylistInfo(id: "PL1", title: "Mix", videoCount: 3)]
        let vm = LibraryViewModel(api: mock, section: .playlists)
        vm.loadIfNeeded()
        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.map(\.id) == ["PL1"])
        #expect(vm.videos.first?.playlistId == "PL1")
        #expect(vm.videos.first?.channelTitle == "3 videos")
    }

    @Test("selecting a section loads it; selecting the one shown does nothing")
    func selectSection() async {
        let mock = MockInnerTubeAPI()
        mock.playlistsResult = [PlaylistInfo(id: "PL1", title: "Mix")]
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token")
        await waitForTasks(until: { !vm.videos.isEmpty })

        vm.select(.playlists)
        await waitForTasks(until: { vm.videos.first?.id == "PL1" })
        let shownLoad = vm.loadTask
        vm.select(.playlists)

        #expect(vm.loadTask == shownLoad)
        #expect(vm.section == .playlists)
        #expect(mock.calls.filter { $0.method == "fetchUserPlaylists" }.count == 1)
    }

    // MARK: Sign-in

    @Test("a refreshed token for the same sign-in does not reload the section")
    func tokenRefreshDoesNotReload() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-1")
        await vm.loadTask?.value
        let firstLoad = vm.loadTask
        let loads = mock.calls.filter { $0.method == "fetchSubscriptions" }.count

        await vm.updateAuthToken("token-2")

        #expect(vm.loadTask == firstLoad)

        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == loads)
        #expect(!vm.videos.isEmpty)
    }

    @Test("another account reloads the section, though its token looks like a refresh")
    func accountChangeReloads() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-a")
        await vm.loadTask?.value

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("subvid_BBBB")])
        vm.reloadForAccountChange(signedIn: true)
        await vm.loadTask?.value
        await vm.updateAuthToken("token-b")

        #expect(vm.videos.map(\.id) == ["subvid_BBBB"])
    }

    @Test("signed out, a follow made in the app reloads Channels; signed in or not loaded yet, nothing")
    func localFollowReloads() async {
        let mock = MockInnerTubeAPI()
        let local = LocalSubscriptionStore(suiteName: scratchSuiteName("library-follow"))
        let vm = LibraryViewModel(api: mock, section: .channels, localSubscriptions: local)
        vm.applyLocalFollowChange(channelId: "UCa", followed: true)
        #expect(vm.loadTask == nil)

        vm.loadIfNeeded()
        await vm.loadTask?.value
        let firstLoad = vm.loadTask
        await local.follow(LocalChannel(id: "UCa", title: "A"))
        vm.applyLocalFollowChange(channelId: "UCa", followed: true)
        #expect(vm.loadTask != firstLoad)
        await vm.loadTask?.value
        #expect(vm.channels.map(\.id) == ["UCa"])

        await vm.updateAuthToken("token")
        await vm.loadTask?.value
        let signedInLoad = vm.loadTask
        vm.applyLocalFollowChange(channelId: "UCb", followed: true)
        #expect(vm.loadTask == signedInLoad)
    }

    @Test("signed out, an unfollow drops the channel in place, without a reload that resets the scroll")
    func localUnfollowInPlace() async {
        let local = LocalSubscriptionStore(suiteName: scratchSuiteName("library-unfollow"))
        await local.follow(LocalChannel(id: "UCa", title: "A"))
        await local.follow(LocalChannel(id: "UCb", title: "B"))
        let vm = LibraryViewModel(api: MockInnerTubeAPI(), section: .channels, localSubscriptions: local)
        vm.loadIfNeeded()
        await vm.loadTask?.value
        let shownLoad = vm.loadTask
        #expect(Set(vm.channels.map(\.id)) == ["UCa", "UCb"])

        vm.applyLocalFollowChange(channelId: "UCa", followed: false)

        #expect(vm.loadTask == shownLoad)
        #expect(!vm.isLoading)
        #expect(vm.channels.map(\.id) == ["UCb"])
    }

    @Test("Library isn't loaded before it is shown")
    func noLoadAtCreation() {
        let mock = MockInnerTubeAPI()
        let vm = LibraryViewModel(api: mock)
        #expect(vm.loadTask == nil)
        #expect(mock.calls.isEmpty)
    }

    @Test("before its first load and while loading the section awaits content; a failure ends it")
    func awaitingContent() async {
        struct Failure: Error {}
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = Failure()
        let vm = LibraryViewModel(api: mock, section: .playlists)
        #expect(vm.isAwaitingContent)

        vm.loadIfNeeded()
        await waitForTasks(until: { vm.error != nil })
        #expect(!vm.isAwaitingContent)
    }

    // MARK: Paging

    @Test("a reload while a page is queued leaves paging usable")
    func pageAfterReload() async {
        let mock = MockInnerTubeAPI()
        let vm = subscriptionsVM(mock)
        await vm.updateAuthToken("token-1")
        await waitForTasks(until: { !vm.videos.isEmpty })

        vm.loadMore()
        vm.reload()
        await waitForTasks(until: { !vm.videos.isEmpty && !vm.isLoading })

        vm.loadMore()
        await waitForTasks(until: { mock.calls.contains { $0.method == "fetchSubscriptions" && $0.args == ["page2"] } })
        #expect(mock.calls.contains { $0.method == "fetchSubscriptions" && $0.args == ["page2"] })
    }

    @Test("a first page the filter hides entirely fetches on to the next")
    func hiddenFirstPage() async {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [video("s1", short: true)], nextPageToken: "p2")
        mock.feedGate = { _, token in
            if token == "p2" { mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [self.video("v2")]) }
        }
        let vm = LibraryViewModel(api: mock)
        vm.filter = FeedFilter(hidesShorts: true)
        await vm.updateAuthToken("token")
        await waitForTasks(until: { !vm.displayedVideos.isEmpty })

        #expect(vm.displayedVideos.map(\.id) == ["v2"])
    }

    // MARK: Replaced loads

    @Test("a replaced load neither shows its answer nor ends the newer load's spinner")
    func replacedLoad() async {
        let mock = MockInnerTubeAPI()
        let gate = Gate()
        mock.feedGate = { _, _ in await gate.wait() }
        let vm = LibraryViewModel(api: mock)
        await vm.updateAuthToken("token")  // first load, held
        await waitForTasks(until: { gate.waiting == 1 })
        let firstLoad = vm.loadTask
        vm.reload()  // second load, held
        await waitForTasks(until: { gate.waiting == 2 })

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("old")])
        gate.release(0)
        await firstLoad?.value
        #expect(vm.isLoading)
        #expect(vm.videos.isEmpty)

        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [video("new")])
        gate.release(1)
        await waitForTasks(until: { !vm.isLoading })
        #expect(vm.videos.map(\.id) == ["new"])
    }
}

/// Holds requests until a test releases them.
@MainActor
private final class Gate {
    private var continuations: [CheckedContinuation<Void, Never>?] = []
    var waiting: Int { continuations.count }

    func wait() async {
        await withCheckedContinuation { continuations.append($0) }
    }

    func release(_ index: Int) {
        continuations[index]?.resume()
        continuations[index] = nil
    }
}
