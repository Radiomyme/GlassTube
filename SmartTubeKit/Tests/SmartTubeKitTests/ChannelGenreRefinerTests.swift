import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeKit

// MARK: - ChannelGenreRefiner
//
// A scratch profile with two channels watched 10 minutes or more this year and no genre, and a
// fake intelligence that answers with genres (plus one for a channel it wasn't asked about).

@MainActor
private final class RefinerClock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

/// Answers every classification with `answer` and counts the requests. `onClassify` runs during
/// the request, as if the user acted while the model works.
@MainActor
private final class FakeGenreIntelligence: TasteIntelligence {
    var answer: [String: Genre]
    private(set) var asked: [[String]] = []
    var onClassify: (@MainActor () async -> Void)?

    init(answer: [String: Genre]) { self.answer = answer }

    func classifyChannels(_ items: [ChannelSample]) async -> [String: Genre] {
        asked.append(items.map(\.key))
        await onClassify?()
        return answer
    }

    func recapText(_ stats: RecapStats, facts: RecapFacts, locale: Locale) -> RecapText? { nil }

    func becauseLines(_ queries: [BecauseQuery], locale: Locale) -> [String: String] { [:] }
}

@MainActor
@Suite("ChannelGenreRefiner")
struct ChannelGenreRefinerTests {
    private static let start = Date(timeIntervalSince1970: 1_797_595_200)  // 2026-12-18 12:00 UTC

    private let clock = RefinerClock(Self.start)
    private let profile: LocalProfile

    init() {
        let defaults = scratchDefaults("ChannelGenreRefiner")
        var calendar = Calendar(identifier: .gregorian)
        if let paris = TimeZone(identifier: "Europe/Paris") { calendar.timeZone = paris }
        let clock = clock
        let now: () -> Date = { clock.date }
        profile = LocalProfile(
            stats: WatchStatsStore(defaults: defaults, calendar: calendar, now: now),
            feedback: LocalFeedbackStore(defaults: defaults),
            channelGenres: ChannelGenreStore(defaults: defaults, now: now),
            history: LocalWatchHistoryStore(defaults: defaults, now: now),
            followedChannelIDs: { [] }, defaults: defaults, calendar: calendar, now: now)
        for (index, channel) in ["UCmusic", "UCgames"].enumerated() {
            let video = Video(id: "v\(index)", title: "Video \(index)", channelTitle: channel, channelId: channel)
            profile.record(
                WatchSlice(
                    context: WatchContext(video: video, isShortsPlayer: false), watchSeconds: 900,
                    listenSeconds: 0, countsAsPlay: true, endedAt: Self.start))
        }
    }

    private func refine(_ intelligence: any TasteIntelligence) async {
        await ChannelGenreRefiner.refineIfDue(profile: profile, intelligence: intelligence, now: clock.date)
    }

    @Test("writes the asked channels' genres as .ai and marks the day")
    func writesAIGenres() async {
        let fake = FakeGenreIntelligence(answer: ["UCmusic": .music, "UCgames": .gaming, "UCother": .news])
        await refine(fake)

        #expect(fake.asked.map { Set($0) } == [["UCmusic", "UCgames"]])
        #expect(profile.channelGenres.genre(for: "UCmusic")?.genre == .music)
        #expect(profile.channelGenres.genre(for: "UCmusic")?.source == .ai)
        #expect(profile.channelGenres.genre(for: "UCgames")?.genre == .gaming)
        #expect(profile.channelGenres.genre(for: "UCother") == nil)
        #expect(profile.channelGenres.lastRefinedAt == Self.start)
    }

    @Test("runs at most once in 24 hours")
    func onceADay() async {
        let fake = FakeGenreIntelligence(answer: [:])
        await refine(fake)
        #expect(fake.asked.count == 1)

        clock.date = Self.start.addingTimeInterval(23 * 3_600)
        await refine(fake)
        #expect(fake.asked.count == 1)

        clock.date = Self.start.addingTimeInterval(24 * 3_600)
        await refine(fake)
        #expect(fake.asked.count == 2)
        #expect(profile.channelGenres.lastRefinedAt == clock.date)
    }

    @Test("the templates change no genre but still count the day")
    func templatesStillMark() async {
        await refine(TemplateTasteIntelligence())
        #expect(profile.channelGenres.genres.isEmpty)
        #expect(profile.channelGenres.lastRefinedAt == Self.start)

        let fake = FakeGenreIntelligence(answer: ["UCmusic": .music])
        await refine(fake)
        #expect(fake.asked.isEmpty)
    }

    @Test("no channel to classify: no request, the day counts")
    func nothingToAsk() async {
        profile.channelGenres.setAIGenres(["UCmusic": .music, "UCgames": .gaming])
        let fake = FakeGenreIntelligence(answer: ["UCmusic": .news])
        await refine(fake)
        #expect(fake.asked.isEmpty)
        #expect(profile.channelGenres.lastRefinedAt == Self.start)
    }

    @Test("an erase during the request drops its answer")
    func eraseDuringRequest() async {
        let fake = FakeGenreIntelligence(answer: ["UCmusic": .music])
        let profile = profile
        fake.onClassify = { profile.eraseAll() }
        await refine(fake)
        #expect(fake.asked.count == 1)
        #expect(profile.channelGenres.genres.isEmpty)
        #expect(profile.channelGenres.lastRefinedAt == nil)
    }

    @Test("an erase, then another refinement, during the request still drops its answer")
    func eraseThenRefineDuringRequest() async {
        let fake = FakeGenreIntelligence(answer: ["UCmusic": .music, "UCgames": .gaming])
        let profile = profile
        let clock = clock
        fake.onClassify = {
            profile.eraseAll()
            // Home's `.task` comes back a minute later and marks the day again.
            clock.date = Self.start.addingTimeInterval(60)
            await ChannelGenreRefiner.refineIfDue(
                profile: profile, intelligence: TemplateTasteIntelligence(), now: clock.date)
        }
        await refine(fake)
        #expect(fake.asked.count == 1)
        #expect(profile.channelGenres.genres.isEmpty)
        #expect(profile.channelGenres.lastRefinedAt == Self.start.addingTimeInterval(60))
    }

    @Test("genres are learned only with Watch History and Learn From What I Watch on")
    func learnsOnlyWithHistoryAndPersonalization() {
        var settings = AppSettings()
        settings.historyState = .enabled
        settings.personalizationEnabled = true
        #expect(AppServices.learnsGenres(settings))

        settings.personalizationEnabled = false
        #expect(!AppServices.learnsGenres(settings))

        settings.personalizationEnabled = true
        for state in AppSettings.HistoryState.allCases where state != .enabled {
            settings.historyState = state
            #expect(!AppServices.learnsGenres(settings))
        }
    }
}
