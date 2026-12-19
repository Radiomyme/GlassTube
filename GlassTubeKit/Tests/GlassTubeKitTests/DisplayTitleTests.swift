import Foundation
import Testing

@testable import GlassTubeCore
@testable import GlassTubeKit

@Suite("Player title")
@MainActor
struct DisplayTitleTests {
    @Test("DeArrow's title shows in the player only while DeArrow is on")
    func deArrowTitleFollowsTheSetting() {
        let vm = PlaybackViewModel()
        var video = Video(id: "dearrow01", title: "YOU WON'T BELIEVE THIS", channelTitle: "Channel")
        video.deArrowTitle = "A calm, accurate title"
        vm.currentVideo = video

        var settings = AppSettings()
        settings.deArrowEnabled = true
        vm.updateSettings(settings)
        #expect(vm.displayTitle == "A calm, accurate title")

        settings.deArrowEnabled = false
        vm.updateSettings(settings)
        #expect(vm.displayTitle == "YOU WON'T BELIEVE THIS")
    }
}
