import Foundation
import os

private let watchLog = Logger(subsystem: appSubsystem, category: "WatchStats")

// MARK: - WatchSessionRecorder
//
// Measures one video load (a "session") at a time. The player ticks it every 0.5 s; it credits
// wall-clock seconds through a `WatchMeter`, keeps watching and listening apart, and hands the
// seconds to its sink as `WatchSlice`s: every 30 credited seconds, and at each flush point the
// player calls (another video, stop, background, the end of the video). A session that passes
// the play bar marks exactly one slice as a play.

/// The video a session measures, reduced to what the statistics keep.
public struct WatchContext: Sendable, Equatable {
    public var videoId: String
    public var title: String
    public var channelTitle: String
    /// The channel's key in the local stores: its ID, else "t:" + its title; empty when the video
    /// has neither yet (opened before its details came).
    public var channelKey: String
    public var isShort: Bool
    public var isLive: Bool
    /// The video's length in seconds; nil or 0 for live videos.
    public var duration: Double?

    public init(
        videoId: String, title: String, channelTitle: String, channelKey: String,
        isShort: Bool = false, isLive: Bool = false, duration: Double? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.channelTitle = channelTitle
        self.channelKey = channelKey
        self.isShort = isShort
        self.isLive = isLive
        self.duration = duration
    }

    /// `isShortsPlayer`: the video plays in the Shorts player, whatever the feed said about it.
    public init(video: Video, isShortsPlayer: Bool) {
        let channelKey =
            if let channelId = video.channelId, !channelId.isEmpty {
                channelId
            } else if !video.channelTitle.isEmpty {
                "t:\(video.channelTitle)"
            } else {
                ""
            }
        self.init(
            videoId: video.id, title: video.title, channelTitle: video.channelTitle, channelKey: channelKey,
            isShort: isShortsPlayer || video.isShort, isLive: video.isLive, duration: video.duration)
    }
}

/// Seconds measured for one video since the last slice.
public struct WatchSlice: Sendable, Equatable {
    public var context: WatchContext
    public var watchSeconds: Double
    public var listenSeconds: Double
    /// True on the one slice where the session passed the play bar.
    public var countsAsPlay: Bool
    public var endedAt: Date

    public init(
        context: WatchContext, watchSeconds: Double, listenSeconds: Double, countsAsPlay: Bool, endedAt: Date
    ) {
        self.context = context
        self.watchSeconds = watchSeconds
        self.listenSeconds = listenSeconds
        self.countsAsPlay = countsAsPlay
        self.endedAt = endedAt
    }
}

/// Where a recorder hands its slices (the local profile, or the statistics store).
@MainActor
public protocol WatchSliceSink: AnyObject {
    func record(_ slice: WatchSlice)
}

@MainActor
public final class WatchSessionRecorder {
    /// Pending seconds that make the recorder hand a slice to its sink.
    public static let flushEvery: Double = 30
    /// A regular or live video counts as a play after this many seconds (or half its length).
    public static let playBar: Double = 30
    /// A Short counts as a play after this many seconds.
    public static let shortsPlayBar: Double = 5
    /// Pending seconds below this are kept for the next slice instead of making one.
    private static let minimumSlice: Double = 1

    public private(set) var context: WatchContext?
    /// Seconds credited since `begin` for this video.
    public private(set) var sessionSeconds: Double = 0

    private let sink: (any WatchSliceSink)?
    private let now: () -> Date
    private var meter = WatchMeter()
    private var pendingWatch: Double = 0
    private var pendingListen: Double = 0
    private var playCounted = false

    public init(sink: (any WatchSliceSink)?, now: @escaping () -> Date = Date.init) {
        self.sink = sink
        self.now = now
    }

    /// A new video: flushes the previous one first. The same video id keeps the session (and
    /// takes the new metadata).
    public func begin(_ context: WatchContext) {
        if self.context?.videoId == context.videoId {
            self.context = context
            return
        }
        flush()
        self.context = context
        resetSession()
    }

    /// Same video, richer metadata (player info arrived). Ignored for another id.
    public func update(_ context: WatchContext) {
        guard self.context?.videoId == context.videoId else { return }
        self.context = context
    }

    /// One player tick. Credits the seconds since the last playing tick to `mode`, and hands a
    /// slice to the sink once `flushEvery` seconds are pending.
    public func tick(at instant: ContinuousClock.Instant, isPlaying: Bool, mode: WatchMode) {
        guard context != nil else {
            meter.pause()
            return
        }
        let credit = meter.tick(at: instant, isPlaying: isPlaying)
        guard credit > 0 else { return }
        switch mode {
        case .watching: pendingWatch += credit
        case .listening: pendingListen += credit
        }
        sessionSeconds += credit
        if pendingWatch + pendingListen >= Self.flushEvery { emit() }
    }

    /// Hands pending seconds (if ≥ 1 s, or if the play is due) to the sink, and pauses the meter
    /// so the time until the next tick isn't credited.
    public func flush() {
        meter.pause()
        emit()
    }

    /// Flushes and forgets the video.
    public func end() {
        flush()
        context = nil
        resetSession()
    }

    // MARK: - Private

    /// What a session needs for its load to count as a play.
    private func playBar(for context: WatchContext) -> Double {
        if context.isShort { return Self.shortsPlayBar }
        if let duration = context.duration, duration > 0 { return min(Self.playBar, duration / 2) }
        return Self.playBar
    }

    private func emit() {
        guard let context else { return }
        let playDue = !playCounted && sessionSeconds >= playBar(for: context)
        guard playDue || pendingWatch + pendingListen >= Self.minimumSlice else { return }
        let slice = WatchSlice(
            context: context, watchSeconds: pendingWatch, listenSeconds: pendingListen,
            countsAsPlay: playDue, endedAt: now())
        pendingWatch = 0
        pendingListen = 0
        if playDue { playCounted = true }
        watchLog.debug(
            "Slice: \(slice.watchSeconds, format: .fixed(precision: 1)) s watched, \(slice.listenSeconds, format: .fixed(precision: 1)) s listened, play \(playDue)"
        )
        sink?.record(slice)
    }

    private func resetSession() {
        meter.pause()
        sessionSeconds = 0
        pendingWatch = 0
        pendingListen = 0
        playCounted = false
    }
}
