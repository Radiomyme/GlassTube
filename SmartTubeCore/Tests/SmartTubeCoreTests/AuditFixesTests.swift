import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Audit fixes")
struct AuditFixesTests {

    @Test("VideoPreloadCache.consume on cache misses does not evict stored entries")
    func cacheMissDoesNotEvictLRU() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = VideoPreloadCache(
            disk: VideoDiskCache(cacheDir: folder),
            monitorsNetworkPath: false
        )
        let info = PlayerInfo(
            video: Video(id: "kept", title: "Kept", channelTitle: "Ch"),
            formats: [], hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: []
        )
        await cache.store(playerInfo: info, for: "kept")
        for index in 0..<40 {
            _ = await cache.consume(videoId: "miss-\(index)")
        }
        #expect(await cache.consume(videoId: "kept").playerInfo?.video.id == "kept")
    }

    @Test("VideoDiskCache overwrite updates byte estimate accurately")
    func diskCacheOverwriteAccounting() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = VideoDiskCache(cacheDir: folder)
        let payload = String(repeating: "a", count: 10_000)
        for _ in 0..<5 {
            cache.store(payload, videoId: "same", dataType: "blob")
        }
        cache.waitForWrites()
        #expect(cache.currentEstimate() < 15_000)
        #expect(cache.load(String.self, videoId: "same", dataType: "blob") == payload)
    }

    @Test("parseVideoGroup applies section header date to richItemRenderer and isolates shelf continuations")
    func richItemDateAndShelfContinuation() throws {
        let api = InnerTubeAPI()
        let json: [String: Any] = [
            "contents": [
                "sectionListRenderer": [
                    "continuations": [["nextContinuationData": ["continuation": "feed-next"]]],
                    "contents": [
                        [
                            "itemSectionRenderer": [
                                "header": ["itemSectionHeaderRenderer": ["title": ["simpleText": "Yesterday"]]],
                                "contents": [
                                    [
                                        "richItemRenderer": [
                                            "content": [
                                                "videoRenderer": [
                                                    "videoId": "vid1",
                                                    "title": ["simpleText": "Video 1"],
                                                ]
                                            ]
                                        ]
                                    ]
                                ],
                            ]
                        ],
                        [
                            "shelfRenderer": [
                                "content": [
                                    "continuations": [["nextContinuationData": ["continuation": "shelf-only"]]]
                                ]
                            ]
                        ],
                    ],
                ]
            ]
        ]
        let group = try api.parseVideoGroupForTesting(json, title: "Test")
        #expect(group.videos.first?.publishedAt != nil)
        #expect(group.nextPageToken == "feed-next")
    }

    @Test("parseRelativeDate handles absurdly large integers without trapping")
    func hugeRelativeDateNoOverflow() {
        let api = InnerTubeAPI()
        _ = api.parseRelativeDate("999999999999999 years ago")
    }

    @Test("extractYouTubeVisitorData decodes ytcfg VISITOR_DATA and visitorData keys")
    func visitorDataExtraction() {
        let html1 = #"<script>ytcfg.set({"VISITOR_DATA":"Cgt123\u003d"});</script>"#
        #expect(extractYouTubeVisitorData(from: html1) == "Cgt123=")
        let html2 = #"<script>{"visitorData": "Cgt456"}</script>"#
        #expect(extractYouTubeVisitorData(from: html2) == "Cgt456")
    }
}
