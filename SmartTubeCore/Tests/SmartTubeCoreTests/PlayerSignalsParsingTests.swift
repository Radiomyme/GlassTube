import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PlayerSignalsParsingTests
//
// `/player` answers carry `videoDetails.keywords` and `microformat.playerMicroformatRenderer
// .category` for the local genre guess. Some clients may leave them out: the guess works
// without them.

@Suite("Player content signals parsing")
struct PlayerSignalsParsingTests {

    private func response(keywords: [String]? = nil, category: String? = nil) -> [String: Any] {
        var details: [String: Any] = ["title": "A video", "author": "A channel", "channelId": "UC1"]
        if let keywords { details["keywords"] = keywords }
        var json: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "streamingData": ["hlsManifestUrl": "https://example.invalid/manifest.m3u8"],
            "videoDetails": details,
        ]
        if let category { json["microformat"] = ["playerMicroformatRenderer": ["category": category]] }
        return json
    }

    @Test("keywords and category are read")
    func both() {
        let signals = InnerTubeAPI.signals(from: response(keywords: ["recette", "cuisine"], category: "Howto & Style"))
        #expect(signals == ContentSignals(keywords: ["recette", "cuisine"], category: "Howto & Style"))
    }

    @Test("without keywords or microformat the signals are empty")
    func neither() {
        #expect(InnerTubeAPI.signals(from: response()) == ContentSignals())
        #expect(InnerTubeAPI.signals(from: [:]) == ContentSignals())
    }

    @Test("keywords without a microformat, and a microformat without keywords")
    func either() {
        #expect(InnerTubeAPI.signals(from: response(keywords: ["a"])) == ContentSignals(keywords: ["a"]))
        #expect(InnerTubeAPI.signals(from: response(category: "Music")) == ContentSignals(category: "Music"))
    }

    @Test("an empty category counts as none")
    func emptyCategory() {
        #expect(InnerTubeAPI.signals(from: response(category: "")).category == nil)
    }

    @Test("only the first 15 keywords are kept")
    func keywordCap() {
        let keywords = (1...20).map { "k\($0)" }
        let signals = InnerTubeAPI.signals(from: response(keywords: keywords))
        #expect(signals.keywords == Array(keywords.prefix(15)))
        #expect(ContentSignals.maxKeywords == 15)
    }

    @Test("parsePlayerInfo fills PlayerInfo.signals")
    func parsePlayerInfo() throws {
        let api = InnerTubeAPI(authToken: nil, session: URLSession(configuration: .ephemeral))
        let json = response(keywords: ["minecraft"], category: "Gaming")
        let info = try api.parsePlayerInfo(from: json, videoId: "abc")
        #expect(info.signals == ContentSignals(keywords: ["minecraft"], category: "Gaming"))

        let bare = try api.parsePlayerInfo(from: response(), videoId: "abc")
        #expect(bare.signals == ContentSignals())
    }
}
