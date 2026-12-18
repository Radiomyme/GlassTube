import Foundation

// MARK: - WatchMeter
//
// Turns the player's periodic ticks (every 0.5 s) into seconds watched, by the wall clock, not
// the media clock: a minute watched at 2× counts as a minute, and seeks, stalls, suspension or
// missing ticks never add time. Each gap between two playing ticks counts, capped at
// `maxTickGap`, so a tick that arrives late (the app was suspended) credits at most 1.5 s.
// Live videos (no duration) count like any other.

/// How the user took in a video: on screen, or as audio (audio-only mode, background playback).
public enum WatchMode: String, Codable, Sendable {
    case watching, listening
}

public struct WatchMeter: Sendable {
    /// The most one gap between two ticks can credit.
    public static let maxTickGap: Duration = .milliseconds(1500)

    /// The last tick that was playing; nil after a paused tick or `pause()`.
    private var lastPlayingTick: ContinuousClock.Instant?

    public init() {}

    /// Seconds to credit: min(now − last, 1.5 s), only when this tick and the previous one were
    /// both playing. The first tick, and the first after a pause, credit 0.
    public mutating func tick(at now: ContinuousClock.Instant, isPlaying: Bool) -> Double {
        guard isPlaying else {
            lastPlayingTick = nil
            return 0
        }
        defer { lastPlayingTick = now }
        guard let last = lastPlayingTick, now > last else { return 0 }
        return min(now - last, Self.maxTickGap).seconds
    }

    /// Forgets the last tick, so the next one credits nothing.
    public mutating func pause() {
        lastPlayingTick = nil
    }
}

extension Duration {
    /// The duration in seconds, with its fraction.
    fileprivate var seconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
