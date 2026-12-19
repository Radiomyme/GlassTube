import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - YouTube Music charts

extension ClientProfile {
    static let musicBaseURL = URL(string: "https://music.youtube.com/youtubei/v1")!

    /// WEB_REMIX (YouTube Music on the web) on music.youtube.com, no key, no sign-in: the
    /// charts page alone. English, so the chart titles the parser falls back on are English.
    static let webRemix = ClientProfile(
        label: "WEB_REMIX", baseURL: musicBaseURL, apiKey: nil,
        compactResponse: true, headers: ["Origin": "https://music.youtube.com"], sendsVisitorIdHeader: false,
        auth: .none,
        client: [
            "hl": .string("en"), "gl": .string("US"), "clientName": .string("WEB_REMIX"),
            "clientVersion": .string("1.20241211.01.00"),
        ])
}

extension InnerTubeAPI {

    /// The chart playlists of `region` (a two-letter code, or `MusicCharts.globalRegion`).
    /// YouTube Music answers a region it has no charts for with the world's, and says so.
    public func fetchMusicChartPlaylists(region: String) async throws -> MusicChartPlaylists {
        var body = makeBody(client: .webRemix)
        body["browseId"] = "FEmusic_charts"
        body["formData"] = ["selectedValues": [region]]
        let json = try await send(profile: .webRemix, endpoint: "browse", body: body)
        let charts = try await parsed(json) { Self.parseMusicChartPlaylists(from: $0, requested: region) }
        tubeLog.notice(
            "music charts \(region, privacy: .public) → \(charts.region, privacy: .public) daily=\(charts.dailyTopID ?? "none", privacy: .public) trending=\(charts.trendingID ?? "none", privacy: .public)"
        )
        return charts
    }

    /// A chart playlist's first page from the anonymous WEB client, signed in or out: the TV
    /// client lists a chart's music videos by song title alone, and some as Shorts.
    public func fetchChartVideos(playlistId: String) async throws -> [Video] {
        var body = makeBody(client: .web)
        body["browseId"] = "VL\(playlistId)"
        let json = try await send(profile: .web, endpoint: "browse", body: body)
        return try await parsed(json) { try self.parseVideoGroup(from: $0, title: nil) }.videos
    }

    /// Prefix of the trending list's ID (an auto-generated album-style playlist); the other
    /// charts are `PL…` playlists.
    static let trendingChartPrefix = "OLAK5uy_"

    /// The charts page's video chart playlists. Their titles are in the request's language,
    /// so they are told apart by shape: the trending list by its ID, the daily chart as the
    /// one titled "Daily…", else the one whose title has no "100" (the others are Top 100s).
    nonisolated static func parseMusicChartPlaylists(
        from json: [String: Any], requested region: String
    )
        -> MusicChartPlaylists
    {
        var charts = MusicChartPlaylists(region: selectedChartRegion(in: json) ?? region)
        var carousels: [[String: Any]] = []
        collectCarousels(json, into: &carousels, depth: 0)
        // The first shelf of playlists is the video charts; later ones are genres.
        guard let items = carousels.lazy.map(chartPlaylists).first(where: { !$0.isEmpty }) else { return charts }
        charts.trendingID = items.first { $0.id.hasPrefix(trendingChartPrefix) }?.id
        let others = items.filter { !$0.id.hasPrefix(trendingChartPrefix) }
        charts.dailyTopID =
            (others.first { $0.title.localizedCaseInsensitiveContains("daily") }
            ?? others.first { !$0.title.contains("100") })?.id
        return charts
    }

    /// The region the answer is for: the country menu's selected choice.
    nonisolated private static func selectedChartRegion(in json: [String: Any]) -> String? {
        let updates = (json["frameworkUpdates"] as? [String: Any])?["entityBatchUpdate"] as? [String: Any]
        for mutation in updates?["mutations"] as? [[String: Any]] ?? [] {
            let payload = mutation["payload"] as? [String: Any]
            guard let choice = payload?["musicFormBooleanChoice"] as? [String: Any],
                choice["selected"] as? Bool == true, let code = choice["opaqueToken"] as? String,
                code.count == 2
            else { continue }
            return code.uppercased()
        }
        return nil
    }

    nonisolated private static func collectCarousels(_ object: Any, into carousels: inout [[String: Any]], depth: Int) {
        guard depth < 30 else { return }
        if let array = object as? [Any] {
            for item in array { collectCarousels(item, into: &carousels, depth: depth + 1) }
        } else if let dict = object as? [String: Any] {
            if let shelf = dict["musicCarouselShelfRenderer"] as? [String: Any] {
                carousels.append(shelf)
                return
            }
            // frameworkUpdates holds no shelf, and is large.
            for (key, value) in dict where key != "frameworkUpdates" {
                collectCarousels(value, into: &carousels, depth: depth + 1)
            }
        }
    }

    /// A shelf's playlist items (ID without `VL`, title), in order.
    nonisolated private static func chartPlaylists(_ shelf: [String: Any]) -> [(id: String, title: String)] {
        (shelf["contents"] as? [[String: Any]] ?? []).compactMap { item in
            guard let renderer = item["musicTwoRowItemRenderer"] as? [String: Any],
                let endpoint = (renderer["navigationEndpoint"] as? [String: Any])?["browseEndpoint"]
                    as? [String: Any],
                let browseID = endpoint["browseId"] as? String, browseID.hasPrefix("VL"), browseID.count > 2
            else { return nil }
            let runs = (renderer["title"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
            let title = runs.compactMap { $0["text"] as? String }.joined()
            return (String(browseID.dropFirst(2)), title)
        }
    }
}
