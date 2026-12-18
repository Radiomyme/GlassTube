import Foundation
import Testing
import os

@testable import SmartTubeCore

// MARK: - LocalFeedbackStoreTests

@MainActor
@Suite("LocalFeedbackStore")
struct LocalFeedbackStoreTests {

    /// A clock that moves one second per reading, so every entry has its own time.
    private final class Clock {
        var seconds: TimeInterval = 819_000_000  // December 2026
        func now() -> Date {
            seconds += 1
            return Date(timeIntervalSinceReferenceDate: seconds)
        }
    }

    private func makeStore(
        _ defaults: UserDefaults = scratchDefaults("LocalFeedbackStoreTests"), capacity: Int = 10
    ) -> LocalFeedbackStore {
        let clock = Clock()
        return LocalFeedbackStore(defaults: defaults, capacity: capacity, now: { clock.now() })
    }

    private func video(_ id: String, channelId: String? = "UC1") -> Video {
        Video(id: id, title: "Title \(id)", channelTitle: "Chan", channelId: channelId)
    }

    @Test("a vote survives a reload, with its channel")
    func roundTrip() throws {
        let defaults = scratchDefaults("LocalFeedbackStoreTests")
        let store = makeStore(defaults)
        store.setVote(.like, for: video("a"))
        store.setVote(.dislike, for: video("b", channelId: nil))
        store.markNotInterested(video("c"))

        let reloaded = makeStore(defaults)
        #expect(reloaded.vote(for: "a") == .like)
        #expect(reloaded.vote(for: "b") == .dislike)
        #expect(reloaded.vote(for: "c") == nil)
        #expect(reloaded.vote(for: "unknown") == nil)
        #expect(reloaded.entries["c"]?.kind == .notInterested)
        #expect(reloaded.entries["a"]?.channelKey == "UC1")
        #expect(reloaded.entries["b"]?.channelKey == "t:Chan")
        #expect(reloaded.entries["b"]?.channelTitle == "Chan")
        #expect(reloaded.entries == store.entries)
    }

    @Test("a new vote replaces the old one")
    func replaces() {
        let store = makeStore()
        store.setVote(.like, for: video("a"))
        store.setVote(.dislike, for: video("a"))
        #expect(store.vote(for: "a") == .dislike)
        #expect(store.entries.count == 1)
    }

    @Test("past the cap, the oldest entry goes first")
    func capEviction() {
        let store = makeStore(capacity: 3)
        for id in ["a", "b", "c"] { store.setVote(.like, for: video(id)) }
        store.setVote(.dislike, for: video("a"))  // "a" is now the newest
        store.markNotInterested(video("d"))
        #expect(Set(store.entries.keys) == ["a", "c", "d"])
    }

    @Test(".none removes a vote but keeps a Not Interested")
    func noneRemovesVotesOnly() {
        let store = makeStore()
        store.setVote(.like, for: video("a"))
        store.markNotInterested(video("b"))
        store.setVote(.none, for: video("a"))
        store.setVote(.none, for: video("b"))
        #expect(store.entries["a"] == nil)
        #expect(store.entries["b"]?.kind == .notInterested)
    }

    @Test("hidden videos are the disliked and the Not Interested ones")
    func hiddenVideoIDs() {
        let store = makeStore()
        store.setVote(.like, for: video("liked"))
        store.setVote(.dislike, for: video("disliked"))
        store.markNotInterested(video("dismissed"))
        #expect(store.hiddenVideoIDs == ["disliked", "dismissed"])
        #expect(store.dislikedVideoIDs == ["disliked"])
        #expect(store.notInterestedVideoIDs == ["dismissed"])
    }

    @Test("an entry another release wrote differently is skipped, the rest load")
    func badEntrySkipped() throws {
        let defaults = scratchDefaults("LocalFeedbackStoreTests")
        let json = #"{"good":{"k":"like","c":"UC1","n":"Chan","t":0},"bad":{"k":"superlike"},"old":{"k":"dislike"}}"#
        defaults.set(Data(json.utf8), forKey: LocalFeedbackStore.defaultsKey)
        let store = makeStore(defaults)
        #expect(Set(store.entries.keys) == ["good", "old"])
        #expect(store.vote(for: "good") == .like)
        #expect(store.entries["old"]?.channelKey.isEmpty == true)
    }

