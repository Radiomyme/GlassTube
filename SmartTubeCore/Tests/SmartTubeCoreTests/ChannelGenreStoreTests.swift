import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - ChannelGenreStoreTests
//
// Per-channel genres on the device: source priority (rules < ai < category), rules votes,
// the weak Entertainment category, eviction, persistence and the tvOS size budget.

@MainActor
private final class GenreTestClock {
    var date = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func advance(_ seconds: TimeInterval = 1) { date += seconds }
}

@MainActor
@Suite("ChannelGenreStore")
struct ChannelGenreStoreTests {

    private let defaults = scratchDefaults("ChannelGenreStoreTests")
    private let clock = GenreTestClock()

    private func makeStore(capacity: Int = ChannelGenreStore.defaultCapacity) -> ChannelGenreStore {
        let clock = clock
        return ChannelGenreStore(defaults: defaults, capacity: capacity, now: { clock.date })
    }

    private func rules(_ genre: Genre, _ confidence: Double = 0.8) -> GenreGuess {
        GenreGuess(genre: genre, confidence: confidence, source: .rules)
    }

    private func category(_ genre: Genre) -> GenreGuess {
        GenreGuess(genre: genre, confidence: genre.categoryConfidence, source: .category)
    }

    // MARK: Source priority

    @Test("a stronger source replaces a weaker one, never the other way round")
    func sourcePriority() {
        let store = makeStore()
        store.note(rules(.gaming), channelKey: "UC1")
        #expect(store.genre(for: "UC1")?.source == .rules)

        store.note(category(.music), channelKey: "UC1")
        #expect(store.genre(for: "UC1")?.genre == .music)
        #expect(store.genre(for: "UC1")?.source == .category)
        #expect(store.genre(for: "UC1")?.votes.isEmpty == true)

        clock.advance()
        store.note(rules(.gaming, 1), channelKey: "UC1")
        #expect(store.genre(for: "UC1")?.genre == .music)
        #expect(store.genre(for: "UC1")?.source == .category)
        // A weaker guess still keeps the channel recent.
        #expect(store.genre(for: "UC1")?.updatedAt == clock.date)
    }

    @Test("of two category guesses, the latest wins")
    func latestCategory() {
        let store = makeStore()
        store.note(category(.music), channelKey: "UC1")
        store.note(category(.comedy), channelKey: "UC1")
        #expect(store.genre(for: "UC1")?.genre == .comedy)
    }

    // MARK: Votes

    @Test("rules guesses vote; the genre is the leader, confidence leader / (leader + runner-up + 1)")
    func votes() throws {
        let store = makeStore()
        store.note(rules(.music, 0.8), channelKey: "UC1")
        store.note(rules(.music, 0.8), channelKey: "UC1")
        store.note(rules(.gaming, 0.8), channelKey: "UC1")
        var entry = try #require(store.genre(for: "UC1"))
        #expect(entry.genre == .music)
        #expect(entry.votes == ["music": 1.6, "gaming": 0.8])
        #expect(abs(entry.confidence - 1.6 / 3.4) < 0.0001)

        store.note(rules(.gaming, 0.8), channelKey: "UC1")
        store.note(rules(.gaming, 0.8), channelKey: "UC1")
        entry = try #require(store.genre(for: "UC1"))
        #expect(entry.genre == .gaming)
        #expect(entry.source == .rules)
    }

    @Test("a vote for a third genre wears the two kept down instead of displacing the runner-up")
    func thirdGenreWearsDown() throws {
        let store = makeStore()
        for _ in 0..<3 { store.note(rules(.music, 1), channelKey: "UC1") }
        store.note(rules(.gaming, 1), channelKey: "UC1")
        store.note(rules(.food, 0.5), channelKey: "UC1")
        #expect(store.genre(for: "UC1")?.votes == ["music": 2.5, "gaming": 0.5])

        // A lasting change takes the runner-up's place, then the lead.
        for _ in 0..<6 { store.note(rules(.food, 1), channelKey: "UC1") }
        let entry = try #require(store.genre(for: "UC1"))
        #expect(entry.genre == .food)
        #expect(entry.votes.count == 2)
    }

