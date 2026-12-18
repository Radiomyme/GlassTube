import Foundation

// MARK: - RecapMonth
//
// One calendar month of watch statistics, as `WatchStatsStore` keeps it for Recap and the taste
// profile. Small on purpose (tvOS ends an app whose defaults pass 1 MB): short coding keys,
// zeros and empty values left out, channel and video tallies stored as arrays (no key names) and
// capped in number. Decoding is tolerant: a missing or unreadable field gets its default, so
// another release's months still load; tallies stored with keys still decode.

public struct RecapMonth: Codable, Sendable, Equatable {
    public static let dayCount = 31
    public static let hourCount = 24

    /// Video mode, regular and live videos (not Shorts).
    public var watchSeconds = 0
    /// Listening mode, regular and live videos.
    public var listenSeconds = 0
    /// Shorts, in any mode.
    public var shortsSeconds = 0
    /// Regular and live loads that passed the play bar.
    public var plays = 0
    public var shortsPlays = 0
    /// Seconds per day of the month (index = day − 1), all kinds.
    public var daySeconds = [Int](repeating: 0, count: RecapMonth.dayCount)
    /// Seconds per hour of the day, all kinds.
    public var hourSeconds = [Int](repeating: 0, count: RecapMonth.hourCount)
    /// Key: the channel key. Not Shorts.
    public var channels: [String: ChannelTally] = [:]
    /// Seconds of channels outside `channels` (evicted, waiting for a place, or with no name), so
    /// totals stay exact.
    public var otherChannelSeconds = 0
    /// How many channels are outside `channels` (approximate: one left out before the app was
    /// relaunched counts again if it comes back).
    public var otherChannelCount = 0
    /// Key: the video id. The top videos only; not Shorts.
    public var videos: [String: VideoTally] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case watchSeconds = "w"
        case listenSeconds = "l"
        case shortsSeconds = "s"
        case plays = "p"
        case shortsPlays = "sp"
        case daySeconds = "d"
        case hourSeconds = "h"
        case channels = "c"
        case otherChannelSeconds = "o"
        case otherChannelCount = "oc"
        case videos = "v"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watchSeconds = c.lenient(Int.self, .watchSeconds) ?? 0
        listenSeconds = c.lenient(Int.self, .listenSeconds) ?? 0
        shortsSeconds = c.lenient(Int.self, .shortsSeconds) ?? 0
        plays = c.lenient(Int.self, .plays) ?? 0
        shortsPlays = c.lenient(Int.self, .shortsPlays) ?? 0
        daySeconds = Self.padded(c.lenient([Int].self, .daySeconds), to: Self.dayCount)
        hourSeconds = Self.padded(c.lenient([Int].self, .hourSeconds), to: Self.hourCount)
        channels = c.lenient([String: ChannelTally].self, .channels) ?? [:]
        otherChannelSeconds = c.lenient(Int.self, .otherChannelSeconds) ?? 0
        otherChannelCount = c.lenient(Int.self, .otherChannelCount) ?? 0
        videos = c.lenient([String: VideoTally].self, .videos) ?? [:]
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNonZero(watchSeconds, .watchSeconds)
        try c.encodeNonZero(listenSeconds, .listenSeconds)
        try c.encodeNonZero(shortsSeconds, .shortsSeconds)
        try c.encodeNonZero(plays, .plays)
        try c.encodeNonZero(shortsPlays, .shortsPlays)
        try c.encodeTrimmed(daySeconds, .daySeconds)
        try c.encodeTrimmed(hourSeconds, .hourSeconds)
        if !channels.isEmpty { try c.encode(channels, forKey: .channels) }
        try c.encodeNonZero(otherChannelSeconds, .otherChannelSeconds)
        try c.encodeNonZero(otherChannelCount, .otherChannelCount)
        if !videos.isEmpty { try c.encode(videos, forKey: .videos) }
    }

    /// `values` cut or padded with zeros to `count` (trailing zeros aren't stored).
    private static func padded(_ values: [Int]?, to count: Int) -> [Int] {
        let values = Array((values ?? []).prefix(count))
        return values + [Int](repeating: 0, count: count - values.count)
    }
}

/// One channel's seconds in a month. Stored as `[title, seconds, listenSeconds, plays,
/// sampleVideoId?]`.
public struct ChannelTally: Codable, Sendable, Equatable {
    public var title: String
    /// Watch + listen.
    public var seconds: Int
    public var listenSeconds: Int
    public var plays: Int
    /// A video of the channel, for a thumbnail where there is no avatar.
    public var sampleVideoId: String?

