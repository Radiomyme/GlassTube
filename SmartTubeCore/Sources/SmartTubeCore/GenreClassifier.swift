import Foundation

// MARK: - GenreClassifier
//
// Guesses one video's genre on the device, from what the player already has: YouTube's
// category first, else the keyword rules of GenreRules over the keywords, title, channel
// name and description. Pure and synchronous; nothing leaves the device.

public enum GenreClassifier {
    /// Weight of a term found in each text.
    static let keywordWeight = 3.0
    static let titleWeight = 2.0
    static let channelWeight = 2.0
    static let descriptionWeight = 1.0
    /// The description's first characters that are read (its start says what the video is).
    static let descriptionPrefix = 300
    /// The lowest rules score that gives a guess.
    static let minimumScore = 2.0
    /// The rules score of another genre that overrides YouTube's catch-all Entertainment.
    static let entertainmentOverrideScore = 4.0

    /// The video's genre, or nil when nothing points clearly to one.
    /// 1. YouTube's category, when it maps to a genre (confidence 0.9; Entertainment 0.5,
    ///    and a rules score of 4 or more for another genre wins over it).
    /// 2. Otherwise the best rules genre when it scores 2 or more, with confidence
    ///    best / (best + second + 1).
    public static func classify(
        title: String, channelTitle: String, signals: ContentSignals, description: String?
    ) -> GenreGuess? {
        let scores = ruleScores(title: title, channelTitle: channelTitle, signals: signals, description: description)
        let ranked = rank(scores)
        guard let category = signals.category.flatMap(Genre.init(youTubeCategory:)) else {
            return ranked.first.flatMap { $0.score >= minimumScore ? rulesGuess($0.genre, in: ranked) : nil }
        }
        if category == .entertainment,
            let override = ranked.first(where: { $0.genre != .entertainment }),
            override.score >= entertainmentOverrideScore
        {
            return rulesGuess(override.genre, in: ranked)
        }
        return GenreGuess(genre: category, confidence: category.categoryConfidence, source: .category)
    }

    /// Each genre's rules score. A term counts once per text, times the text's weight.
    static func ruleScores(
        title: String, channelTitle: String, signals: ContentSignals, description: String?
    ) -> [Genre: Double] {
        // Each keyword is padded on its own, so a phrase never spans two keywords.
        let keywords = signals.keywords.map(normalized).joined()
        let texts: [(text: String, weight: Double)] = [
            (keywords, keywordWeight),
            (normalized(title), titleWeight),
            (normalized(channelTitle), channelWeight),
            (normalized(String((description ?? "").prefix(descriptionPrefix))), descriptionWeight),
        ]
        var scores: [Genre: Double] = [:]
        for (genre, terms) in normalizedTerms {
            var score = 0.0
            for (text, textWeight) in texts where !text.isEmpty {
                for term in terms where text.contains(term.term) {
                    score += textWeight * term.weight
                }
            }
            if score > 0 { scores[genre] = score }
        }
        return scores
    }

    /// `genre` from the rules, with confidence score / (score + the next best score + 1).
    private static func rulesGuess(_ genre: Genre, in ranked: [(genre: Genre, score: Double)]) -> GenreGuess {
        let score = ranked.first { $0.genre == genre }?.score ?? 0
        let next = ranked.first { $0.genre != genre }?.score ?? 0
        let confidence = min(max(score / (score + next + 1), 0), 1)
        return GenreGuess(genre: genre, confidence: confidence, source: .rules)
    }

    /// Genres by score, highest first; ties go to the genre listed first in `Genre`.
    private static func rank(_ scores: [Genre: Double]) -> [(genre: Genre, score: Double)] {
        Genre.allCases.compactMap { genre in scores[genre].map { (genre, $0) } }
            .enumerated()
            .sorted {
                $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset
            }
            .map(\.element)
    }

    /// `text` folded (case and accents), with everything but letters and digits turned into
    /// single spaces, and one space before and after: " clip officiel ". A term matches a
    /// text whose normalized form contains the term's normalized form.
    static func normalized(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var result = " "
        for character in folded {
            if character.isLetter || character.isNumber {
                result.append(character)
            } else if result.last != " " {
                result.append(" ")
            }
        }
        if result.last != " " { result.append(" ") }
        return result == " " ? "" : result
    }

    /// GenreRules' terms, normalized once, in `Genre` order.
    static let normalizedTerms: [(genre: Genre, terms: [GenreRules.Term])] = Genre.allCases.map { genre in
        var seen = Set<String>()
        let terms = (GenreRules.terms[genre] ?? []).compactMap { term -> GenreRules.Term? in
            let key = normalized(term.term)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            return (key, term.weight)
        }
        return (genre, terms)
    }
}
