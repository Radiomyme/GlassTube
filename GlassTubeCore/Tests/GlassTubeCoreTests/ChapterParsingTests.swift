import Foundation
import Testing

@testable import GlassTubeCore

@Suite("Chapters from the WEB /next response")
struct ChapterParsingTests {
    private func marker(_ title: String, at seconds: Int) -> [String: Any] {
        [
            "macroMarkersListItemRenderer": [
                "title": ["simpleText": title],
                "onTap": ["watchEndpoint": ["startTimeSeconds": seconds]],
            ]
        ]
    }

    private func panel(_ markers: [[String: Any]]) -> [String: Any] {
        [
            "engagementPanelSectionListRenderer": [
                "content": ["macroMarkersListRenderer": ["contents": markers]]
            ]
        ]
    }

    @Test("Chapters come back in time order")
    func sortedByTime() {
        let json: [String: Any] = ["engagementPanels": [panel([marker("Outro", at: 90), marker("Intro", at: 0)])]]

        let chapters = InnerTubeAPI().parseChapters(from: json)

        #expect(chapters.map(\.title) == ["Intro", "Outro"])
        #expect(chapters.map(\.startTime) == [0, 90])
    }

    @Test("The same chapters in two panels are kept once")
    func twoPanelsKeptOnce() {
        let markers = [marker("Intro", at: 0), marker("watchOS", at: 2495)]
        let json: [String: Any] = ["engagementPanels": [panel(markers), panel(markers)]]

        let chapters = InnerTubeAPI().parseChapters(from: json)

        #expect(chapters.map(\.title) == ["Intro", "watchOS"])
    }
}
