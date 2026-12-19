import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - RecapTextTests
//
// The Recap text without a model (templates), the facts a model gets and is checked against,
// the guard on its output, and the fallback to the templates. Strings come out in English under
// `swift test`.

/// Recap stats with a chosen persona and figures (the memberwise init, without `make`).
func recapStatsFixture(
    period: RecapPeriod = .month(year: 2026, month: 12), persona: RecapPersona = .balanced,
    watch: Int = 7_200, listen: Int = 0, shorts: Int = 0, streak: Int = 0, peakHour: Int? = 21,
    channels: [RecapChannel]? = nil, genres: [RecapGenre]? = nil, change: Double? = nil, channelCount: Int = 3
) -> RecapStats {
    let regular = max(watch + listen, 1)
    let defaultChannels = [
        RecapChannel(
            key: "UCa", title: "Alpha Channel", seconds: 3_600, plays: 4, share: 3_600 / Double(regular),
            sampleVideoId: "a1"),
        RecapChannel(key: "UCb", title: "Beta", seconds: 1_800, plays: 2, share: 1_800 / Double(regular)),
    ]
    let defaultGenres = [
        RecapGenre(genre: .music, seconds: 3_600, share: 0.5), RecapGenre(genre: .tech, seconds: 1_800, share: 0.25),
    ]
    return RecapStats(
        period: period, countingSince: nil, watchSeconds: watch, listenSeconds: listen, shortsSeconds: shorts,
        plays: 6, shortsPlays: 0, series: [], peakHour: peakHour, activeDays: streak, longestStreak: streak,
        channelCount: channelCount, topChannels: channels ?? defaultChannels, topGenres: genres ?? defaultGenres,
        topVideos: [], change: change, persona: persona, traits: [])
}

/// A primary intelligence that answers with fixed values.
private struct StubIntelligence: TasteIntelligence {
    var recap: RecapText?
    var genres: [String: Genre] = [:]
    var lines: [String: String] = [:]

    func classifyChannels(_ items: [ChannelSample]) -> [String: Genre] { genres }
    func recapText(_ stats: RecapStats, facts: RecapFacts, locale: Locale) -> RecapText? { recap }
    func becauseLines(_ queries: [BecauseQuery], locale: Locale) -> [String: String] { lines }
}

@Suite("Recap templates")
struct RecapTemplateWriterTests {
    private let english = Locale(identifier: "en_US")

    private static let personas: [RecapPersona] = [
        .nightOwl, .listener, .genreFan(.music), .loyal(channel: "Alpha Channel"), .explorer, .shortsSurfer,
        .balanced,
    ]

