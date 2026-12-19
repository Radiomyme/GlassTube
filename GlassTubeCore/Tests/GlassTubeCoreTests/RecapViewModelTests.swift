import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - RecapViewModelTests
//
// The Recap screen's state: the template at once, then the written text; the text cache; the
// genre refinement hook; a period change while the text is being written; and an erase.

@MainActor
private final class RecapTestClock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

/// An intelligence that writes "AI <period key>" and can hold its first Recap call until released.
@MainActor
private final class FakeRecapIntelligence: TasteIntelligence {
    private(set) var recapCalls: [RecapPeriod] = []
    var holdsFirstCall = false
    var reply: (RecapPeriod) -> RecapText? = { period in
        RecapText(
            headline: "AI \(period.key)", persona: "Couch Captain", summary: "Written for \(period.key).",
            source: .appleIntelligence)
    }
    private var held: CheckedContinuation<Void, Never>?

    var isHolding: Bool { held != nil }

    func classifyChannels(_ items: [ChannelSample]) -> [String: Genre] { [:] }

    func recapText(_ stats: RecapStats, facts: RecapFacts, locale: Locale) async -> RecapText? {
        recapCalls.append(stats.period)
        if holdsFirstCall, recapCalls.count == 1 {
            await withCheckedContinuation { held = $0 }
        }
        return reply(stats.period)
    }

    func becauseLines(_ queries: [BecauseQuery], locale: Locale) -> [String: String] { [:] }

    func release() {
        held?.resume()
        held = nil
    }
}

