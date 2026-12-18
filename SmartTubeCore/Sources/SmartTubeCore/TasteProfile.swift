import Foundation

// MARK: - TasteProfile
//
// What the device has learned of the user's taste: an affinity per channel and a share per
// genre. Nothing of it is stored: it is derived each time from Recap's month tallies, the local
// votes and Not Interested choices, the followed channels and the channel genres. So erasing
// those erases the taste, and a corrected channel genre applies to past months too. Old months
// and old votes weigh less (a two-month half-life for months, 60 days for votes).

/// Everything `TasteProfile.build` reads, gathered by `LocalProfile.tasteInputs()`.
public struct TasteInputs: Sendable {
    /// Recap's month aggregates, by "yyyy-MM".
    public var months: [String: RecapMonth]
    /// By video ID.
    public var feedback: [String: LocalFeedback]
    public var followedChannelIDs: Set<String>
    /// By channel key.
    public var channelGenres: [String: Genre]
    public var now: Date

    public init(
        months: [String: RecapMonth] = [:], feedback: [String: LocalFeedback] = [:],
        followedChannelIDs: Set<String> = [], channelGenres: [String: Genre] = [:], now: Date
    ) {
        self.months = months
        self.feedback = feedback
        self.followedChannelIDs = followedChannelIDs
        self.channelGenres = channelGenres
        self.now = now
    }
}

public struct TasteProfile: Sendable, Equatable {
    /// −1…1 by channel key: negative for channels the user pushed away, towards 1 for the ones
    /// watched most. Channels with no signal are left out.
    public let channelAffinity: [String: Double]
    /// Sums to 1 over the known genres (`.other` left out); empty when nothing is known.
    public let genreShare: [Genre: Double]

    public static let empty = TasteProfile(channelAffinity: [:], genreShare: [:])

    public init(channelAffinity: [String: Double], genreShare: [Genre: Double]) {
        self.channelAffinity = channelAffinity
        self.genreShare = genreShare
    }

    /// The channel's affinity; 0 when unknown.
    public func affinity(_ channelKey: String) -> Double {
        channelAffinity[channelKey] ?? 0
    }

    /// The genre's share of the user's watching; 0 for nil or an unknown genre.
    public func share(_ genre: Genre?) -> Double {
        genre.flatMap { genreShare[$0] } ?? 0
    }

    // MARK: Weights (seconds-equivalents)

    /// A month's tallies weigh `0.5^(age / monthHalfLife)`, the current month being age 0.
    static let monthHalfLife = 2.0
    /// A vote weighs `0.5^(days / feedbackHalfLifeDays)`.
    static let feedbackHalfLifeDays = 60.0
    static let likeSeconds = 600.0
    static let dislikeSeconds = -900.0
    static let notInterestedSeconds = -300.0
    /// Following a channel; not decayed.
    static let followSeconds = 1800.0
    /// A like or dislike moves its channel's genre by this many seconds.
    static let genreVoteSeconds = 300.0
    /// The raw score at which a channel's affinity is 0.5 (and −1 is reached on the negative side).
    static let normalisingSeconds = 1800.0

    /// The weight of a month `age` months before the current one.
    static func monthWeight(age: Int) -> Double {
        pow(0.5, Double(max(age, 0)) / monthHalfLife)
    }

    /// The weight of a vote given at `date`.
    static func feedbackWeight(at date: Date, now: Date) -> Double {
        let days = max(now.timeIntervalSince(date), 0) / 86_400
        return pow(0.5, days / feedbackHalfLifeDays)
    }

    /// A raw score in seconds-equivalents, mapped to −1…1.
    static func normalised(_ raw: Double) -> Double {
        raw >= 0 ? raw / (raw + normalisingSeconds) : max(raw / normalisingSeconds, -1)
    }

    static func seconds(for kind: LocalFeedback.Kind) -> Double {
        switch kind {
        case .like: likeSeconds
        case .dislike: dislikeSeconds
        case .notInterested: notInterestedSeconds
        }
    }

    // MARK: Build

    /// The taste in `inputs`. `calendar` gives the time zone month ages are counted in (months
    /// are Gregorian, as `WatchStatsStore` keys them).
    public static func build(_ inputs: TasteInputs, calendar: Calendar) -> TasteProfile {
        let current = monthIndex(of: inputs.now, timeZone: calendar.timeZone)
        var channelRaw: [String: Double] = [:]
        var genreRaw: [Genre: Double] = [:]

        for (key, month) in inputs.months {
            guard let index = monthIndex(of: key) else { continue }
            let weight = monthWeight(age: current - index)
            for (channelKey, tally) in month.channels where tally.seconds > 0 {
                let seconds = weight * Double(tally.seconds)
                channelRaw[channelKey, default: 0] += seconds
                if let genre = inputs.channelGenres[channelKey], genre != .other {
                    genreRaw[genre, default: 0] += seconds
                }
            }
        }

        for entry in inputs.feedback.values where isUsable(entry.channelKey) {
            let weight = feedbackWeight(at: entry.at, now: inputs.now)
            channelRaw[entry.channelKey, default: 0] += weight * seconds(for: entry.kind)
            guard let genre = inputs.channelGenres[entry.channelKey], genre != .other else { continue }
            switch entry.kind {
            case .like: genreRaw[genre, default: 0] += weight * genreVoteSeconds
            case .dislike: genreRaw[genre, default: 0] -= weight * genreVoteSeconds
            case .notInterested: break
            }
        }

        for channelId in inputs.followedChannelIDs where !channelId.isEmpty {
            channelRaw[channelId, default: 0] += followSeconds
        }

        let affinity = channelRaw.compactMapValues { raw -> Double? in
            let value = normalised(raw)
            return value == 0 ? nil : value
        }
        let positive = genreRaw.compactMapValues { $0 > 0 ? $0 : nil }
        let total = positive.values.reduce(0, +)
        let shares = total > 0 ? positive.mapValues { $0 / total } : [:]
        return TasteProfile(channelAffinity: affinity, genreShare: shares)
    }

    /// The Gregorian month of `date` in `timeZone`, as a month count (year × 12 + month − 1), as
    /// `WatchStatsStore.monthKey` names it.
    static func monthIndex(of date: Date, timeZone: TimeZone) -> Int {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        let parts = gregorian.dateComponents([.year, .month], from: date)
        return (parts.year ?? 0) * 12 + (parts.month ?? 1) - 1
    }

    /// "yyyy-MM" as a month count (year × 12 + month − 1); nil when it isn't one.
    static func monthIndex(of key: String) -> Int? {
        let parts = key.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month)
        else { return nil }
        return year * 12 + month - 1
    }

    /// A channel key that names a channel: not empty, and not "t:" with no title.
    private static func isUsable(_ channelKey: String) -> Bool {
        !channelKey.isEmpty && channelKey != "t:"
    }
}
