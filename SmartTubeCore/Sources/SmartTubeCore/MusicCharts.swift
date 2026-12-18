import Foundation

// MARK: - Music charts (Home's Top 10 and Trending Music rows)
//
// YouTube Music's chart page lists, per country, playlists that YouTube keeps up to date: the
// daily top music videos and the trending clips (not in every country). Home shows the first
// ten of the daily chart as "Top 10 in <country>" and the trending clips as Trending Music.
// The playlists' IDs are asked once a day per country (`MusicChartCache`); their videos come
// from the anonymous WEB playlist page (`InnerTubeAPI.fetchChartVideos`).

/// The chart playlists of one country (or of the world, `MusicCharts.globalRegion`).
public struct MusicChartPlaylists: Codable, Equatable, Sendable {
    /// The charts' region code as YouTube Music answered it: the region asked for, or
    /// `MusicCharts.globalRegion` when it has no charts of its own.
    public var region: String
    /// Daily top music videos (most played today), without the `VL` browse prefix.
    public var dailyTopID: String?
    /// The trending clips; nil in countries without one.
    public var trendingID: String?

    public init(region: String, dailyTopID: String? = nil, trendingID: String? = nil) {
        self.region = region
        self.dailyTopID = dailyTopID
        self.trendingID = trendingID
    }

    public var isEmpty: Bool { dailyTopID == nil && trendingID == nil }
}

public enum MusicCharts {
    /// YouTube Music's code for its worldwide charts.
    public static let globalRegion = "ZZ"
    /// Home's Top 10 row: the daily chart's first videos.
    public static let topCount = 10
    /// Trending Music: YouTube's trending list has 20.
    public static let trendingCount = 20

    /// The region to ask the charts for: the device's region, or the world's when there is none.
    /// YouTube Music answers with the world's charts for a region it has none for, and says so
    /// (`MusicChartPlaylists.region`).
    public static func requestRegion(for locale: Locale = .current) -> String {
        guard let code = locale.region?.identifier, code.count == 2, code.allSatisfy(\.isLetter) else {
            return globalRegion
        }
        return code.uppercased()
    }

    /// The country's name in `locale`'s language ("France", "États-Unis"), nil for the world's
    /// charts or an unknown code.
    public static func regionName(_ region: String, locale: Locale = appLocale) -> String? {
        guard region != globalRegion else { return nil }
        return locale.localizedString(forRegionCode: region)
    }

    /// The language the app shows: a country is named in it, not in the device's.
    public static var appLocale: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? Locale.current.identifier)
    }
}

// MARK: - Cache

/// The chart playlists per requested region, for a day: the playlists don't change, their
/// videos do (and are fetched each time). Kept in `defaults` when given, else in memory only.
struct MusicChartCache {
    static let lifetime: TimeInterval = 24 * 60 * 60
    static let defaultsKey = "musicChartPlaylists"

    private struct Entry: Codable {
        var playlists: MusicChartPlaylists
        var fetchedAt: Date
    }

    private let defaults: UserDefaults?
    private var entries: [String: Entry]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let data = defaults?.data(forKey: Self.defaultsKey)
        entries = data.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// The playlists of `region` if fetched less than `lifetime` before `now`.
    func playlists(for region: String, now: Date) -> MusicChartPlaylists? {
        guard let entry = entries[region], now.timeIntervalSince(entry.fetchedAt) < Self.lifetime,
            entry.fetchedAt <= now
        else { return nil }
        return entry.playlists
    }

    mutating func store(_ playlists: MusicChartPlaylists, for region: String, now: Date) {
        entries = entries.filter { now.timeIntervalSince($0.value.fetchedAt) < Self.lifetime }
        entries[region] = Entry(playlists: playlists, fetchedAt: now)
        guard let defaults, let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