    public init(title: String, seconds: Int = 0, listenSeconds: Int = 0, plays: Int = 0, sampleVideoId: String? = nil) {
        self.title = title
        self.seconds = seconds
        self.listenSeconds = listenSeconds
        self.plays = plays
        self.sampleVideoId = sampleVideoId
    }

    private enum CodingKeys: String, CodingKey {
        case title = "t"
        case seconds = "s"
        case listenSeconds = "l"
        case plays = "p"
        case sampleVideoId = "v"
    }

    public init(from decoder: any Decoder) throws {
        if let fields = LenientField.array(from: decoder) {
            title = fields.string(at: 0) ?? ""
            seconds = fields.int(at: 1) ?? 0
            listenSeconds = fields.int(at: 2) ?? 0
            plays = fields.int(at: 3) ?? 0
            sampleVideoId = fields.string(at: 4)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.lenient(String.self, .title) ?? ""
        seconds = c.lenient(Int.self, .seconds) ?? 0
        listenSeconds = c.lenient(Int.self, .listenSeconds) ?? 0
        plays = c.lenient(Int.self, .plays) ?? 0
        sampleVideoId = c.lenient(String.self, .sampleVideoId)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(title)
        try c.encode(seconds)
        try c.encode(listenSeconds)
        try c.encode(plays)
        if let sampleVideoId { try c.encode(sampleVideoId) }
    }
}

/// One video's seconds in a month. Stored as `[title, channelTitle, seconds]`.
public struct VideoTally: Codable, Sendable, Equatable {
    public var title: String
    public var channelTitle: String
    public var seconds: Int

    public init(title: String, channelTitle: String, seconds: Int = 0) {
        self.title = title
        self.channelTitle = channelTitle
        self.seconds = seconds
    }

    private enum CodingKeys: String, CodingKey {
        case title = "t"
        case channelTitle = "c"
        case seconds = "s"
    }

    public init(from decoder: any Decoder) throws {
        if let fields = LenientField.array(from: decoder) {
            title = fields.string(at: 0) ?? ""
            channelTitle = fields.string(at: 1) ?? ""
            seconds = fields.int(at: 2) ?? 0
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.lenient(String.self, .title) ?? ""
        channelTitle = c.lenient(String.self, .channelTitle) ?? ""
        seconds = c.lenient(Int.self, .seconds) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(title)
        try c.encode(channelTitle)
        try c.encode(seconds)
    }
}

/// How much a month keeps, and how many months are kept.
public struct RecapLimits: Sendable, Equatable {
    public var months: Int
    public var channelsPerMonth: Int
    public var videosPerMonth: Int

    public init(months: Int, channelsPerMonth: Int, videosPerMonth: Int) {
        self.months = months
        self.channelsPerMonth = channelsPerMonth
        self.videosPerMonth = videosPerMonth
    }

    /// 13 months: January to now, plus last December for "vs last month".
    public static let tv = RecapLimits(months: 13, channelsPerMonth: 25, videosPerMonth: 5)
    public static let phone = RecapLimits(months: 13, channelsPerMonth: 40, videosPerMonth: 10)

    /// The limits of the platform this runs on.
    public static var current: RecapLimits {
        #if os(tvOS)
        return .tv
        #else
        return .phone
        #endif
    }
}

/// One element of a tally stored as an array: a number, a string, or anything else (ignored), so
/// one unreadable element doesn't shift or spoil the others.
private enum LenientField: Decodable {
    case int(Int)
    case string(String)
    case other

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let value = try? c.decode(Int.self) {
            self = .int(value)
        } else if let value = try? c.decode(String.self) {
            self = .string(value)
        } else {
            self = .other
        }
    }

    /// The elements, when the value is an array; nil otherwise.
    static func array(from decoder: any Decoder) -> [LenientField]? {
        try? decoder.singleValueContainer().decode([LenientField].self)
    }
}

extension [LenientField] {
    fileprivate func int(at index: Int) -> Int? {
        guard indices.contains(index), case .int(let value) = self[index] else { return nil }
        return value
    }

    fileprivate func string(at index: Int) -> String? {
        guard indices.contains(index), case .string(let value) = self[index] else { return nil }
        return value
    }
}

extension KeyedDecodingContainer {
    /// The value, or nil when it is missing or of another type.
    fileprivate func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        try? decodeIfPresent(type, forKey: key)
    }
}

extension KeyedEncodingContainer {
    fileprivate mutating func encodeNonZero(_ value: Int, _ key: Key) throws {
        if value != 0 { try encode(value, forKey: key) }
    }

    /// Encodes `values` without their trailing zeros; nothing when all are zero.
    fileprivate mutating func encodeTrimmed(_ values: [Int], _ key: Key) throws {
        guard let last = values.lastIndex(where: { $0 != 0 }) else { return }
        try encode(Array(values[...last]), forKey: key)
    }
}
