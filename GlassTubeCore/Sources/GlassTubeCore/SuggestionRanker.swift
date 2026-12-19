import Foundation

// MARK: - SuggestionRanker
//
// Ranks the related videos of the seeds (history videos the user really watched) on the device:
// For You, up to two "Because you watch <channel>" rows, and what is left for Recommended. Pure
// and deterministic (no randomness, ties break by ID), so the same inputs give the same rows.
// Nothing here leaves the device.

/// A "Because you watch <channel>" row: the seed it comes from and its videos, best first.
public struct BecauseRow: Sendable, Equatable {
    public var seed: Video
    /// The reason shown in the row's title: the seed's channel.
    public var channelTitle: String
    public var videos: [Video]

    public init(seed: Video, channelTitle: String, videos: [Video]) {
        self.seed = seed
        self.channelTitle = channelTitle
        self.videos = videos
    }

    /// The Home row's ID: "because." and the seed's channel key.
    public var rowID: String { "because.\(seed.channelKey)" }
}

public struct SuggestionInput: Sendable {
    /// In `SeedPicker`'s order.
    public var seeds: [Seed]
    /// Seed video ID → its related videos, in YouTube's order.
    public var related: [String: [Video]]
    public var taste: TasteProfile
    /// By channel key.
    public var channelGenres: [String: Genre]
    /// History, hidden and finished videos: never suggested.
    public var excludedIDs: Set<String>
    /// Channel IDs and names left out (`AppSettings.blockedChannelMatches`).
    public var blockedChannels: Set<String>
    public var now: Date

    public init(
        seeds: [Seed], related: [String: [Video]], taste: TasteProfile = .empty,
        channelGenres: [String: Genre] = [:], excludedIDs: Set<String> = [], blockedChannels: Set<String> = [],
        now: Date
    ) {
        self.seeds = seeds
        self.related = related
        self.taste = taste
        self.channelGenres = channelGenres
        self.excludedIDs = excludedIDs
        self.blockedChannels = blockedChannels
        self.now = now
    }
}

public struct SuggestionOutput: Sendable, Equatable {
    public var forYou: [Video]
    public var because: [BecauseRow]
    /// The candidates in neither, taking turns by seed: mixed into Recommended.
    public var leftovers: [Video]

    public static let empty = SuggestionOutput(forYou: [], because: [], leftovers: [])

    public init(forYou: [Video], because: [BecauseRow], leftovers: [Video]) {
        self.forYou = forYou
        self.because = because
        self.leftovers = leftovers
    }
}

public enum SuggestionRanker {
    public static let forYouCount = 20
    public static let maxBecauseRows = 2
    public static let becauseMin = 6
    public static let becauseMax = 12
    /// Per channel: For You and a Because row.
    static let forYouPerChannel = 2
    static let becausePerChannel = 3
    /// Every this many For You slots (1-based) goes to a channel the taste doesn't know yet.
    static let unknownChannelSlotInterval = 5
    /// Channels at or under this affinity are never suggested.
    static let minimumAffinity = -0.5
    /// A related video at position `p` of a seed's list counts `seed.weight / (1 + p / positionScale)`.
    static let positionScale = 5.0
    static let affinityWeight = 1.2
    static let genreWeight = 0.8
    /// Per seed beyond the first that has the video in its related list.
    static let agreementBonus = 0.4
    static let recencyBonus = 0.2
    static let recentWindow: TimeInterval = 30 * 86_400
    /// Watched this far (YouTube's own progress): finished.
    static let finishedProgress = 0.95

    /// A candidate, its score and the seeds (indices into `SuggestionInput.seeds`) listing it.
    struct Candidate {
        let video: Video
        let score: Double
        let seeds: Set<Int>
    }

    public static func rank(_ input: SuggestionInput) -> SuggestionOutput {
        let candidates = scoredCandidates(input)
        let forYou = pickForYou(candidates, taste: input.taste)
        var used = Set(forYou.map(\.id))
        let because = becauseRows(candidates, input: input, used: &used)
        let eligible = Set(candidates.map(\.video.id))
        let lists = input.seeds.map { seed in
            (input.related[seed.video.id] ?? []).filter { eligible.contains($0.id) && !used.contains($0.id) }
        }
        return SuggestionOutput(forYou: forYou, because: because, leftovers: HomeFeedComposer.interleaved(lists))
    }

    // MARK: Scoring

