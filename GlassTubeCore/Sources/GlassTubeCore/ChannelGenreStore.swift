import Foundation
import Observation
import os

private let genreLog = Logger(subsystem: appSubsystem, category: "ChannelGenres")

// MARK: - ChannelGenre
//
// One channel's genre, as the local profile knows it. Recap and the taste profile map a
// channel's watch seconds to this genre when they read them, so a later correction (the
// on-device model, a clearer video) applies to past months too.

public struct ChannelGenre: Codable, Sendable, Equatable {
    /// For `.rules`, the leader of `votes`.
    public var genre: Genre
    public var source: GenreSource
    /// 0…1. For `.rules`: leader / (leader + runner-up + 1), so it grows with agreeing videos.
    public var confidence: Double
    /// `.rules` only: confidence-weighted votes by `Genre.rawValue`, the 2 strongest kept.
    public var votes: [String: Double]
    /// When a video of the channel last gave a guess, to whole seconds. The oldest go first.
    public var updatedAt: Date

    public init(
        genre: Genre, source: GenreSource, confidence: Double, votes: [String: Double] = [:], updatedAt: Date
    ) {
        self.genre = genre
        self.source = source
        self.confidence = confidence
        self.votes = votes
        self.updatedAt = updatedAt
    }

    /// The most `votes` kept. Two (not three) keep 300 channels under 26 KB on tvOS.
    static let maxVotes = 2
    /// Votes are halved once the leader reaches this, so they stay short and recent videos count.
    static let voteCeiling = 10.0

    /// A `.rules` entry made of `votes`, or nil without a positive vote.
    static func fromVotes(_ votes: [String: Double], at date: Date) -> ChannelGenre? {
        let ranked = rankedVotes(votes)
        guard let leader = ranked.first else { return nil }
        let runnerUp = ranked.dropFirst().first?.weight ?? 0
        let confidence = min(max(leader.weight / (leader.weight + runnerUp + 1), 0), 1)
        return ChannelGenre(
            genre: leader.genre, source: .rules, confidence: confidence,
            votes: Dictionary(uniqueKeysWithValues: ranked.map { ($0.genre.rawValue, $0.weight) }), updatedAt: date)
    }

    /// `votes` plus a vote of `weight` for `genre`, the `maxVotes` strongest kept. A vote for a
    /// genre that has no place first wears the others down by its weight (Misra–Gries), so a
    /// one-off video doesn't displace the runner-up, but a lasting change of content does.
    static func adding(_ weight: Double, for genre: Genre, to votes: [String: Double]) -> [String: Double] {
        var votes = votes.filter { $0.value > 0 && Genre(rawValue: $0.key) != nil }
        var weight = weight
        if votes[genre.rawValue] == nil, votes.count >= maxVotes {
            let wornDown = min(weight, votes.values.min() ?? 0)
            votes = votes.mapValues { rounded($0 - wornDown) }.filter { $0.value > 0 }
            weight -= wornDown
        }
        if weight > 0, votes[genre.rawValue] != nil || votes.count < maxVotes {
            votes[genre.rawValue] = rounded(votes[genre.rawValue, default: 0] + weight)
        }
        if (votes.values.max() ?? 0) >= voteCeiling {
            votes = votes.mapValues { rounded($0 / 2) }.filter { $0.value > 0 }
        }
        return votes
    }

    /// Positive votes for known genres, strongest first; ties go to the genre listed first.
    private static func rankedVotes(_ votes: [String: Double]) -> [(genre: Genre, weight: Double)] {
        Genre.allCases.compactMap { genre -> (genre: Genre, weight: Double)? in
            guard let weight = votes[genre.rawValue], weight > 0 else { return nil }
            return (genre, weight)
        }
        .enumerated()
        .sorted {
            $0.element.weight != $1.element.weight ? $0.element.weight > $1.element.weight : $0.offset < $1.offset
        }
        .prefix(maxVotes)
        .map(\.element)
    }

    /// One decimal: enough for votes, and short in the stored JSON.
    private static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    // MARK: Coding
    //
    // Short keys, and a `.rules` entry stores only its votes and time (its genre and
    // confidence follow from the votes): 300 channels stay under 26 KB.

    private enum CodingKeys: String, CodingKey {
        case genre = "g"
        case source = "s"
        case confidence = "c"
        case votes = "v"
        case updatedAt = "t"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let source = try container.decodeIfPresent(GenreSource.self, forKey: .source) ?? .rules
        let date = Date(
            timeIntervalSinceReferenceDate: try container.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0)
        let votes = try container.decodeIfPresent([String: Double].self, forKey: .votes) ?? [:]
        if source == .rules, let tallied = Self.fromVotes(votes, at: date) {
            self = tallied
            return
        }
        self.init(
            genre: try container.decode(Genre.self, forKey: .genre), source: source,
            confidence: try container.decodeIfPresent(Double.self, forKey: .confidence) ?? 0.5, updatedAt: date)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if source == .rules, !votes.isEmpty {
            try container.encode(votes, forKey: .votes)
        } else {
            try container.encode(genre, forKey: .genre)
            if source != .rules { try container.encode(source, forKey: .source) }
            try container.encode((confidence * 100).rounded() / 100, forKey: .confidence)
        }
        try container.encode(Int(updatedAt.timeIntervalSinceReferenceDate.rounded()), forKey: .updatedAt)
    }
}

