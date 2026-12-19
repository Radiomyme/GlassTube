import Foundation
import Testing

@testable import GlassTubeCore
@testable import GlassTubeKit
@testable import GlassTubeTV

@Suite("Transport bar menus")
@MainActor
struct TVNativePlayerStateTests {
    private func state() -> TVNativePlayerState {
        TVNativePlayerState(
            vm: PlaybackViewModel(), video: Video(id: "v", title: "Title v", channelTitle: "Channel"),
            settings: AppSettings())
    }

    @Test("A skip button, an Up Next card or a new description leaves the menus as they are")
    func changesTheMenusDontShow() {
        let before = state()
        var after = before
        after.description = "Updated description"
        after.upNextVideoId = "next"
        after.endScreenPickCount = 4
        after.endScreenPick = 1
        after.upSkipsToNextChapter = true

        #expect(after != before)
        #expect(after.menuState == before.menuState)
    }

    @Test("A like changes the menus")
    func likeChangesTheMenus() {
        let before = state()
        var after = before
        after.likeStatus = .like

        #expect(after.menuState != before.menuState)
    }
}
