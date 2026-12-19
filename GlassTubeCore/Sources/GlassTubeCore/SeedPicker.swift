import Foundation

// MARK: - SeedPicker
//
// The history videos suggestions start from: the related videos of each seed are the
// candidates Home ranks. A seed is a video the user really watched (tier 1), or one whose
// seconds aren't known (tier 2: the account's history, entries saved before the app measured
// them). A video opened but not watched is never a seed. One seed per channel, so one binge
// doesn't fill Home; recent videos and liked channels first.

/// A history video suggestions start from, and how much its related videos count.
public struct Seed: Sendable, Equatable {
    public var video: Video
    public var weight: Double

    public init(video: Video, weight: Double) {
        self.video = video
        self.weight = weight
    }
}

public enum SeedPicker {
    public static let maxSeeds = 8
    /// Seconds that make a video watched, whatever its length.
    static let watchedSeconds = 120.0
    /// The part of a video's length that makes it watched.
    static let watchedFraction = 0.5
    /// A seed's weight: `recencyWeight × 1/(1 + index/recencyScale) + affinityWeight × affinity`.
    static let recencyWeight = 0.6
    static let affinityWeight = 0.4
    static let recencyScale = 5.0

    /// Up to `limit` seeds from `history` (most recent first): tier 1 (watched: `seconds` ≥ 120 or
    /// half the length), then tier 2 (`seconds` nil), each by weight. Shorts, `hidden` videos,
    /// channels in `blocked` (IDs or names, as `AppSettings.blockedChannelMatches`) and channels
    /// with a negative affinity are left out.
    public static func pick(
        history: [Video], seconds: (String) -> Double?, taste: TasteProfile,
        hidden: Set<String>, blocked: Set<String>, limit: Int = maxSeeds
    ) -> [Seed] {
        guard limit > 0 else { return [] }
        var candidates: [Candidate] = []
        for (index, video) in history.enumerated() {
            guard !video.id.isEmpty, !video.isShort, !hidden.contains(video.id),
                !video.isFromChannel(in: blocked), !blocked.contains(video.channelKey)
            else { continue }
            let affinity = taste.affinity(video.channelKey)
            guard affinity >= 0, let tier = tier(seconds: seconds(video.id), duration: video.duration) else {
                continue
            }
            let weight =
                recencyWeight / (1 + Double(index) / recencyScale) + affinityWeight * max(affinity, 0)
            candidates.append(Candidate(tier: tier, index: index, seed: Seed(video: video, weight: weight)))
        }
        candidates.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.seed.weight != rhs.seed.weight { return lhs.seed.weight > rhs.seed.weight }
            return lhs.index < rhs.index
        }
        var channels = Set<String>()
        var seeds: [Seed] = []
        for candidate in candidates where channels.insert(candidate.seed.video.channelKey).inserted {
            seeds.append(candidate.seed)
            if seeds.count == limit { break }
        }
        return seeds
    }

    /// A seed and where it ranks: its tier, then its weight, then its place in the history.
    private struct Candidate {
        let tier: Int
        let index: Int
        let seed: Seed
    }

    /// 1 for a watched video, 2 for unknown seconds, nil for a video opened but not watched.
    static func tier(seconds: Double?, duration: Double?) -> Int? {
        guard let seconds else { return 2 }
        if seconds >= watchedSeconds { return 1 }
        if let duration, duration > 0, seconds >= watchedFraction * duration { return 1 }
        return nil
    }
}