    /// The candidates that pass the filters, best first (ties by ID).
    static func scoredCandidates(_ input: SuggestionInput) -> [Candidate] {
        let seedIDs = Set(input.seeds.map(\.video.id))
        var videos: [String: Video] = [:]
        var positionScores: [String: Double] = [:]
        var listedBy: [String: Set<Int>] = [:]
        for (seedIndex, seed) in input.seeds.enumerated() {
            for (position, video) in (input.related[seed.video.id] ?? []).enumerated() {
                guard isEligible(video, input: input, seedIDs: seedIDs),
                    listedBy[video.id, default: []].insert(seedIndex).inserted
                else { continue }
                if videos[video.id] == nil { videos[video.id] = video }
                positionScores[video.id, default: 0] += seed.weight / (1 + Double(position) / positionScale)
            }
        }
        return videos.values.map { video in
            let key = video.channelKey
            let agreeing = listedBy[video.id] ?? []
            var score = positionScores[video.id] ?? 0
            score += affinityWeight * input.taste.affinity(key)
            score += genreWeight * input.taste.share(genre(of: video, channelGenres: input.channelGenres))
            score += agreementBonus * Double(max(agreeing.count - 1, 0))
            if let published = video.publishedAt, input.now.timeIntervalSince(published) <= recentWindow {
                score += recencyBonus
            }
            return Candidate(video: video, score: score, seeds: agreeing)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.video.id < $1.video.id }
    }

    private static func isEligible(_ video: Video, input: SuggestionInput, seedIDs: Set<String>) -> Bool {
        guard !video.id.isEmpty, !video.isShort, !video.isUpcoming, !seedIDs.contains(video.id),
            !input.excludedIDs.contains(video.id), (video.watchProgress ?? 0) < finishedProgress
        else { return false }
        let key = video.channelKey
        guard !video.isFromChannel(in: input.blockedChannels), !input.blockedChannels.contains(key) else {
            return false
        }
        return input.taste.affinity(key) > minimumAffinity
    }

    /// The channel's known genre, else the keyword rules' guess from the title and channel name.
    static func genre(of video: Video, channelGenres: [String: Genre]) -> Genre? {
        if let known = channelGenres[video.channelKey] { return known }
        return GenreClassifier.classify(
            title: video.title, channelTitle: video.channelTitle, signals: ContentSignals(), description: nil)?
            .genre
    }

    // MARK: For You

    /// The best `forYouCount`, at most `forYouPerChannel` per channel. Slots 5, 10, 15 and 20 go
    /// to the best candidate of a channel the taste doesn't know, when there is one.
    static func pickForYou(_ candidates: [Candidate], taste: TasteProfile) -> [Video] {
        var picked: [Video] = []
        var taken = Set<String>()
        var perChannel: [String: Int] = [:]
        func fits(_ candidate: Candidate) -> Bool {
            !taken.contains(candidate.video.id) && perChannel[candidate.video.channelKey, default: 0] < forYouPerChannel
        }
        while picked.count < forYouCount {
            let slot = picked.count + 1
            var choice: Candidate?
            if slot.isMultiple(of: unknownChannelSlotInterval) {
                choice = candidates.first { fits($0) && taste.channelAffinity[$0.video.channelKey] == nil }
            }
            guard let next = choice ?? candidates.first(where: fits) else { break }
            picked.append(next.video)
            taken.insert(next.video.id)
            perChannel[next.video.channelKey, default: 0] += 1
        }
        return picked
    }

    // MARK: Because rows

    /// Up to `maxBecauseRows` rows, seeds in order. A seed qualifies when its row (candidates not
    /// in `used`, at most `becausePerChannel` per channel) has `becauseMin` videos and its channel
    /// has a name to show; a seed of another genre than the rows already chosen is preferred.
    static func becauseRows(
        _ candidates: [Candidate], input: SuggestionInput, used: inout Set<String>
    )
        -> [BecauseRow]
    {
        var rows: [BecauseRow] = []
        var usedSeeds = Set<Int>()
        var genres: [Genre?] = []
        while rows.count < maxBecauseRows {
            var fallback: (index: Int, videos: [Video])?
            var chosen: (index: Int, videos: [Video])?
            for index in input.seeds.indices where !usedSeeds.contains(index) && hasChannelTitle(input.seeds[index]) {
                let videos = becauseVideos(candidates, seedIndex: index, used: used)
                guard videos.count >= becauseMin else { continue }
                let seedGenre = genre(of: input.seeds[index].video, channelGenres: input.channelGenres)
                if !genres.contains(seedGenre) {
                    chosen = (index, videos)
                    break
                }
                if fallback == nil { fallback = (index, videos) }
            }
            guard let pick = chosen ?? fallback else { break }
            let seed = input.seeds[pick.index].video
            usedSeeds.insert(pick.index)
            genres.append(genre(of: seed, channelGenres: input.channelGenres))
            used.formUnion(pick.videos.map(\.id))
            let title = seed.channelTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            rows.append(BecauseRow(seed: seed, channelTitle: title, videos: pick.videos))
        }
        return rows
    }

    /// "Because you watch " needs a channel name after it.
    private static func hasChannelTitle(_ seed: Seed) -> Bool {
        !seed.video.channelTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func becauseVideos(_ candidates: [Candidate], seedIndex: Int, used: Set<String>) -> [Video] {
        var videos: [Video] = []
        var perChannel: [String: Int] = [:]
        for candidate in candidates where candidate.seeds.contains(seedIndex) && !used.contains(candidate.video.id) {
            let key = candidate.video.channelKey
            guard perChannel[key, default: 0] < becausePerChannel else { continue }
            perChannel[key, default: 0] += 1
            videos.append(candidate.video)
            if videos.count == becauseMax { break }
        }
        return videos
    }
}