    @Test("every persona gets a headline, a persona name and a summary with the formatted total", arguments: personas)
    func everyPersona(persona: RecapPersona) {
        for period in [RecapPeriod.month(year: 2026, month: 12), .year(2026)] {
            let stats = recapStatsFixture(period: period, persona: persona, listen: 1_800, shorts: 600)
            let text = RecapTemplateWriter.write(stats, locale: english)
            #expect(!text.headline.isEmpty)
            #expect(text.headline.count <= RecapText.headlineLimit)
            #expect(text.persona == persona.displayName)
            #expect(text.summary.contains(RecapFacts.duration(stats.totalSeconds, locale: english)))
            #expect(text.summary.count <= RecapText.summaryLimit)
            #expect(text.source == .template)
            for headline in RecapTemplateWriter.headlines(for: stats) { #expect(!headline.isEmpty) }
        }
    }

    @Test("the summary names the top channel and genre, then listening and the streak when they matter")
    func summarySentences() {
        let stats = recapStatsFixture(watch: 3_600, listen: 3_600, streak: 4)
        let summary = RecapTemplateWriter.write(stats, locale: english).summary
        #expect(summary.hasPrefix("You spent 2 hr on GlassTube."))
        #expect(summary.contains("Alpha Channel led the way with 1 hr."))
        #expect(summary.contains("Your favourite genre was Music (50%)."))
        #expect(summary.contains("You listened for 1 hr"))
        #expect(summary.contains("4 days"))

        let quiet = RecapTemplateWriter.write(
            recapStatsFixture(listen: 0, streak: 2, genres: [RecapGenre(genre: .other, seconds: 7_200, share: 1)]),
            locale: english
        ).summary
        #expect(!quiet.contains("listened"))
        #expect(!quiet.contains("streak"))
        #expect(!quiet.contains("genre"))
    }

    @Test("a long channel name still gives a headline and a summary within their limits")
    func longNamesFit() {
        let name = String(repeating: "Very Long Channel Name ", count: 12)
        let channel = RecapChannel(key: "UCa", title: name, seconds: 3_600, plays: 1, share: 0.5)
        let stats = recapStatsFixture(persona: .loyal(channel: name), streak: 5, channels: [channel])
        let text = RecapTemplateWriter.write(stats, locale: english)
        #expect(text.headline.count <= RecapText.headlineLimit)
        #expect((text.persona ?? "").count <= RecapText.personaLimit)
        #expect(text.summary.count <= RecapText.summaryLimit)
        #expect(text.summary.contains(RecapFacts.duration(stats.totalSeconds, locale: english)))
    }

    @Test("the headline variant is stable for a period and follows the UTF-8 byte sum of its key")
    func stableVariant() {
        #expect(RecapTemplateWriter.stableHash("ab") == 97 + 98)
        let stats = recapStatsFixture(persona: .listener)
        let first = RecapTemplateWriter.write(stats, locale: english)
        #expect(RecapTemplateWriter.write(stats, locale: english) == first)
        let variants = RecapTemplateWriter.headlines(for: stats)
        let index = RecapTemplateWriter.stableHash(stats.period.key) % variants.count
        #expect(first.headline == variants[index])
    }

    @Test("the night owl's first headline names the period")
    func nightOwlPeriod() {
        let month = RecapTemplateWriter.headlines(for: recapStatsFixture(persona: .nightOwl))
        let year = RecapTemplateWriter.headlines(for: recapStatsFixture(period: .year(2026), persona: .nightOwl))
        #expect(month.first == "A month of late nights")
        #expect(year.first == "A year of late nights")
    }
}

@Suite("Recap facts and guard")
struct RecapFactsTests {
    private let english = Locale(identifier: "en_US")

    @Test("facts list the figures, formatted for the locale, and every number they contain")
    func factsLines() {
        let stats = recapStatsFixture(persona: .genreFan(.music), listen: 1_800, streak: 4, change: 0.25)
        let facts = RecapFacts.make(stats: stats, locale: english)
        #expect(facts.lines.first == "Period: the month of December 2026")
        #expect(facts.lines.contains("Total time: 2 hr, 30 min"))
        #expect(facts.lines.contains("Top channels, most watched first: Alpha Channel (1 hr); Beta (30 min)"))
        #expect(facts.lines.contains("Top genres, most watched first: Music (50%); Tech (25%)"))
        #expect(facts.lines.contains("Change vs last month: +25%"))
        #expect(facts.lines.contains("Longest streak: 4 days in a row"))
        #expect(facts.lines.contains("Persona: Music Fan"))
        #expect(facts.channelNames == ["Alpha Channel", "Beta"])
        #expect(facts.allowedNumbers.isSuperset(of: ["2026", "2", "30", "1", "50", "25", "4"]))
        #expect(!facts.allowedNumbers.contains("17"))

        let french = RecapFacts.make(stats: stats, locale: Locale(identifier: "fr_FR"))
        #expect(french.lines.contains("Total time: \(RecapFacts.duration(9_000, locale: Locale(identifier: "fr_FR")))"))
    }

