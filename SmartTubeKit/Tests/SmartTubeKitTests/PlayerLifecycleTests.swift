import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeKit

@Suite("Player lifecycle")
@MainActor
struct PlayerLifecycleTests {
    @Test("Coming back to a paused player re-installs the observers suspend removed")
    func reattachRestoresObservers() {
        let vm = PlaybackViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        vm.suspend()
        #expect(vm.rateObserver == nil)
        #expect(vm.endObserverTask == nil)

        vm.reattach()

        #expect(vm.rateObserver != nil)
        #expect(vm.endObserverTask != nil)
        #expect(vm.playbackFailureObserverTask != nil)
        #expect(!vm.isPlaying)
    }

    @Test("Closing the player releases its item, timer and observers")
    func closeTearsDown() {
        let vm = PlaybackViewModel()
        vm.currentVideo = Video(id: "close-1", title: "Video", channelTitle: "Ch")
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        vm.setSleepTimer(minutes: 15)

        vm.close()

        #expect(vm.player.currentItem == nil)
        #expect(vm.parkedVideoId == nil)
        #expect(vm.sleepTimerMinutes == nil)
        #expect(vm.endObserverTask == nil)
        #expect(vm.rateObserver == nil)
    }

    @Test("Going to the background pauses with no stall to recover from, and coming back resumes")
    func backgroundPauseIsNoStall() {
        let vm = PlaybackViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        vm.isPlaying = true

        vm.handleBackground()

        #expect(!vm.isPlaying)
        // The rate observer's self-heal would start the video again in the background.
        #expect(!vm.rateDropIsUnexpected(newRate: 0))

        vm.handleForeground()

        #expect(vm.isPlaying)
        #expect(!vm.resumesInForeground)
    }

    @Test("A video paused before the background stays paused on return")
    func pausedStaysPaused() {
        let vm = PlaybackViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))

        vm.handleBackground()
        vm.handleForeground()

        #expect(!vm.isPlaying)
    }

    @Test("Apple's player keeps the video paused on return from the background")
    func systemOwnedTransportStaysPaused() {
        let vm = PlaybackViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        vm.transportIsSystemOwned = true
        vm.isPlaying = true

        vm.handleBackground()
        vm.handleForeground()

        #expect(!vm.isPlaying)
    }

    @Test("A flag left from an earlier background doesn't restart a video paused since")
    func staleFlagIsCleared() {
        let vm = PlaybackViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        vm.resumesInForeground = true

        vm.handleBackground()

        #expect(!vm.resumesInForeground)
        vm.handleForeground()
        #expect(!vm.isPlaying)
    }
}
