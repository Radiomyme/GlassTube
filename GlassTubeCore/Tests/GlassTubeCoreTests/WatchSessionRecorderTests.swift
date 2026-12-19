import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - WatchSessionRecorderTests

/// Keeps every slice a recorder hands over.
@MainActor
final class SliceSpy: WatchSliceSink {
    private(set) var slices: [WatchSlice] = []

    func record(_ slice: WatchSlice) { slices.append(slice) }

    var watchSeconds: Double { slices.map(\.watchSeconds).reduce(0, +) }
    var listenSeconds: Double { slices.map(\.listenSeconds).reduce(0, +) }
    var plays: Int { slices.filter(\.countsAsPlay).count }
}

@MainActor
@Suite("WatchSessionRecorder")
final class WatchSessionRecorderTests {
    private let spy: SliceSpy
    private let recorder: WatchSessionRecorder
    private let start = ContinuousClock.now
    /// Milliseconds since `start` of the next tick.
    private var clock = 0

    init() {
        let spy = SliceSpy()
        self.spy = spy
        recorder = WatchSessionRecorder(sink: spy, now: { Date(timeIntervalSince1970: 1_000) })
    }

    private func context(
        _ id: String, isShort: Bool = false, isLive: Bool = false, duration: Double? = 600
    ) -> WatchContext {
        WatchContext(
            videoId: id, title: "Title \(id)", channelTitle: "Chan", channelKey: "UC1",
            isShort: isShort, isLive: isLive, duration: duration)
    }

    /// One tick, 0.5 s after the last one.
    private func tick(playing: Bool, mode: WatchMode = .watching) {
        clock += 500
        recorder.tick(at: start.advanced(by: .milliseconds(clock)), isPlaying: playing, mode: mode)
    }

    /// Credits exactly `seconds`: a paused tick, then playing ticks every 0.5 s.
    private func play(_ seconds: Double, mode: WatchMode = .watching) {
        tick(playing: false, mode: mode)
        for _ in 0...Int(seconds * 2) { tick(playing: true, mode: mode) }
    }

    @Test("a slice goes to the sink once 30 s are pending")
    func flushesAt30Seconds() {
        recorder.begin(context("a"))
        play(29.5)
        #expect(spy.slices.isEmpty)
        play(0.5)
        #expect(spy.slices.count == 1)
        #expect(spy.slices.first?.watchSeconds == 30)
        #expect(spy.slices.first?.endedAt == Date(timeIntervalSince1970: 1_000))
        #expect(recorder.sessionSeconds == 30)
    }

    @Test("begin() with another video flushes the old one first")
    func beginAnotherFlushes() {
        recorder.begin(context("a"))
        play(10)
        recorder.begin(context("b"))
        #expect(spy.slices.map(\.context.videoId) == ["a"])
        #expect(spy.slices.first?.watchSeconds == 10)
        #expect(recorder.context?.videoId == "b")
        #expect(recorder.sessionSeconds == 0)
    }

    @Test("begin() with the same video keeps the session and takes the new details")
    func beginSameKeepsSession() {
        recorder.begin(context("a"))
        play(10)
        var richer = context("a")
        richer.title = "Better title"
        recorder.begin(richer)
        #expect(spy.slices.isEmpty)
        #expect(recorder.sessionSeconds == 10)
        #expect(recorder.context?.title == "Better title")
    }

    @Test("update() takes details for the same video only")
    func updateSameVideoOnly() {
        recorder.begin(context("a"))
        var other = context("b")
        other.title = "Other"
        recorder.update(other)
        #expect(recorder.context?.videoId == "a")
        var richer = context("a")
        richer.channelKey = "UC2"
        recorder.update(richer)
        #expect(recorder.context?.channelKey == "UC2")
    }

    @Test("a video counts as a play once, on the slice that passed 30 s")
    func playBarCountsOnce() {
        recorder.begin(context("a"))
        play(20)
        recorder.flush()
        #expect(spy.plays == 0)
        play(20)
        recorder.flush()
        play(40)
        recorder.end()
        #expect(spy.plays == 1)
        #expect(spy.slices.filter(\.countsAsPlay).map(\.watchSeconds) == [20])
    }

    @Test("a short video counts as a play at half its length")
    func playBarHalfOfShortVideo() {
        recorder.begin(context("a", duration: 20))
        play(10)
        recorder.flush()
        #expect(spy.plays == 1)
    }

    @Test("a Short counts as a play after 5 s")
    func shortsPlayBar() {
        recorder.begin(context("s", isShort: true, duration: 60))
        play(4.5)
        recorder.flush()
        #expect(spy.plays == 0)
        play(1)
        recorder.flush()
        #expect(spy.plays == 1)
    }

    @Test("watching and listening seconds are kept apart")
    func modesSplit() {
        recorder.begin(context("a"))
        play(10, mode: .watching)
        play(6, mode: .listening)
        recorder.flush()
        #expect(spy.watchSeconds == 10)
        #expect(spy.listenSeconds == 6)
    }

    @Test("a live video with no length counts, and its play bar is 30 s")
    func liveWithoutDurationCounts() {
        recorder.begin(context("live", isLive: true, duration: nil))
        play(29)
        recorder.flush()
        #expect(spy.watchSeconds == 29)
        #expect(spy.plays == 0)
        play(1)
        recorder.flush()
        #expect(spy.plays == 1)
    }

    @Test("paused time and the gap after a flush aren't counted")
    func pausesNotCounted() {
        recorder.begin(context("a"))
        for _ in 0..<11 { tick(playing: true) }  // 5 s
        tick(playing: false)
        tick(playing: false)
        for _ in 0..<11 { tick(playing: true) }  // 5 s more
        recorder.flush()
        clock += 60_000
        for _ in 0..<3 { tick(playing: true) }  // 1 s, not 61 s
        recorder.end()
        #expect(spy.watchSeconds == 11)
    }

    @Test("less than a second makes no slice; without a video nothing counts")
    func tinyAndNoContext() {
        play(10)
        #expect(spy.slices.isEmpty)
        recorder.begin(context("a"))
        play(0.5)
        recorder.flush()
        #expect(spy.slices.isEmpty)
        recorder.end()
        #expect(recorder.context == nil)
    }

    @Test("a context built from a video uses its channel ID, else its channel title, else nothing")
    func contextFromVideo() {
        let video = Video(id: "v", title: "T", channelTitle: "Chan", channelId: "UC9", duration: 90)
        let withId = WatchContext(video: video, isShortsPlayer: false)
        #expect(withId.channelKey == "UC9")
        #expect(withId.duration == 90)
        #expect(!withId.isShort)
        let noId = WatchContext(video: Video(id: "v", title: "T", channelTitle: "Chan"), isShortsPlayer: true)
        #expect(noId.channelKey == "t:Chan")
        #expect(noId.isShort)
        let bare = WatchContext(
            video: Video(id: "v", title: "", channelTitle: "", channelId: ""), isShortsPlayer: false)
        #expect(bare.channelKey.isEmpty)
    }
}