    @Test("a number that is only in a label, such as a rank, is not allowed")
    func labelNumbersNotAllowed() {
        let channels = ["Alpha", "Beta", "Gamma"].enumerated().map { index, title in
            RecapChannel(key: "UC\(index)", title: title, seconds: 3_600, plays: 1, share: 0.3)
        }
        let genres = [
            RecapGenre(genre: .other, seconds: 3_600, share: 0.5),
            RecapGenre(genre: .music, seconds: 1_800, share: 0.25),
        ]
        let stats = recapStatsFixture(channels: channels, genres: genres, channelCount: 4)
        let facts = RecapFacts.make(stats: stats, locale: english)
        #expect(facts.lines.allSatisfy { RecapFacts.numbers(in: $0.prefix { $0 != ":" }).isEmpty })
        #expect(facts.lines.contains("Top genres, most watched first: Music (25%)"))
        #expect(!facts.allowedNumbers.contains("3"))
        let invented = RecapText(
            headline: "Alpha all month", persona: nil, summary: "You watched 3 videos of Alpha.",
            source: .appleIntelligence)
        #expect(RecapTextGuard.validate(invented, facts: facts) == nil)

        let labelled = RecapFacts(lines: ["Top 3 channel: Alpha", "Total time: 12 hr"])
        #expect(labelled.allowedNumbers == ["12"])
    }

    @Test("numbers lose their leading zeros")
    func numbers() {
        #expect(RecapFacts.numbers(in: "08:05, 2026 and 0") == ["8", "5", "2026", "0"])
        #expect(RecapFacts.numbers(in: "no digits").isEmpty)
    }

    @Test("the prompt stays under 1,200 characters by dropping the last facts")
    func promptLength() {
        let lines = (1...80).map { "Fact \($0): " + String(repeating: "x", count: 20) }
        let prompt = RecapPromptBuilder.prompt(facts: RecapFacts(lines: lines), languageName: "French")
        #expect(prompt.count <= RecapPromptBuilder.maximumLength)
        #expect(prompt.hasPrefix("Write the recap in French"))
        #expect(prompt.contains("- Fact 1: "))
        #expect(!prompt.contains("Fact 80:"))

        let short = RecapPromptBuilder.prompt(facts: RecapFacts(lines: ["Total time: 2 hr"]), languageName: "English")
        #expect(short.hasSuffix("- Total time: 2 hr"))
    }

    @Test("the guard rejects empty text and numbers that aren't in the facts")
    func guardRejects() {
        let facts = RecapFacts(lines: ["Total time: 12 hr, 5 min", "Period: the month of December 2026"])
        let good = RecapText(
            headline: "Twelve hours of joy", persona: "Night Owl",
            summary: "You spent 12 hr, 5 min watching in December 2026.", source: .appleIntelligence)
        #expect(RecapTextGuard.validate(good, facts: facts) == good)

        var invented = good
        invented.summary = "You watched 37 videos in 12 hours."
        #expect(RecapTextGuard.validate(invented, facts: facts) == nil)
        var inventedHeadline = good
        inventedHeadline.headline = "Top 10 moments"
        #expect(RecapTextGuard.validate(inventedHeadline, facts: facts) == nil)
        var inventedPersona = good
        inventedPersona.persona = "Fan #1"
        #expect(RecapTextGuard.validate(inventedPersona, facts: facts) == nil)
        var empty = good
        empty.summary = "  \n "
        #expect(RecapTextGuard.validate(empty, facts: facts) == nil)
        var noHeadline = good
        noHeadline.headline = "\"\""
        #expect(RecapTextGuard.validate(noHeadline, facts: facts) == nil)
    }

    @Test("the guard tidies and clamps every part to its length")
    func guardClamps() throws {
        let facts = RecapFacts(lines: ["Total time: 12 hr"])
        let long = RecapText(
            headline: "\"" + String(repeating: "word ", count: 30) + "\"",
            persona: String(repeating: "Nick ", count: 20),
            summary: String(repeating: "A sentence about your month. ", count: 20) + "\n",
            source: .appleIntelligence)
        let checked = try #require(RecapTextGuard.validate(long, facts: facts))
        #expect(checked.headline.count <= RecapText.headlineLimit)
        #expect(checked.headline.hasSuffix("…"))
        #expect(!checked.headline.hasPrefix("\""))
        #expect((checked.persona ?? "").count <= RecapText.personaLimit)
        #expect(checked.summary.count <= RecapText.summaryLimit)
        #expect(checked.summary.hasSuffix("month."))  // cut at the end of a sentence
        #expect(checked.source == .appleIntelligence)

        var blankPersona = long
        blankPersona.persona = "  "
        #expect(RecapTextGuard.validate(blankPersona, facts: facts)?.persona == nil)
        #expect(RecapTextGuard.clamp("  short  ", to: 10) == "short")
    }
}

@Suite("FallbackTasteIntelligence")
struct FallbackTasteIntelligenceTests {
    private let english = Locale(identifier: "en_US")

