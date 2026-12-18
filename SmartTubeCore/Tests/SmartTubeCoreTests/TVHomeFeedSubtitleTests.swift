import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TVHomeFeedSubtitleTests
//
// The "Because you watch" lines a writer gave don't outlive it: "Use Apple Intelligence" turned
// off, Home forgets them (`forgetWrittenSubtitles`), and a write still running then keeps none.

@Suite("tvOS Home feed: written subtitles")
@MainActor
struct TVHomeFeedSubtitleTests {

    @MainActor
    private final class Writer {
        var prefix: String?
        func lines(_ rows: [BecauseRow]) -> [String: String] {
            guard let prefix else { return [:] }
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.rowID, "\(prefix) \($0.channelTitle)") })
        }
    }

    /// The model's writer, holding its answer until `release()`; turned off, it writes nothing.
    @MainActor
    private final class SlowWriter {
        var turnedOff = false
        private var held: [CheckedContinuation<Void, Never>] = []
        private(set) var answered = false
        var isHolding: Bool { !held.isEmpty }

        func lines(_ rows: [BecauseRow]) async -> [String: String] {
            guard !turnedOff else { return [:] }
            await withCheckedContinuation { held.append($0) }
            answered = true
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.rowID, "Model \($0.channelTitle)") })
        }

        func release() {
            held.forEach { $0.resume() }
            held = []
        }
    }

    private func subtitles(_ vm: TVHomeFeedViewModel) -> [String?] {
        vm.feed.rows.filter { $0.kind == .becauseYouWatch }.map(\.subtitle)
    }

    @Test("Forgetting the written lines drops them, and the current writer writes the rows again")
    func forgetWrittenSubtitles() async {
        let (profile, history) = seededHomeProfile(10)
        let vm = makeHomeViewModel(
            api: homeSuggestionsMock(history), localHistory: { profile.history.videos }, profile: profile)
        let writer = Writer()
        writer.prefix = "Model"
        vm.becauseLineWriter = { writer.lines($0) }
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { subtitles(vm).contains("Model c2") }

        // Turned off: the templates write no line.
        writer.prefix = nil
        vm.forgetWrittenSubtitles()
        #expect(!subtitles(vm).isEmpty)
        #expect(subtitles(vm).allSatisfy { $0 == nil })

        // Turned on again: written anew, not taken from a cache.
        writer.prefix = "Again"
        vm.forgetWrittenSubtitles()
        await waitForTasks { subtitles(vm) == ["Again c2", "Again c3"] }
        #expect(subtitles(vm) == ["Again c2", "Again c3"])
    }

    @Test("Lines a writer gives after it was turned off are dropped")
    func forgetWhileWriting() async {
        let (profile, history) = seededHomeProfile(10)
        let vm = makeHomeViewModel(
            api: homeSuggestionsMock(history), localHistory: { profile.history.videos }, profile: profile)
        let writer = SlowWriter()
        vm.becauseLineWriter = { await writer.lines($0) }
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { writer.isHolding }

        // Turned off while the model is still writing; then its answer comes.
        writer.turnedOff = true
        vm.forgetWrittenSubtitles()
        writer.release()
        await waitForTasks { writer.answered }

        #expect(!subtitles(vm).isEmpty)
        #expect(subtitles(vm).allSatisfy { $0 == nil })
        #expect(vm.becauseSubtitleCache.isEmpty)
    }
}
