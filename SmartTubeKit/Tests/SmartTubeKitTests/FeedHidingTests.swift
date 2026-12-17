import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeKit

/// "Not Interested" and "Don't Recommend Channel" take the video out of Related, so Next and
/// autoplay never play what the user just turned down.
@Suite("Related without hidden videos")
@MainActor
struct FeedHidingTests {
    private let current = Video(id: "current", title: "Current", channelTitle: "Ch")
    private let first = Video(id: "first", title: "First", channelTitle: "A", channelId: "UCa")
    private let second = Video(id: "second", title: "Second", channelTitle: "B", channelId: "UCb")

    private func player() -> PlaybackViewModel {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.currentVideo = current
        vm.relatedVideos = [first, second]
        vm.hasNext = true
        return vm
    }

    @Test("Not Interested on a related video takes it out of Related")
    func hiddenVideoLeavesRelated() async {
        let vm = player()

        // The observer subscribes when its task starts: post until it has seen one.
        for _ in 0..<10_000 where vm.relatedVideos.count == 2 {
            NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": first.id])
            await Task.yield()
        }

        #expect(vm.relatedVideos.map(\.id) == [second.id])
        #expect(vm.hasNext)
    }

    @Test("Don't Recommend Channel takes the channel's videos out, and Next goes off with the last")
    func hiddenChannelLeavesRelated() async {
        let vm = player()
        vm.relatedVideos = [first]

        for _ in 0..<10_000 where !vm.relatedVideos.isEmpty {
            NotificationCenter.default.post(name: .hideChannelFromFeed, object: nil, userInfo: ["channelId": "UCa"])
            await Task.yield()
        }

        #expect(vm.relatedVideos.isEmpty)
        #expect(!vm.hasNext)
    }

    @Test("Related leaves out the channels blocked in Settings")
    func blockedChannelsLeftOut() {
        let vm = player()
        vm.settings.blockedChannels = ["UCb": "B"]

        #expect(vm.withoutBlockedChannels([first, second]).map(\.id) == [first.id])
    }
}
