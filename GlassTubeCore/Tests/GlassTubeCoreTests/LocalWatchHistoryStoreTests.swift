import Foundation
import Testing
import os

@testable import GlassTubeCore

// MARK: - LocalWatchHistoryStoreTests (#150)

@MainActor
@Suite("LocalWatchHistoryStore (#150)")
struct LocalWatchHistoryStoreTests {

    private func makeStore() -> (LocalWatchHistoryStore, UserDefaults, String) {
        let suite = scratchSuiteName("LocalWatchHistoryStoreTests")
        let defaults = UserDefaults(suiteName: suite)!
        return (LocalWatchHistoryStore(defaults: defaults), defaults, suite)
    }

    private func video(_ id: String) -> Video {
        Video(id: id, title: "Title \(id)", channelTitle: "Chan", channelId: "UC1")
    }

    @Test("records most recent first")
    func mostRecentFirst() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"), at: Date(timeIntervalSince1970: 1))
        store.record(video("b"), at: Date(timeIntervalSince1970: 2))
        #expect(store.videos.map(\.id) == ["b", "a"])
    }

    @Test("re-watching a video moves it to the front without duplicating")
    func dedupeMovesToFront() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        store.record(video("b"))
        store.record(video("a"))
        #expect(store.videos.map(\.id) == ["a", "b"])
    }

    @Test("caps at maxEntries, evicting the oldest")
    func capsEntries() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        for i in 0..<(LocalWatchHistoryStore.maxEntries + 5) { store.record(video("v\(i)")) }
        #expect(store.entries.count == LocalWatchHistoryStore.maxEntries)
        #expect(store.videos.first?.id == "v\(LocalWatchHistoryStore.maxEntries + 4)")
        #expect(!store.videos.contains { $0.id == "v0" })
    }

    @Test("persists across instances sharing the same defaults")
    func persists() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        let reloaded = LocalWatchHistoryStore(defaults: defaults)
        #expect(reloaded.videos.map(\.id) == ["a"])
    }

    @Test("clear removes everything, including from disk")
    func clearEmpties() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        store.clear()
        #expect(store.videos.isEmpty)
        #expect(LocalWatchHistoryStore(defaults: defaults).videos.isEmpty)
    }

    @Test("clear empties Library's open History section at once, keeping the account's videos")
    func clearReloadsLibraryHistory() async {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("device"))
        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(title: "History", videos: [video("account")])
        let library = LibraryViewModel(api: mock, section: .history, localHistory: store)
        await library.updateAuthToken("token")  // signed out, History has no account part
        await waitForTasks { library.videos.map(\.id) == ["device", "account"] }

        // The observer subscribes when its task starts: clear until Library has reloaded.
        await waitForTasks {
            if library.videos.map(\.id) == ["account"] { return true }
            if !library.isLoading { store.clear() }
            return false
        }

        #expect(library.videos.map(\.id) == ["account"])
    }

    @Test("stored entries keep display fields but drop per-fetch tokens")
    func slimsVideo() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        var v = video("a")
        v.notInterestedToken = "secret-token"
        store.record(v)
        #expect(store.videos.first?.title == "Title a")
        #expect(store.videos.first?.notInterestedToken == nil)
    }

    @Test("an entry recorded by ID alone gets the video's details, keeping its place and time")
    func fillInBareEntry() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let openedAt = Date(timeIntervalSince1970: 5)
        store.record(Video(id: "a", title: "", channelTitle: ""), at: openedAt)
        store.record(video("b"), at: Date(timeIntervalSince1970: 6))
        var details = video("a")
        details.duration = 600
        store.fillIn(details)
        #expect(store.videos.map(\.id) == ["b", "a"])
        #expect(store.videos.last?.title == "Title a")
        #expect(store.videos.last?.duration == 600)
        #expect(store.entries.last?.watchedAt == openedAt)
        #expect(LocalWatchHistoryStore(defaults: defaults).videos.last?.title == "Title a")
    }

    @Test("an entry that already has details, or none at all, is left alone")
    func fillInLeavesOthers() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        store.fillIn(Video(id: "a", title: "Renamed", channelTitle: "Other"))
        store.fillIn(video("unknown"))
        #expect(store.videos.map(\.id) == ["a"])
        #expect(store.videos.first?.title == "Title a")
    }

    // MARK: - Watched seconds, remove, fill-in

    @Test("history saved before watchedSeconds existed still loads, without seconds")
    func oldJSONDecodes() {
        let (_, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let json = #"[{"video":{"id":"a","title":"Old","channelTitle":"Chan"},"watchedAt":10}]"#
        defaults.set(Data(json.utf8), forKey: "com.smarttube.localWatchHistory")
        let store = LocalWatchHistoryStore(defaults: defaults)
        #expect(store.videos.map(\.title) == ["Old"])
        #expect(store.entries.first?.watchedSeconds == nil)
    }

    @Test("addWatchTime adds up, keeps the order and time, and ignores unknown videos")
    func addWatchTimeKeepsOrder() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"), at: Date(timeIntervalSince1970: 1))
        store.record(video("b"), at: Date(timeIntervalSince1970: 2))
        store.addWatchTime(videoId: "a", seconds: 30)
        store.addWatchTime(videoId: "a", seconds: 12.5)
        store.addWatchTime(videoId: "unknown", seconds: 30)
        #expect(store.videos.map(\.id) == ["b", "a"])
        #expect(store.entries.last?.watchedSeconds == 42.5)
        #expect(store.entries.last?.watchedAt == Date(timeIntervalSince1970: 1))
        #expect(store.entries.first?.watchedSeconds == nil)
        store.persistNow()
        #expect(LocalWatchHistoryStore(defaults: defaults).entries.last?.watchedSeconds == 42.5)
    }

    @Test("addWatchTime writes at most once a minute; persistNow and record write at once")
    func addWatchTimeThrottlesWrites() {
        let suite = scratchSuiteName("LocalWatchHistoryStoreTests")
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        defer { defaults.removePersistentDomain(forName: suite) }
        var clock = Date(timeIntervalSince1970: 1_000)
        let store = LocalWatchHistoryStore(defaults: defaults, now: { clock })
        func saved() -> Double? { LocalWatchHistoryStore(defaults: defaults).entries.first?.watchedSeconds }

        store.record(video("a"))
        clock += 10
        store.addWatchTime(videoId: "a", seconds: 30)
        #expect(saved() == nil)
        clock += 51
        store.addWatchTime(videoId: "a", seconds: 30)
        #expect(saved() == 60)
        clock += 30
        store.addWatchTime(videoId: "a", seconds: 30)
        #expect(saved() == 60)
        store.persistNow()
        #expect(saved() == 90)
        store.addWatchTime(videoId: "a", seconds: 5)
        store.record(video("b"))
        #expect(LocalWatchHistoryStore(defaults: defaults).entries.last?.watchedSeconds == 95)
    }

    @Test("re-watching a video keeps the seconds measured before")
    func recordKeepsSeconds() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        store.addWatchTime(videoId: "a", seconds: 60)
        store.record(video("b"))
        store.record(video("a"))
        #expect(store.videos.map(\.id) == ["a", "b"])
        #expect(store.entries.first?.watchedSeconds == 60)
    }

    @Test("remove forgets one video and posts the clear notification with its ID")
    func removePostsNotification() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        store.record(video("b"))
        // Mutex needs macOS 15; the package's floor is 14.
        let posted = OSAllocatedUnfairLock<[String?]>(initialState: [])
        let observer = NotificationCenter.default.addObserver(
            forName: .localWatchHistoryDidClear, object: store, queue: nil
        ) { note in
            let id = note.userInfo?[LocalWatchHistoryStore.removedVideoIdKey] as? String
            posted.withLock { $0.append(id) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        store.remove(videoId: "a")
        store.remove(videoId: "unknown")

        #expect(store.videos.map(\.id) == ["b"])
        #expect(LocalWatchHistoryStore(defaults: defaults).videos.map(\.id) == ["b"])
        #expect(posted.withLock { $0 } == ["a"])
    }

    @Test("fillIn gives an entry with a title its missing channel ID and length, keeping its seconds")
    func fillInMissingChannelId() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let openedAt = Date(timeIntervalSince1970: 5)
        store.record(Video(id: "a", title: "Title a", channelTitle: "Chan"), at: openedAt)
        store.addWatchTime(videoId: "a", seconds: 20)
        store.fillIn(Video(id: "a", title: "Renamed", channelTitle: "Other", channelId: "UC9", duration: 300))
        let entry = store.entries.first
        #expect(entry?.video.channelId == "UC9")
        #expect(entry?.video.duration == 300)
        #expect(entry?.video.title == "Title a")
        #expect(entry?.watchedAt == openedAt)
        #expect(entry?.watchedSeconds == 20)
        #expect(LocalWatchHistoryStore(defaults: defaults).videos.first?.channelId == "UC9")
    }
}
