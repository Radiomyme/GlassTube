import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - MusicChartsParsingTests
//
// YouTube Music's charts page (`FEmusic_charts`), trimmed from live answers: the country menu's
// selected choice, the video charts shelf and, in the US, a genres shelf after it.

@Suite("YouTube Music charts")
struct MusicChartsParsingTests {

    /// A `musicTwoRowItemRenderer` opening playlist `VL<id>`.
    private static func item(_ title: String, _ id: String) -> String {
        #"""
        {"musicTwoRowItemRenderer": {
          "title": {"runs": [{"text": "\#(title)"}]},
          "subtitle": {"runs": [{"text": "Chart"}, {"text": " • "}, {"text": "YouTube Charts"}]},
          "navigationEndpoint": {"browseEndpoint": {"browseId": "VL\#(id)",
            "browseEndpointContextSupportedConfigs": {"browseEndpointContextMusicConfig":
              {"pageType": "MUSIC_PAGE_TYPE_PLAYLIST"}}}}}}
        """#
    }

    private static func shelf(_ title: String, _ items: [String]) -> String {
        #"""
        {"musicCarouselShelfRenderer": {
          "header": {"musicCarouselShelfBasicHeaderRenderer": {"title": {"runs": [{"text": "\#(title)"}]}}},
          "contents": [\#(items.joined(separator: ","))]}}
        """#
    }

    /// The charts page with `shelves` after the country menu, the answer being for `selected`.
    private static func page(selected: String, shelves: [String]) throws -> [String: Any] {
        let json = #"""
            {"contents": {"singleColumnBrowseResultsRenderer": {"tabs": [{"tabRenderer": {"content":
              {"sectionListRenderer": {"contents": [
                {"musicShelfRenderer": {"subheaders": [{"musicSideAlignedItemRenderer": {"startItems": [
                  {"musicSortFilterButtonRenderer": {"title": {"runs": [{"text": "Country"}]}}}]}}]}},
                \#(shelves.joined(separator: ","))
              ]}}}}]}},
             "frameworkUpdates": {"entityBatchUpdate": {"mutations": [
               {"entityKey": "a", "payload": {"musicFormBooleanChoice":
                 {"id": "a", "selected": false, "opaqueToken": "DE"}}},
               {"entityKey": "b", "payload": {"musicForm": {"id": "b"}}},
               {"entityKey": "c", "payload": {"musicFormBooleanChoice":
                 {"id": "c", "selected": true, "opaqueToken": "\#(selected)"}}}]}}}
            """#
        return try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func parse(_ json: [String: Any], requested: String) -> MusicChartPlaylists {
        InnerTubeAPI.parseMusicChartPlaylists(from: json, requested: requested)
    }

    // MARK: - Parser

    @Test("France in English: the trending list by its ID, the daily chart by its title")
    func franceEnglish() throws {
        let json = try Self.page(
            selected: "FR",
            shelves: [
                Self.shelf(
                    "Video charts",
                    [
                        Self.item("Trending 20 France", "OLAK5uy_mnRyLDuByhBA_r8-L9ugjllTxfVytwAp0"),
                        Self.item("Daily Top Music Videos - France", "PL4fGSI1pDJn4jkpIghTDva5AhM3tkkwc9"),
                        Self.item("Top 100 Music Videos France", "PL4fGSI1pDJn50iCQRUVmgUjOrCggCQ9nR"),
                    ])
            ])
        #expect(
            parse(json, requested: "FR")
                == MusicChartPlaylists(
                    region: "FR", dailyTopID: "PL4fGSI1pDJn4jkpIghTDva5AhM3tkkwc9",
                    trendingID: "OLAK5uy_mnRyLDuByhBA_r8-L9ugjllTxfVytwAp0"))
    }

    @Test("French titles: the daily chart is the one that isn't a Top 100")
    func franceFrench() throws {
        let json = try Self.page(
            selected: "FR",
            shelves: [
                Self.shelf(
                    "Classements vidéo",
                    [
                        Self.item("Les 20 clips tendance France", "OLAK5uy_trend"),
                        Self.item("Top quotidien des clips musicaux – France", "PLdaily"),
                        Self.item("Top 100 des clips musicaux France", "PLtop100"),
                    ])
            ])
        let charts = parse(json, requested: "FR")
        #expect(charts.dailyTopID == "PLdaily")
        #expect(charts.trendingID == "OLAK5uy_trend")
    }

    @Test("United States: live performances and the genres shelf are left out")
    func unitedStates() throws {
        let json = try Self.page(
            selected: "US",
            shelves: [
                Self.shelf(
                    "Video charts",
                    [
                        Self.item("Top 100 Live Performances - United States", "PLlive"),
                        Self.item("Trending 20 United States", "OLAK5uy_us"),
                        Self.item("Daily Top Music Videos - United States", "PLusdaily"),
                        Self.item("Top 100 Music Videos United States", "PLus100"),
                    ]),
                Self.shelf("Genres", [Self.item("Top 50 Daily Jazz Music Videos United States", "PLjazz")]),
            ])
        #expect(
            parse(json, requested: "US")
                == MusicChartPlaylists(region: "US", dailyTopID: "PLusdaily", trendingID: "OLAK5uy_us"))
    }

    @Test("A region without charts: the world's, without a trending list")
    func global() throws {
        let json = try Self.page(
            selected: "ZZ",
            shelves: [
                Self.shelf(
                    "Video charts",
                    [
                        Self.item("Daily Top Music Videos - Global", "PLglobal"),
                        Self.item("Top 100 Music Videos Global", "PLglobal100"),
                    ])
            ])
        #expect(parse(json, requested: "CN") == MusicChartPlaylists(region: "ZZ", dailyTopID: "PLglobal"))
    }

    @Test("An answer without charts: the region asked for, no playlist")
    func empty() {
        let charts = parse(["contents": [:] as [String: Any]], requested: "FR")
        #expect(charts == MusicChartPlaylists(region: "FR"))
        #expect(charts.isEmpty)
    }

    // MARK: - Region

    @Test("The region asked for is the device's, the world's without one")
    func requestRegion() {
        #expect(MusicCharts.requestRegion(for: Locale(identifier: "fr_FR")) == "FR")
        #expect(MusicCharts.requestRegion(for: Locale(identifier: "en_US")) == "US")
        #expect(MusicCharts.requestRegion(for: Locale(identifier: "es_419")) == MusicCharts.globalRegion)
    }

    @Test("A country is named in the app's language; the world's charts have no country")
    func regionName() {
        #expect(MusicCharts.regionName("FR", locale: Locale(identifier: "fr")) == "France")
        #expect(MusicCharts.regionName("US", locale: Locale(identifier: "en")) == "United States")
        #expect(MusicCharts.regionName("ZZ", locale: Locale(identifier: "en")) == nil)
    }

    // MARK: - Cache

    @Test("The chart playlists are kept a day per region, across launches")
    func cache() {
        let defaults = scratchDefaults("MusicCharts")
        let start = Date(timeIntervalSince1970: 1_000_000)
        var cache = MusicChartCache(defaults: defaults)
        let france = MusicChartPlaylists(region: "FR", dailyTopID: "PLdaily")
        cache.store(france, for: "FR", now: start)

        let relaunched = MusicChartCache(defaults: defaults)
        #expect(relaunched.playlists(for: "FR", now: start.addingTimeInterval(3600)) == france)
        #expect(relaunched.playlists(for: "US", now: start) == nil)
        #expect(relaunched.playlists(for: "FR", now: start.addingTimeInterval(MusicChartCache.lifetime)) == nil)
    }
}
