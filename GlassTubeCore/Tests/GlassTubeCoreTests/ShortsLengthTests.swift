import Foundation
import Testing

@testable import GlassTubeCore

@Suite("Shorts length rule")
struct ShortsLengthTests {

    @Test("up to 180 s fits a Short; unknown length answers as asked")
    func fits() {
        #expect(ShortsLength.fits(180, unknown: false))
        #expect(!ShortsLength.fits(181, unknown: true))
        #expect(ShortsLength.fits(nil, unknown: true))
        #expect(!ShortsLength.fits(nil, unknown: false))
    }

    @Test("#shorts search keeps flagged videos and short ones, flags them, drops the rest")
    func shortsFromSearch() {
        let videos = [
            Video(id: "flagged", title: "", channelTitle: "", isShort: true),
            Video(id: "short", title: "", channelTitle: "", duration: 45),
            Video(id: "long", title: "", channelTitle: "", duration: 600),
            Video(id: "unknown", title: "", channelTitle: ""),
        ]

        let (shorts, dropped) = InnerTubeAPI.shortsFromSearch(videos, label: "test")

        #expect(shorts.map(\.id) == ["flagged", "short"])
        #expect(shorts.map(\.isShort) == [true, true])
        #expect(dropped.map(\.id) == ["long", "unknown"])
    }

    @Test("the next Shorts page continues the #shorts search with the last page's token")
    @MainActor
    func fetchMoreShortsContinuesTheSearch() async throws {
        let api = MockInnerTubeAPI()
        api.searchPagesByToken["page2"] = VideoGroup(
            title: "Search",
            videos: [
                Video(id: "next", title: "", channelTitle: "", duration: 30),
                Video(id: "long", title: "", channelTitle: "", duration: 600),
            ],
            nextPageToken: "page3")

        let page = try await api.fetchMoreShorts(continuationToken: "page2")

        #expect(api.calls == [.init(method: "search", args: ["#shorts", "page2"])])
        #expect(page.videos.map(\.id) == ["next"])
        #expect(page.videos.map(\.isShort) == [true])
        #expect(page.nextPageToken == "page3")
    }
}
