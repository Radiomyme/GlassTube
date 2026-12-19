import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - GenreClassifierTests
//
// The on-device genre guess: YouTube's category first (Entertainment is weak), else the
// English and French keyword rules, folded for case and accents.

@Suite("GenreClassifier")
struct GenreClassifierTests {

    private func classify(
        _ title: String, channel: String = "", keywords: [String] = [], category: String? = nil,
        description: String? = nil
    ) -> GenreGuess? {
        GenreClassifier.classify(
            title: title, channelTitle: channel, signals: ContentSignals(keywords: keywords, category: category),
            description: description)
    }

    // MARK: Category

    @Test(
        "every specific YouTube category maps to its genre",
        arguments: [
            ("Music", Genre.music), ("Gaming", .gaming), ("News & Politics", .news), ("Sports", .sports),
            ("Comedy", .comedy), ("Entertainment", .entertainment), ("Film & Animation", .film),
            ("Education", .education), ("Science & Technology", .tech), ("Howto & Style", .howTo),
            ("Travel & Events", .travel), ("Autos & Vehicles", .autos), ("Pets & Animals", .lifestyle),
        ])
    func categoryMap(category: String, genre: Genre) {
        #expect(Genre(youTubeCategory: category) == genre)
    }

    @Test("vague and unknown categories map to nothing", arguments: ["People & Blogs", "Nonprofits & Activism", ""])
    func vagueCategories(category: String) {
        #expect(Genre(youTubeCategory: category) == nil)
    }

    @Test("the category wins over the rules")
    func categoryWins() {
        let guess = classify("Minecraft Let's Play", keywords: ["gameplay"], category: "Music")
        #expect(guess == GenreGuess(genre: .music, confidence: 0.9, source: .category))
    }

    @Test("a vague category falls back to the rules")
    func vagueCategoryUsesRules() {
        #expect(classify("Recette facile", category: "People & Blogs")?.genre == .food)
        #expect(classify("Recette facile", category: "People & Blogs")?.source == .rules)
    }

    @Test("Entertainment is weak: clear rules for another genre override it")
    func entertainmentOverridden() throws {
        let guess = try #require(classify("Minecraft Let's Play", category: "Entertainment"))
        #expect(guess.genre == .gaming)
        #expect(guess.source == .rules)
    }

    @Test("Entertainment stands when the rules are not clear enough (score under 4)")
    func entertainmentKept() {
        let guess = classify("Minecraft", category: "Entertainment")
        #expect(guess == GenreGuess(genre: .entertainment, confidence: 0.5, source: .category))
    }

    // MARK: Rules

    @Test(
        "English and French titles",
        arguments: [
            ("Clip officiel", Genre.music), ("Recette facile", .food), ("Let's play", .gaming),
            ("Official Music Video", .music), ("Easy pasta recipe", .food), ("Tutoriel bricolage", .howTo),
            ("Bande-annonce VF", .film), ("Morning yoga workout", .fitness), ("Comptines pour enfants", .kids),
            ("Résumé du match", .sports), ("iPhone unboxing", .tech), ("Trou noir expliqué", .science),
        ])
    func titles(title: String, genre: Genre) {
        let guess = classify(title)
        #expect(guess?.genre == genre)
        #expect(guess?.source == .rules)
    }

    @Test("case, accents and the typographic apostrophe are folded")
    func diacriticFolding() {
        #expect(classify("ENTRAÎNEMENT du matin")?.genre == .fitness)
        #expect(classify("entrainement du matin")?.genre == .fitness)
        #expect(classify("Le meilleur JEU VIDEO")?.genre == .gaming)
        #expect(classify("Le meilleur jeu vidéo")?.genre == .gaming)
        #expect(classify("Let’s Play Zelda")?.genre == .gaming)
        #expect(GenreClassifier.normalized("Clip  OFFICIEL — Été!") == " clip officiel ete ")
    }

    @Test("terms match whole words only")
    func wholeWords() {
        #expect(classify("Scarface") == nil)  // not "car"
        #expect(classify("Concerto in D") == nil)  // not "concert"
    }

    @Test("keywords weigh 3, the channel 2, the description 1")
    func sourceWeights() {
        #expect(classify("Episode 4", keywords: ["recipe"])?.genre == .food)
        #expect(classify("Episode 4", channel: "Kids TV")?.genre == .kids)
        // One term in the description alone scores 1.5 (recipe): below the threshold.
        #expect(classify("Episode 4", description: "A recipe from my grandmother") == nil)
        // Two terms in the description score 3: enough.
        #expect(classify("Today", description: "A recipe for cooking at home")?.genre == .food)
    }

    @Test("only the first 300 characters of the description are read")
    func descriptionPrefix() {
        let description = String(repeating: "x ", count: 200) + "recipe cooking"
        #expect(classify("Today", description: description) == nil)
    }

    @Test("a phrase never spans two keywords")
    func keywordBoundaries() {
        #expect(
            GenreClassifier.ruleScores(
                title: "", channelTitle: "", signals: ContentSignals(keywords: ["live", "session"]), description: nil
            )[.music] == nil)
    }

    @Test("nil below the threshold")
    func belowThreshold() {
        #expect(classify("Hello world") == nil)
        #expect(classify("") == nil)
        // A hint (weight 0.5) in the title scores 1.
        #expect(classify("My review") == nil)
    }

    @Test("confidence is best / (best + second + 1)")
    func confidence() throws {
        // Title "recette": food 1.5 × 2 = 3, nothing else.
        let alone = try #require(classify("Recette"))
        #expect(abs(alone.confidence - 0.75) < 0.0001)
        // Title "recette concert": food 3, music 2.
        let mixed = try #require(classify("Recette concert"))
        #expect(mixed.genre == .food)
        #expect(abs(mixed.confidence - 0.5) < 0.0001)
    }

    @Test("ties go to the genre listed first")
    func ties() {
        // music: concert 1 × 2; food: food 1 × 2.
        #expect(classify("Concert food")?.genre == .music)
    }

    // MARK: Data

    @Test("every genre but Other has at least 8 distinct terms")
    func ruleCoverage() {
        for (genre, terms) in GenreClassifier.normalizedTerms {
            if genre == .other {
                #expect(terms.isEmpty)
            } else {
                #expect(terms.count >= 8, "\(genre) has \(terms.count) terms")
            }
            #expect(terms.allSatisfy { !$0.term.trimmingCharacters(in: .whitespaces).isEmpty && $0.weight > 0 })
        }
        #expect(GenreClassifier.normalizedTerms.map(\.genre) == Genre.allCases)
    }

    @Test("19 genres, each with a display name, and sources ordered rules < ai < category")
    func genres() {
        #expect(Genre.allCases.count == 19)
        #expect(Genre.allCases.allSatisfy { !$0.displayName.isEmpty })
        #expect(Set(Genre.allCases.map(\.displayName)).count == Genre.allCases.count)
        #expect(Genre.music.displayName == "Music")
        #expect(GenreSource.rules < .ai && GenreSource.ai < .category)
    }
}