// MARK: - ChannelGenreStore
//
// The genre of each channel the user watched, on this device only (`st_channel_genres`).
// Sources rank rules < ai < category: a stronger one replaces a weaker one, never the other
// way round. Entertainment from YouTube's category is too vague for that rank (confidence
// 0.5): it counts as a rules vote, so clearer videos and the on-device model can correct it.
// Changes are rare (one note per video), so each one is saved at once.

@Observable
@MainActor
public final class ChannelGenreStore {
    public static let shared = ChannelGenreStore()

    #if os(tvOS)
    public static let defaultCapacity = 300
    #else
    public static let defaultCapacity = 500
    #endif
    static let defaultsKey = "st_channel_genres"
    static let refinedAtKey = "st_genre_refined_at"
    /// The confidence of an `.ai` genre.
    static let aiConfidence = 0.8
    /// A category guess below this (Entertainment) counts as a rules vote.
    static let strongCategoryConfidence = 0.6

    /// By channel key (`Video.channelKey`).
    public private(set) var genres: [String: ChannelGenre] = [:]
    /// When the on-device model last classified channels (`markRefined`).
    public private(set) var lastRefinedAt: Date?

    private let defaults: UserDefaults
    private let capacity: Int
    private let now: () -> Date

    public init(
        defaults: UserDefaults = .standard, capacity: Int = defaultCapacity, now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.capacity = max(capacity, 1)
        self.now = now
        if let data = defaults.data(forKey: Self.defaultsKey) {
            do {
                genres = try [String: ChannelGenre].decodeSkippingBadEntries(from: data)
            } catch {
                genreLog.error("Couldn't read the channel genres: \(error.localizedDescription, privacy: .public)")
            }
        }
        lastRefinedAt = defaults.object(forKey: Self.refinedAtKey) as? Date
        if evictOverCapacity() { persist() }
    }

    public func genre(for channelKey: String) -> ChannelGenre? {
        genres[channelKey]
    }

    /// Merges one video's guess into its channel's genre. A stronger source replaces a weaker
    /// one and a weaker one changes nothing but the time. `.rules` guesses add
    /// confidence-weighted votes, and the genre is the vote leader. Of two category guesses,
    /// the latest wins.
    public func note(_ guess: GenreGuess, channelKey: String) {
        let date = timestamp()
        var guess = guess
        if guess.source == .category, guess.confidence < Self.strongCategoryConfidence { guess.source = .rules }
        let existing = genres[channelKey]
        var entry: ChannelGenre?
        switch (existing, guess.source) {
        case (let existing?, _) where guess.source < existing.source:
            entry = existing
            entry?.updatedAt = date
        case (let existing?, .rules) where existing.source == .rules:
            let votes = ChannelGenre.adding(guess.confidence, for: guess.genre, to: existing.votes)
            entry = ChannelGenre.fromVotes(votes, at: date) ?? existing
            entry?.updatedAt = date
        case (_, .rules):
            entry = ChannelGenre.fromVotes(
                ChannelGenre.adding(guess.confidence, for: guess.genre, to: [:]), at: date)
        default:
            entry = ChannelGenre(
                genre: guess.genre, source: guess.source, confidence: guess.confidence, updatedAt: date)
        }
        guard let entry else { return }
        genres[channelKey] = entry
        evictOverCapacity(keeping: [channelKey])
        persist()
    }

    /// The on-device model's genres (source `.ai`, confidence 0.8), by channel key. They
    /// replace rules genres and earlier AI ones, never a category genre.
    public func setAIGenres(_ aiGenres: [String: Genre]) {
        let date = timestamp()
        var changed = false
        for (channelKey, genre) in aiGenres where genres[channelKey]?.source != .category {
            genres[channelKey] = ChannelGenre(
                genre: genre, source: .ai, confidence: Self.aiConfidence, updatedAt: date)
            changed = true
        }
        guard changed else { return }
        evictOverCapacity(keeping: Set(aiGenres.keys))
        persist()
    }

    /// Records that the on-device model just classified channels (`st_genre_refined_at`).
    public func markRefined() {
        let date = now()
        lastRefinedAt = date
        defaults.set(date, forKey: Self.refinedAtKey)
    }

    /// Forgets every genre and the last refinement ("Erase Recap and Taste Data").
    public func clear() {
        genres = [:]
        lastRefinedAt = nil
        defaults.removeObject(forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.refinedAtKey)
    }

    /// The current time to whole seconds, as it is stored.
    private func timestamp() -> Date {
        Date(timeIntervalSinceReferenceDate: now().timeIntervalSinceReferenceDate.rounded(.down))
    }

    /// Drops the channels noted longest ago beyond `capacity`; true when it dropped any.
    /// The `kept` channels, just written, go last: after the clock moves back, a new
    /// channel's time is older than the saved ones, and it would otherwise be dropped at once.
    @discardableResult
    private func evictOverCapacity(keeping kept: Set<String> = []) -> Bool {
        let excess = genres.count - capacity
        guard excess > 0 else { return false }
        let oldest = genres.sorted { lhs, rhs in
            let lhsKept = kept.contains(lhs.key)
            let rhsKept = kept.contains(rhs.key)
            if lhsKept != rhsKept { return rhsKept }
            return (lhs.value.updatedAt, lhs.key) < (rhs.value.updatedAt, rhs.key)
        }.prefix(excess)
        for (channelKey, _) in oldest { genres[channelKey] = nil }
        return true
    }

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(genres), forKey: Self.defaultsKey)
        } catch {
            genreLog.error("Couldn't save the channel genres: \(error.localizedDescription, privacy: .public)")
        }
    }
}
