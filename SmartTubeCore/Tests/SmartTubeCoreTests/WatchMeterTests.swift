import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - WatchMeterTests

@Suite("WatchMeter")
struct WatchMeterTests {
    private let start = ContinuousClock.now

    private func at(_ milliseconds: Int) -> ContinuousClock.Instant {
        start.advanced(by: .milliseconds(milliseconds))
    }

    @Test("the first tick credits nothing, the next ones the time between ticks")
    func firstTickCreditsZero() {
        var meter = WatchMeter()
        #expect(meter.tick(at: at(0), isPlaying: true) == 0)
        #expect(meter.tick(at: at(500), isPlaying: true) == 0.5)
        #expect(meter.tick(at: at(1000), isPlaying: true) == 0.5)
    }

    @Test("a long gap (suspension, a seek, a late tick) credits at most 1.5 s")
    func gapIsCapped() {
        var meter = WatchMeter()
        _ = meter.tick(at: at(0), isPlaying: true)
        #expect(meter.tick(at: at(60_000), isPlaying: true) == 1.5)
        #expect(meter.tick(at: at(61_200), isPlaying: true) == 1.2)
    }

    @Test("a paused tick credits nothing, nor does the first playing tick after it")
    func pausedTicksCreditZero() {
        var meter = WatchMeter()
        _ = meter.tick(at: at(0), isPlaying: true)
        #expect(meter.tick(at: at(500), isPlaying: false) == 0)
        #expect(meter.tick(at: at(1000), isPlaying: true) == 0)
        #expect(meter.tick(at: at(1500), isPlaying: true) == 0.5)
    }

    @Test("pause() forgets the last tick")
    func pauseResets() {
        var meter = WatchMeter()
        _ = meter.tick(at: at(0), isPlaying: true)
        meter.pause()
        #expect(meter.tick(at: at(500), isPlaying: true) == 0)
        #expect(meter.tick(at: at(1000), isPlaying: true) == 0.5)
    }

    @Test("a tick that isn't later than the last one credits nothing")
    func nonIncreasingTick() {
        var meter = WatchMeter()
        _ = meter.tick(at: at(1000), isPlaying: true)
        #expect(meter.tick(at: at(1000), isPlaying: true) == 0)
    }
}
