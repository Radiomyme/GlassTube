import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TVHomeFeedSubtitleTests
//
// The "Because you watch" lines a writer gave don't outlive it: "Use Apple Intelligence" turned
// off, Home forgets them (`forgetWrittenSubtitles`).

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
}