@MainActor
@Suite("RecapViewModel")
struct RecapViewModelTests {
    private let english = Locale(identifier: "en_US")
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        if let paris = TimeZone(identifier: "Europe/Paris") { calendar.timeZone = paris }
        return calendar
    }()

    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 20)) ?? .distantPast
    }

    private struct Fixture {
        let profile: LocalProfile
        let defaults: UserDefaults
    }

    /// A profile in a scratch suite, with `watchSeconds` of one channel today.
    private func makeProfile(watchSeconds: Double = 900) -> Fixture {
        let defaults = scratchDefaults("RecapViewModelTests")
        let now = today
        let clock: () -> Date = { now }
        let profile = LocalProfile(
            stats: WatchStatsStore(defaults: defaults, limits: .phone, calendar: calendar, now: clock),
            feedback: LocalFeedbackStore(defaults: defaults, now: clock),
            channelGenres: ChannelGenreStore(defaults: defaults, now: clock),
            history: LocalWatchHistoryStore(defaults: defaults, now: clock),
            followedChannelIDs: { [] }, defaults: defaults, calendar: calendar, now: clock)
        if watchSeconds > 0 { record(watchSeconds, on: profile) }
        return Fixture(profile: profile, defaults: defaults)
    }

    private func record(_ seconds: Double, on profile: LocalProfile, at date: Date? = nil) {
        let context = WatchContext(
            videoId: "v1", title: "Video one", channelTitle: "Chan", channelKey: "UC1", duration: 1_200)
        profile.record(
            WatchSlice(
                context: context, watchSeconds: seconds, listenSeconds: 0, countsAsPlay: true, endedAt: date ?? today))
    }

    private func makeViewModel(
        _ fixture: Fixture, intelligence: FakeRecapIntelligence,
        refineGenres: (@MainActor () async -> Void)? = nil
    ) -> RecapViewModel {
        let now = today
        return RecapViewModel(
            profile: fixture.profile, intelligence: { intelligence }, refineGenres: refineGenres,
            defaults: fixture.defaults, locale: english, calendar: calendar, now: { now })
    }

    private func cachedKeys(_ defaults: UserDefaults) -> Set<String> {
        guard let data = defaults.data(forKey: LocalProfile.recapTextCacheKey),
            let cache = try? JSONDecoder().decode([String: CachedRecapText].self, from: data)
        else { return [] }
        return Set(cache.keys)
    }

    // MARK: Text

    @Test("the template shows at once, then the written text replaces it")
    func templateThenWrittenText() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        intelligence.holdsFirstCall = true
        let model = makeViewModel(fixture, intelligence: intelligence)

        #expect(model.period == .month(year: 2026, month: 12))
        #expect(model.stats.totalSeconds == 900)
        #expect(model.text == RecapTemplateWriter.write(model.stats, locale: english))
        #expect(model.text.source == .template)
        #expect(!model.isWriting)

        let load = Task { await model.load() }
        await waitForTasks { intelligence.isHolding }
        #expect(model.isWriting)
        #expect(model.text.source == .template)

        intelligence.release()
        await load.value
        #expect(!model.isWriting)
        #expect(model.text.headline == "AI m-2026-12")
        #expect(model.text.source == .appleIntelligence)
        #expect(cachedKeys(fixture.defaults) == ["m-2026-12"])
    }

    @Test("a cache hit shows the stored text without a second call")
    func cacheHit() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        await makeViewModel(fixture, intelligence: intelligence).load()
        #expect(intelligence.recapCalls.count == 1)

        let again = makeViewModel(fixture, intelligence: intelligence)
        #expect(again.text.source == .template)
        await again.load()
        #expect(intelligence.recapCalls.count == 1)
        #expect(again.text.headline == "AI m-2026-12")

        // Five more minutes change the signature: the text is written again.
        record(300, on: fixture.profile)
        await again.load()
        #expect(intelligence.recapCalls.count == 2)
    }

    @Test("a template answer is shown but not cached")
    func templateNotCached() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        intelligence.reply = { _ in RecapText(headline: "T", persona: nil, summary: "S", source: .template) }
        let model = makeViewModel(fixture, intelligence: intelligence)
        await model.load()
        #expect(model.text.headline == "T")
        #expect(cachedKeys(fixture.defaults).isEmpty)
    }

    @Test("without enough data the template stays and nothing is asked")
    func notEnoughData() async {
        let fixture = makeProfile(watchSeconds: 120)
        let intelligence = FakeRecapIntelligence()
        let model = makeViewModel(fixture, intelligence: intelligence)
        await model.load()
        #expect(!model.stats.hasEnoughData)
        #expect(model.text.source == .template)
        #expect(intelligence.recapCalls.isEmpty)
    }

    @Test("the cache keeps the two most recently written periods")
    func cacheCapacity() async {
        let fixture = makeProfile()
        let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 20)) ?? .distantPast
        record(900, on: fixture.profile, at: november)
        let intelligence = FakeRecapIntelligence()
        let clock = RecapTestClock(today)
        let model = RecapViewModel(
            profile: fixture.profile, intelligence: { intelligence }, defaults: fixture.defaults, locale: english,
            calendar: calendar, now: { clock.date })
        await model.load()
        for period in [RecapPeriod.year(2026), .month(year: 2026, month: 11)] {
            clock.date += 60
            model.period = period
            await model.load()
            #expect(model.text.headline == "AI \(period.key)")
        }
        #expect(cachedKeys(fixture.defaults) == ["y-2026", "m-2026-11"])

        clock.date += 60
        model.period = .month(year: 2026, month: 12)
        await model.load()
        #expect(model.text.headline == "AI m-2026-12")
        #expect(intelligence.recapCalls.count == 4)  // December was evicted, so it is written again
        #expect(cachedKeys(fixture.defaults) == ["m-2026-11", "m-2026-12"])
    }

    // MARK: Period

    @Test("a period change during the await doesn't apply the old period's text")
    func periodChangeDuringAwait() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        intelligence.holdsFirstCall = true
        let model = makeViewModel(fixture, intelligence: intelligence)

        let monthLoad = Task { await model.load() }
        await waitForTasks { intelligence.isHolding }
        model.period = .year(2026)
        #expect(model.stats.period == .year(2026))  // the new period's stats and template at once
        #expect(model.text.source == .template)
        #expect(!model.isWriting)

        await model.load()  // the view's .task(id: period)
        #expect(model.text.headline == "AI y-2026")
        intelligence.release()
        await monthLoad.value
        #expect(model.period == .year(2026))
        #expect(model.text.headline == "AI y-2026")
        #expect(!model.isWriting)
        #expect(intelligence.recapCalls == [.month(year: 2026, month: 12), .year(2026)])
    }

    @Test("a period change starts no load of its own: the view's one load refines and writes once")
    func periodChangeLoadsOnce() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        var refinements = 0
        let model = makeViewModel(fixture, intelligence: intelligence) { refinements += 1 }
        model.period = .year(2026)
        await model.load()
        // Give any stray task the model might have started a chance to run.
        for _ in 0..<50 { await Task.yield() }
        #expect(refinements == 1)
        #expect(intelligence.recapCalls == [.year(2026)])
        #expect(model.text.headline == "AI y-2026")
    }

    // MARK: Intelligence setting

    @Test("with the template intelligence a cached model text isn't shown")
    func templateIntelligenceSkipsCache() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        await makeViewModel(fixture, intelligence: intelligence).load()
        #expect(cachedKeys(fixture.defaults) == ["m-2026-12"])

        let now = today
        let model = RecapViewModel(
            profile: fixture.profile, intelligence: { TemplateTasteIntelligence() }, defaults: fixture.defaults,
            locale: english, calendar: calendar, now: { now })
        await model.load()
        #expect(model.text.source == .template)
        #expect(model.text == RecapTemplateWriter.write(model.stats, locale: english))
    }

    // MARK: Erasing

    @Test("an erase while the text is being written neither caches nor shows it")
    func eraseDuringWrite() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        intelligence.holdsFirstCall = true
        let model = makeViewModel(fixture, intelligence: intelligence)

        let load = Task { await model.load() }
        await waitForTasks { intelligence.isHolding }
        fixture.profile.eraseAll()
        await waitForTasks { model.stats.totalSeconds == 0 }  // the model heard the erase
        intelligence.release()
        await load.value
        #expect(cachedKeys(fixture.defaults).isEmpty)
        #expect(model.text.source == .template)
        #expect(!model.isWriting)
    }

    @Test("a text written across an erase is dropped even before the erase is heard")
    func eraseNotYetHeard() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        intelligence.holdsFirstCall = true
        let model = makeViewModel(fixture, intelligence: intelligence)

        let load = Task { await model.load() }
        await waitForTasks { intelligence.isHolding }
        fixture.profile.stats.clear()  // the figures are gone, whatever the notification's timing
        intelligence.release()
        await load.value
        #expect(cachedKeys(fixture.defaults).isEmpty)
        #expect(model.text.source == .template)
        #expect(model.stats.totalSeconds == 0)
        #expect(!model.isWriting)
    }

    @Test("an erase shows the empty stats and clears this model's cache")
    func eraseClearsCache() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        let model = makeViewModel(fixture, intelligence: intelligence)
        await model.load()
        #expect(model.text.source == .appleIntelligence)

        fixture.profile.eraseAll()
        await waitForTasks { model.text.source == .template }
        #expect(model.stats.totalSeconds == 0)
        #expect(cachedKeys(fixture.defaults).isEmpty)
    }

    // MARK: Genres

    @Test("the genre refinement runs before the stats are computed")
    func refineGenresFirst() async {
        let fixture = makeProfile()
        let intelligence = FakeRecapIntelligence()
        var refinements = 0
        let model = makeViewModel(fixture, intelligence: intelligence) {
            refinements += 1
            fixture.profile.channelGenres.setAIGenres(["UC1": .gaming])
        }
        #expect(model.stats.topGenres.first?.genre == .other)
        await model.load()
        #expect(refinements == 1)
        #expect(model.stats.topGenres.first?.genre == .gaming)
    }

    @Test("the profile's stats for an entry card")
    func profileRecapStats() {
        let fixture = makeProfile()
        let stats = fixture.profile.recapStats(.year(2026), now: today, calendar: calendar)
        #expect(stats.period == .year(2026))
        #expect(stats.watchSeconds == 900)
        #expect(stats.topChannels.first?.key == "UC1")
        #expect(stats.countingSince != nil)
    }
}
