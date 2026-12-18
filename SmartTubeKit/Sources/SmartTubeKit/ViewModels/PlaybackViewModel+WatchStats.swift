import AVFoundation
import Foundation
import SmartTubeCore

private let watchStatsLog = AppLogger(category: "WatchStats")

// MARK: - Watch and listening time (Recap)
//
// The player measures the seconds Recap counts: every time-observer tick goes to the
// `WatchSessionRecorder`, which credits wall-clock time (not media time) while the video plays
// and hands the local profile a slice every 30 seconds and at each flush point (another video,
// stop, close, suspend, the background, the end of the video). Nothing is measured with Watch
// History or "Learn From What I Watch" off. In-memory work only on the tick: the statistics
// store writes at most once a minute, and the flush points that may end the app's run write now.

extension PlaybackViewModel {
    /// Off with Watch History off or "Learn From What I Watch" off.
    var recordsWatchStats: Bool {
        settings.historyState == .enabled && settings.personalizationEnabled
    }

    /// Listening: audio-only mode, or background playback that isn't Picture in Picture (iPhone).
    /// On Apple TV nothing plays in the background, so only audio-only mode is listening.
    var watchMode: WatchMode {
        isAudioOnlyMode || (isPlayingInBackground && !isInPictureInPicture) ? .listening : .watching
    }

    /// The time observer's tick (every 0.5 s while the item's time moves).
    func noteWatchTick(at instant: ContinuousClock.Instant = .now) {
        noteWatchTick(at: instant, isPlaying: player.timeControlStatus == .playing)
    }

    /// One tick, with whether the video plays. No gate on the duration: live videos count.
    func noteWatchTick(at instant: ContinuousClock.Instant, isPlaying: Bool) {
        guard recordsWatchStats else { return }
        let before = watchRecorder.sessionSeconds
        watchRecorder.tick(at: instant, isPlaying: isPlaying, mode: watchMode)
        // Whether ticks still come on a locked iPhone playing in the background: one line per
        // 30 s credited there, readable in the device's log.
        let every = WatchSessionRecorder.flushEvery
        let after = watchRecorder.sessionSeconds
        if isPlayingInBackground, Int(after / every) > Int(before / every) {
            watchStatsLog.notice(
                "[watchStats] background ticks credited — session \(Int(after))s, \(watchMode.rawValue), PiP \(isInPictureInPicture)"
            )
        }
    }

    /// A video was made current by `load()`: its session starts (the last one was flushed).
    func beginWatchSession(for video: Video) {
        watchRecorder.begin(WatchContext(video: video, isShortsPlayer: isShortsPlayer))
    }

    /// The player's answer arrived (or changed): the session takes its richer metadata (channel,
    /// length, live), and the video's genre guess goes to its channel, once per video.
    func refreshWatchContext() {
        guard let info = playerInfo, let current = watchRecorder.context, info.video.id == current.videoId else {
            return  // No answer yet, or a stale one for another video.
        }
        let context = Self.watchContext(of: info.video, keeping: current, isShortsPlayer: isShortsPlayer)
        watchRecorder.update(context)
        // Shorts are kept out of taste.
        guard recordsWatchStats, !context.isShort, genreNotedVideoId != info.video.id else { return }
        genreNotedVideoId = info.video.id
        guard
            let guess = GenreClassifier.classify(
                title: info.video.title, channelTitle: info.video.channelTitle, signals: info.signals,
                description: info.video.description ?? nextDescription)
        else { return }
        profile.noteGenre(guess, channelKey: context.channelKey)
    }

    /// The context of the player answer's `video`, keeping what the session `known` from the
    /// feed's video and the answer lacks (a channel ID, a title, a length, that it is a Short).
    static func watchContext(of video: Video, keeping known: WatchContext, isShortsPlayer: Bool) -> WatchContext {
        var context = WatchContext(video: video, isShortsPlayer: isShortsPlayer)
        context.isShort = context.isShort || known.isShort
        if context.title.isEmpty { context.title = known.title }
        if context.channelTitle.isEmpty { context.channelTitle = known.channelTitle }
        if video.channelId?.isEmpty ?? true, !known.channelKey.isEmpty { context.channelKey = known.channelKey }
        if (context.duration ?? 0) <= 0, !context.isLive { context.duration = known.duration }
        return context
    }

    /// Hands the pending seconds to the profile. `persist`: the app may stop running after this
    /// point (stop, close, the background), so the statistics are written now.
    func flushWatchStats(persist: Bool = false) {
        watchRecorder.flush()
        guard persist else { return }
        profile.persistNow()
        if let videoId = watchRecorder.context?.videoId, recordsWatchStats {
            watchStatsLog.notice(
                "[watchStats] flushed \(videoId) — session \(Int(watchRecorder.sessionSeconds))s, \(watchMode.rawValue), background \(isPlayingInBackground)"
            )
        }
    }

    /// The Shorts player: its videos count as Shorts, whatever the feed said about them.
    public func markAsShortsPlayer() {
        guard !isShortsPlayer else { return }
        isShortsPlayer = true
        // A video already loaded is measured as a Short from now on.
        if var context = watchRecorder.context {
            context.isShort = true
            watchRecorder.update(context)
        }
    }

    /// Whether the video plays in a Picture in Picture window (iPhone): watched, even in the
    /// background.
    public func setPictureInPicture(_ active: Bool) {
        isInPictureInPicture = active
    }
}