    @Test("votes are halved once the leader reaches 10, so they stay short")
    func voteCeiling() throws {
        let store = makeStore()
        for _ in 0..<40 { store.note(rules(.music, 0.9), channelKey: "UC1") }
        let entry = try #require(store.genre(for: "UC1"))
        #expect(entry.genre == .music)
        #expect((entry.votes["music"] ?? 0) < 10)
        #expect(entry.confidence > 0.8)
    }

    @Test("Entertainment from the category is weak: it votes, and clearer videos correct it")
    func weakEntertainment() throws {
        let store = makeStore()
        store.note(category(.entertainment), channelKey: "UC1")
        var entry = try #require(store.genre(for: "UC1"))
        #expect(entry.genre == .entertainment)
        #expect(entry.source == .rules)
        #expect(entry.votes == ["entertainment": 0.5])

        store.note(rules(.gaming, 0.8), channelKey: "UC1")
        entry = try #require(store.genre(for: "UC1"))
        #expect(entry.genre == .gaming)
    }

    // MARK: AI

    @Test("AI genres override rules but not a category")
    func aiPriority() {
        let store = makeStore()
        store.note(rules(.gaming), channelKey: "UCrules")
        store.note(category(.music), channelKey: "UCcategory")
        store.note(category(.entertainment), channelKey: "UCweak")
        store.setAIGenres(["UCrules": .science, "UCcategory": .comedy, "UCweak": .podcasts, "UCnew": .news])

        #expect(store.genre(for: "UCrules")?.genre == .science)
        #expect(store.genre(for: "UCrules")?.source == .ai)
        #expect(store.genre(for: "UCrules")?.confidence == 0.8)
        #expect(store.genre(for: "UCrules")?.votes.isEmpty == true)
        #expect(store.genre(for: "UCcategory")?.genre == .music)
        #expect(store.genre(for: "UCweak")?.genre == .podcasts)
        #expect(store.genre(for: "UCnew")?.genre == .news)

        // Later rules guesses don't undo the AI genre; a category does.
        store.note(rules(.gaming, 1), channelKey: "UCrules")
        #expect(store.genre(for: "UCrules")?.genre == .science)
        store.note(category(.sports), channelKey: "UCrules")
        #expect(store.genre(for: "UCrules")?.genre == .sports)
    }

    @Test("lastRefinedAt is stored in st_genre_refined_at")
    func refinedAt() {
        let store = makeStore()
        #expect(store.lastRefinedAt == nil)
        store.markRefined()
        #expect(store.lastRefinedAt == clock.date)
        #expect(defaults.object(forKey: "st_genre_refined_at") as? Date == clock.date)
        #expect(makeStore().lastRefinedAt == clock.date)
    }

    // MARK: Storage

    @Test("persists in st_channel_genres and reloads equal")
    func roundTrip() {
        let store = makeStore()
        store.note(rules(.music, 0.73), channelKey: "UCa")
        store.note(rules(.gaming, 0.61), channelKey: "UCa")
        store.note(category(.news), channelKey: "UCb")
        store.setAIGenres(["UCc": .travel])
        #expect(defaults.data(forKey: "st_channel_genres") != nil)
        #expect(makeStore().genres == store.genres)
        #expect(store.genres.count == 3)
    }

    @Test("a bad entry is skipped, the others are kept")
    func badEntrySkipped() {
        let json = #"{"UCgood":{"g":"music","s":2,"c":0.9,"t":800000000},"UCbad":{"g":"opera","s":2,"t":1}}"#
        defaults.set(Data(json.utf8), forKey: "st_channel_genres")
        let store = makeStore()
        #expect(store.genres.keys.sorted() == ["UCgood"])
        #expect(store.genre(for: "UCgood")?.genre == .music)
    }

    @Test("clear forgets the genres and the last refinement")
    func clear() {
        let store = makeStore()
        store.note(category(.music), channelKey: "UC1")
        store.markRefined()
        store.clear()
        #expect(store.genres.isEmpty)
        #expect(store.lastRefinedAt == nil)
        #expect(defaults.object(forKey: "st_channel_genres") == nil)
        #expect(defaults.object(forKey: "st_genre_refined_at") == nil)
        #expect(makeStore().genres.isEmpty)
    }