    private func recap(using primary: StubIntelligence) async -> (RecapText?, RecapStats) {
        let stats = recapStatsFixture()
        let facts = RecapFacts.make(stats: stats, locale: english)
        let text = await FallbackTasteIntelligence(primary: primary).recapText(stats, facts: facts, locale: english)
        return (text, stats)
    }

    @Test("no text from the primary gives the template")
    func nilGivesTemplate() async {
        let (text, stats) = await recap(using: StubIntelligence(recap: nil))
        #expect(text == RecapTemplateWriter.write(stats, locale: english))
    }

    @Test("a text with an invented number gives the template")
    func badTextGivesTemplate() async {
        let bad = RecapText(
            headline: "Wow", persona: nil, summary: "You watched 999 videos.", source: .appleIntelligence)
        let (text, stats) = await recap(using: StubIntelligence(recap: bad))
        #expect(text == RecapTemplateWriter.write(stats, locale: english))
        #expect(text?.source == .template)
    }

    @Test("a good text is kept, tidied")
    func goodTextKept() async {
        let good = RecapText(
            headline: " A month with Alpha Channel ", persona: "Tune Hunter",
            summary: "Alpha Channel kept you company for 1 hr in December 2026.", source: .appleIntelligence)
        let (text, _) = await recap(using: StubIntelligence(recap: good))
        #expect(text?.headline == "A month with Alpha Channel")
        #expect(text?.summary == good.summary)
        #expect(text?.source == .appleIntelligence)
    }

    @Test("genres and lines for ids that weren't asked for are dropped")
    func outOfListDropped() async {
        let primary = StubIntelligence(
            genres: ["UCa": .music, "UCzz": .news],
            lines: ["because.UCa": "  Songs you keep coming back to  ", "because.zz": "Nope", "because.UCb": " "])
        let fallback = FallbackTasteIntelligence(primary: primary)
        let genres = await fallback.classifyChannels([ChannelSample(key: "UCa", title: "A", recentTitles: [])])
        #expect(genres == ["UCa": .music])
        #expect(await fallback.classifyChannels([]).isEmpty)

        let queries = [
            BecauseQuery(rowID: "because.UCa", channelTitle: "A", candidateTitles: []),
            BecauseQuery(rowID: "because.UCb", channelTitle: "B", candidateTitles: []),
        ]
        let lines = await fallback.becauseLines(queries, locale: english)
        #expect(lines == ["because.UCa": "Songs you keep coming back to"])
    }

    @Test("the template intelligence has no genre or line opinions")
    func templateIntelligence() async {
        let intelligence: any TasteIntelligence = TemplateTasteIntelligence()
        let sample = ChannelSample(key: "UCa", title: "A", recentTitles: [])
        let query = BecauseQuery(rowID: "r", channelTitle: "A", candidateTitles: (1...8).map { "T\($0)" })
        #expect(query.candidateTitles.count == BecauseQuery.titleLimit)
        #expect(await intelligence.classifyChannels([sample]).isEmpty)
        #expect(await intelligence.becauseLines([query], locale: english).isEmpty)
    }

    @Test("every status has a line to show")
    func statusText() {
        let statuses: [IntelligenceStatus] = [
            .available, .turnedOff, .deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady,
            .unsupportedLanguage, .unavailableOnThisDevice,
        ]
        for status in statuses { #expect(!status.displayText.isEmpty) }
        #expect(IntelligenceStatus.unavailableOnThisDevice.displayText.contains("Apple TV"))
    }
}
