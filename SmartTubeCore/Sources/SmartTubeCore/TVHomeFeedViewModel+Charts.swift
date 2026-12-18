import Foundation
import os

private let tvHomeLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - TVHomeFeedViewModel charts
//
// Top 10 and Trending Music, signed in or out: YouTube Music's chart playlists for
// `musicChartRegion` (their IDs cached for a day, `MusicChartCache`), then the playlists'
// videos (`fetchChartVideos`, kept for `chartVideosLifetime`).

extension TVHomeFeedViewModel {

    /// A chart's videos are asked again after this long (a refresh doesn't need new ones).
    static let chartVideosLifetime: TimeInterval = 60 * 60

    /// One chart load: each list nil when its request failed.
    struct ChartVideos: Sendable {
        var region: String
        var top: [Video]?
        var trending: [Video]?
        var fetchedAt: Date
        var requestedRegion: String

        var failed: Bool { top == nil || trending == nil }
    }

    /// Top 10 or Trending Music is on.
    var wantsCharts: Bool { !enabledRows.isDisjoint(with: [.topTen, .trendingMusic]) }

    /// The charts, from the last load's memo while it is recent enough; nil when no chart row
    /// is on.
    func fetchCharts() async -> ChartVideos? {
        guard wantsCharts else { return nil }
        let region = musicChartRegion
        let started = now()
        if let memo = chartMemo, memo.requestedRegion == region,
            started.timeIntervalSince(memo.fetchedAt) < Self.chartVideosLifetime
        {
            return memo
        }
        let playlists: MusicChartPlaylists
        if let cached = chartCache.playlists(for: region, now: started) {
            playlists = cached
        } else {
            do {
                playlists = try await api.fetchMusicChartPlaylists(region: region)
            } catch {
                tvHomeLog.error("music charts failed: \(error.localizedDescription)")
                return ChartVideos(region: region, fetchedAt: started, requestedRegion: region)
            }
            if !playlists.isEmpty { chartCache.store(playlists, for: region, now: started) }
        }
        async let top = Self.chartVideos(api, playlistID: playlists.dailyTopID)
        async let trending = Self.chartVideos(api, playlistID: playlists.trendingID)
        let charts = ChartVideos(
            region: playlists.region, top: await top, trending: await trending, fetchedAt: started,
            requestedRegion: region)
        if !charts.failed { chartMemo = charts }
        return charts
    }

    /// Puts a chart load in the feed's sources, and its failures in `failedRows`.
    func applyCharts(_ charts: ChartVideos?) {
        guard let charts else { return }
        sources.chartRegion = charts.region
        if let top = charts.top {
            sources.topChart = top
            failedRows.remove(.topTen)
        } else {
            failedRows.insert(.topTen)
        }
        if let trending = charts.trending {
            sources.trendingMusic = trending
            failedRows.remove(.trendingMusic)
        } else {
            failedRows.insert(.trendingMusic)
        }
    }

    /// Loads the charts when a chart row is turned on after a load without them.
    func loadChartsIfTurnedOn(wasWanted: Bool) {
        guard wantsCharts, !wasWanted, loadedAt != nil, !isLoading else { return }
        let generation = loadGeneration
        Task {
            let charts = await fetchCharts()
            guard generation == loadGeneration else { return }
            applyCharts(charts)
            recompose()
        }
    }

    /// The chart's videos in rank order; empty without a chart, nil when the request failed.
    nonisolated static func chartVideos(_ api: any InnerTubeAPIProtocol, playlistID: String?) async -> [Video]? {
        guard let playlistID else { return [] }
        do { return try await api.fetchChartVideos(playlistId: playlistID) } catch {
            tvHomeLog.error("chart \(playlistID, privacy: .public) failed: \(error.localizedDescription)")
            return nil
        }
    }
}