    @Test("beyond capacity the channel noted longest ago goes first")
    func eviction() {
        let store = makeStore(capacity: 3)
        for key in ["UC1", "UC2", "UC3"] {
            store.note(category(.music), channelKey: key)
            clock.advance()
        }
        store.note(rules(.gaming), channelKey: "UC1")  // UC1 is recent again
        clock.advance()
        store.note(category(.news), channelKey: "UC4")
        #expect(store.genres.keys.sorted() == ["UC1", "UC3", "UC4"])
    }

    @Test("after the clock moves back, a new channel is kept and the oldest saved one goes")
    func evictionAfterClockMovesBack() {
        let store = makeStore(capacity: 3)
        for key in ["UC1", "UC2", "UC3"] {
            store.note(category(.music), channelKey: key)
            clock.advance()
        }
        clock.date -= 1000
        store.note(category(.news), channelKey: "UC4")
        #expect(store.genres.keys.sorted() == ["UC2", "UC3", "UC4"])
        #expect(makeStore(capacity: 3).genres.keys.sorted() == ["UC2", "UC3", "UC4"])

        store.setAIGenres(["UC5": .gaming])
        #expect(store.genres["UC5"]?.genre == .gaming)
        #expect(store.genres.count == 3)
    }

    @Test("a smaller capacity trims the saved genres when they load")
    func evictionOnLoad() {
        let store = makeStore()
        for index in 0..<5 {
            store.note(category(.music), channelKey: "UC\(index)")
            clock.advance()
        }
        #expect(makeStore(capacity: 2).genres.keys.sorted() == ["UC3", "UC4"])
    }

    @Test("the capacity is 300 on tvOS, 500 elsewhere")
    func capacity() {
        #if os(tvOS)
        #expect(ChannelGenreStore.defaultCapacity == 300)
        #else
        #expect(ChannelGenreStore.defaultCapacity == 500)
        #endif
    }

    @Test("300 channels take at most 26 KB, even with two long-named votes each")
    func sizeBudget() throws {
        // The longest entry a store keeps: a 24-character channel ID (as YouTube's are) and two
        // votes for long-named genres, each printed with three characters (under 10 after
        // halving, one decimal).
        let keys = (0..<300).map { "UC" + String(format: "%022d", $0) }
        var saved: [String: ChannelGenre] = [:]
        for (index, key) in keys.enumerated() {
            saved[key] = ChannelGenre.fromVotes(
                ["entertainment": 9.9, "education": 9.8], at: clock.date + Double(index) * 86_400)
        }
        defaults.set(try JSONEncoder().encode(saved), forKey: "st_channel_genres")
        let store = makeStore(capacity: 300)
        #expect(store.genres == saved)
        clock.date += 300 * 86_400
        store.note(rules(.entertainment, 0.04), channelKey: keys[0])  // saves again, unchanged but its time
        #expect(store.genres.count == 300)

        let data = try #require(defaults.data(forKey: "st_channel_genres"))
        #expect(data.count <= 26 * 1024, "\(data.count) bytes")

        // What the store writes from notes is no longer.
        let noted = makeStore(capacity: 300)
        noted.clear()
        for _ in 0..<12 { noted.note(rules(.entertainment, 0.9), channelKey: keys[0]) }
        noted.note(rules(.education, 0.9), channelKey: keys[0])
        let one = try JSONEncoder().encode(noted.genres[keys[0]])
        let longest = try JSONEncoder().encode(saved[keys[0]])
        #expect(one.count <= longest.count)

        // Entries with a genre and no votes (AI, category) are smaller.
        let aiDefaults = scratchDefaults("ChannelGenreStoreTests")
        let aiStore = ChannelGenreStore(defaults: aiDefaults, capacity: 300)
        aiStore.setAIGenres(
            Dictionary(uniqueKeysWithValues: (0..<300).map { ("UC" + String(format: "%022d", $0), .entertainment) }))
        #expect(aiStore.genres.count == 300)
        #expect((aiDefaults.data(forKey: "st_channel_genres")?.count ?? .max) <= data.count)
    }
}