    @Test("a change posts the video's ID; a no-op posts nothing")
    func notificationPosted() {
        let store = makeStore()
        // Mutex needs macOS 15; the package's floor is 14.
        let posted = OSAllocatedUnfairLock<[String?]>(initialState: [])
        let observer = NotificationCenter.default.addObserver(
            forName: .localFeedbackDidChange, object: store, queue: nil
        ) { note in
            let videoId = note.userInfo?["videoId"] as? String
            posted.withLock { $0.append(videoId) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        store.setVote(.like, for: video("a"))
        store.setVote(.none, for: video("b"))  // nothing to remove
        store.markNotInterested(video("c"))
        store.setVote(.none, for: video("a"))

        #expect(posted.withLock { $0 } == ["a", "c", "a"])
    }

    @Test("clear forgets every entry, on disk too")
    func clear() {
        let defaults = scratchDefaults("LocalFeedbackStoreTests")
        let store = makeStore(defaults)
        store.setVote(.like, for: video("a"))
        store.clear()
        #expect(store.entries.isEmpty)
        #expect(makeStore(defaults).entries.isEmpty)
    }

    /// Channel names at the byte cap, in ASCII and in scripts of 3 and 4 UTF-8 bytes a
    /// character: about 142 bytes an entry, ≈ 21 KB on Apple TV, ≈ 57 KB on iPhone.
    @Test(
        "a full store stays small in UserDefaults",
        arguments: [(capacity: 150, maxBytes: 22_000), (capacity: 400, maxBytes: 59_000)],
        [String(repeating: "c", count: 70), String(repeating: "頻", count: 30), String(repeating: "🎸", count: 30)])
    func sizeBudget(limits: (capacity: Int, maxBytes: Int), channelTitle: String) throws {
        let defaults = scratchDefaults("LocalFeedbackStoreTests")
        let store = makeStore(defaults, capacity: limits.capacity)
        for i in 0..<limits.capacity + 10 {
            let channel = Video(
                id: String(format: "vid%08d", i), title: "", channelTitle: channelTitle,
                channelId: "UC" + String(repeating: "x", count: 22))
            store.setVote(.dislike, for: channel)
        }
        #expect(store.entries.count == limits.capacity)
        let bytes = try #require(defaults.data(forKey: LocalFeedbackStore.defaultsKey)).count
        #expect(bytes <= limits.maxBytes)
    }

    @Test("a very long channel name is cut")
    func longChannelTitleCut() {
        let store = makeStore()
        store.setVote(.like, for: Video(id: "a", title: "", channelTitle: String(repeating: "c", count: 500)))
        #expect(store.entries["a"]?.channelTitle.count == LocalFeedbackStore.maxChannelTitleBytes)
    }

    @Test(
        "a long channel name is cut by UTF-8 bytes, on a character boundary",
        arguments: [
            ("頻", 20),  // 3 bytes each
            ("🎸", 15),  // 4 bytes each
            ("e\u{301}", 20),  // one character of 3 bytes
            ("👩‍👩‍👧‍👦", 2),  // one character of 25 bytes
        ])
    func longChannelTitleCutByBytes(character: String, kept: Int) {
        let store = makeStore()
        store.setVote(.like, for: Video(id: "a", title: "", channelTitle: String(repeating: character, count: 100)))
        let title = store.entries["a"]?.channelTitle ?? ""
        #expect(title == String(repeating: character, count: kept))
        #expect(title.utf8.count <= LocalFeedbackStore.maxChannelTitleBytes)
    }

    @Test("a short channel name is kept whole")
    func shortChannelTitleKept() {
        #expect(LocalFeedbackStore.cut("Chaîne 頻道 🎸") == "Chaîne 頻道 🎸")
    }
}
