@preconcurrency import AVFoundation
import SmartTubeCore
import UIKit
import os

private typealias VideoFormat = SmartTubeCore.VideoFormat

private let playerLog = AppLogger(category: "Player")

// MARK: - Exhaustive Playback Retry

extension PlaybackViewModel {

    // MARK: - Entry Points

    /// Main retry entry point: the fallback after the primary routes, and the target of the
    /// recovery reloads.
    ///
    /// One pass asks the clients in `FallbackCascade.sources` order; the first stream that plays ends the cascade.
    ///
    /// The first pass reuses the VisionOS answer this load already has (the stand-in for an
    /// iOS answer without URLs, or the VP9/AV1 path's); a later pass asks again for fresh URLs.
    func exhaustiveRetry(video: Video, originalError: Error?) async {
        let deadline = ContinuousClock.now + fallbackCascadeDeadline
        var pass = 1
        passes: while true {
            guard isCurrentLoad(video) else { return }
            session.retryAttempts = pass
            isLoading = true
            retryStatusMessage = FallbackCascade.statusMessage(pass: pass)
            playerLog.notice("Fallback pass \(pass)/\(FallbackCascade.maxPasses) for \(video.id)")

            // Evict the stale cache entry so each pass gets fresh signed URLs.
            await preloadCache.invalidatePlayerInfo(for: video.id)
            if pass > 1 { forgetVisionOSAnswer() }

            var sawNetworkError = false
            for source in FallbackCascade.sources where !session.refusedSources.contains(source) {
                guard isCurrentLoad(video) else { return }
                do {
                    if try await playFallbackSource(source, video: video, pass: pass) { return }
                } catch {
                    guard isCurrentLoad(video) else { return }
                    // VisionOS is refused more often than iOS (compare the VP9/AV1 path).
                    let blocksOnlyVisionOS = source == .visionOS && session.iOSAnswered
                    if FallbackCascade.stopsCascade(error), !blocksOnlyVisionOS {
                        playerLog.error("❌ blocked network reported by \(String(describing: source)) — \(error)")
                        self.error = error
                        isLoading = false
                        return
                    }
                    if FallbackCascade.isNetworkError(error) { sawNetworkError = true }
                    playerLog.notice("[\(String(describing: source))] player request failed: \(error)")
                }
                guard ContinuousClock.now < deadline else {
                    playerLog.error("❌ fallback cascade out of time after \(String(describing: source))")
                    break passes
                }
            }

            guard FallbackCascade.runsAnotherPass(after: pass, sawNetworkError: sawNetworkError) else { break }
            pass += 1
        }

        guard isCurrentLoad(video) else { return }
        playerLog.error("❌ All fallback clients failed for \(video.id)")
        error = APIError.unavailable("Unable to play this video")
        isLoading = false
    }

    /// Asks one fallback client for the video and tries to play its answer. Returns whether a
    /// stream started; throws the client's request error.
    private func playFallbackSource(_ source: FallbackSource, video: Video, pass: Int) async throws -> Bool {
        let profile = source.profile
        let info =
            profile.reusesLoadAnswer
            ? try await visionOSInfo(videoId: video.id).get() : try await profile.fetch(api, video.id)
        if profile.cacheable { await preloadCache.store(playerInfo: info, for: video.id) }
        let attempt = StreamAttempt(source, .cascade(pass: pass))
        guard profile.playsProgressiveFile else {
            return await tryAllStreams(video: video, info: info, attempt: attempt, skipMuxed: true)
        }
        guard info.bestMuxedDownloadURL != nil, isCurrentLoad(video) else { return false }
        retryStatusMessage = "Using fallback stream\u{2026}"
        guard await tryAllStreams(video: video, info: info, attempt: attempt) else { return false }
        // The progressive file is low quality: try AndroidVR again in the background.
        session.backgroundUpgradeTask?.cancel()
        session.backgroundUpgradeTask = loadBoundTask { [weak self] in
            await self?.backgroundQualityUpgrade(video: video)
        }
        return true
    }

    // MARK: - Background upgrade

    /// Background quality upgrade after the Android progressive file (360p) started playing.
    ///
    /// Fires after `PlaybackTuning.progressiveUpgradeDelay` so the initial `readyToPlay` playback is
    /// already running, then asks AndroidVR again (`upgradeToAdaptive`).
    func backgroundQualityUpgrade(video: Video) async {
        // Stabilisation delay — let readyToPlay fire and playback begin before replacing the item.
        try? await Task.sleep(for: PlaybackTuning.progressiveUpgradeDelay)
        guard isCurrentLoad(video) else {
            playerLog.notice("[VR→HLS/upgrade] video changed — cancelling quality upgrade")
            return
        }
        await upgradeToAdaptive(video: video)
    }

    /// Replaces the progressive file with AndroidVR's adaptive streams at the current position.
    /// On failure the progressive file plays on, back where it was: no error shown to the user.
    func upgradeToAdaptive(video: Video) async {
        // Try AndroidVR adaptive (CDN-exempt rqh=1, no HLS needed).
        // Useful when muxed (360p) is playing and AndroidVR can deliver 1080p+ via adaptive
        // composition. The 2s loadTracks timeout applies — if CDN stalls we bail quickly.
        do {
            let vrInfo = try await api.fetchPlayerInfoAndroidVR(videoId: video.id)
            guard isCurrentLoad(video) else { return }
            let vrPos = currentTime
            if vrPos > 0.5 { session.savedPositionToRestore = vrPos }
            let progressive = player.currentItem
            let generation = session.generation
            // Keeps the position while the new item loads.
            let hold = beginPositionHold()
            defer { endPositionHold(hold) }
            if await tryAllStreams(
                video: video, info: vrInfo, attempt: StreamAttempt(.androidVR, .upgrade), skipMuxed: true)
            {
                playerLog.notice("[upgrade] ✅ quality upgrade via AndroidVR adaptive complete")
                return
            }
            // The track loads ignore cancellation and can outlast the switch to another video,
            // whose session and resume position this is now.
            guard isCurrentLoad(video) else { return }
            session.savedPositionToRestore = nil
            restoreProgressiveItem(progressive, generation: generation)
            // The picker keeps AndroidVR's list so a quality tap can retry.
            playerLog.notice(
                "[upgrade] AndroidVR adaptive failed — \(availableFormats.count) formats visible in picker"
            )
        } catch {
            playerLog.notice("[upgrade] AndroidVR fetch failed: \(error)")
        }

        playerLog.notice("[upgrade] no quality upgrade available — staying on muxed stream")
    }

    /// A failed attempt replaced the progressive file's item before its own was ready: puts the
    /// progressive item back where it stopped, unless another load or the player's closing came
    /// meanwhile.
    func restoreProgressiveItem(_ progressive: AVPlayerItem?, generation: Int) {
        guard let progressive, player.currentItem !== progressive, session.generation == generation else { return }
        let position = progressive.currentTime().seconds
        playerLog.notice("[upgrade] back to the progressive file at \(Int(position))s")
        isSwappingItem = true
        player.replaceCurrentItem(with: progressive)
        isSwappingItem = false
        if position.isFinite, position > 0.5 { seek(to: position) }
        // Stopped or suspended meanwhile: the player resumes it, if at all.
        if !Task.isCancelled, playsAfterQualityChange { player.rate = Float(effectivePlaybackSpeed) }
    }

    /// Kept for the `PlaybackQualityManagerDelegate` protocol.
    /// Quality-switch 403 errors start a fresh fallback cascade.
    func retryWith403Recovery(video: Video, originalError: Error?) async {
        playerLog.notice("403 recovery (quality switch) — exhaustive retry for \(video.id)")
        // Without a seek target the new item would start at t=0.
        let pos = currentTime
        if pos > 0 {
            session.savedPositionToRestore = pos
        }
        session.retryAttempts = 0
        // The VisionOS answer's URLs may be what failed.
        forgetVisionOSAnswer()
        await exhaustiveRetry(video: video, originalError: originalError)
    }

    // MARK: - Stream Exhaustion

    /// Tries the streams of `info` in turn: HLS, then the adaptive files composed into one item,
    /// then (unless `skipMuxed`, which lets the caller try better clients before the 360p last
    /// resort) the progressive file. Returns true if one plays.
    func tryAllStreams(
        video: Video, info: PlayerInfo, attempt: StreamAttempt,
        skipMuxed: Bool = false
    ) async -> Bool {
        let label = attempt.description
        logAvailableStreams(of: info, label: label, skipMuxed: skipMuxed)

        if let hlsURL = info.hlsURL {
            playerLog.notice("[\(label)] Trying HLS")
            if await attemptURL(hlsURL, for: video, info: info, attempt: attempt.using(.hls)) { return true }
            playerLog.notice("[\(label)] HLS failed — trying adaptive composition")
        }

        // Composition avoids muxed CDN pot restrictions.
        if let videoURL = qualityCapVideoURL(from: info.formats), let audioURL = info.bestAdaptiveAudioURL {
            let composition = attempt.using(.composition)
            switch AdaptiveComposition.check(info, exemptFromRqh: attempt.profile.exemptFromRqh) {
            case .skipSABR:
                playerLog.notice(
                    "[\(label)] All adaptive video URLs are SABR (c=TVHTML5) — skipping loadTracks stall, falling through"
                )
            case .skipRqh:
                playerLog.notice(
                    "[\(label)] All adaptive video URLs are rqh=1 — skipping 8 s loadTracks stall, falling through")
            case .attemptDespiteRqh:
                playerLog.notice("[\(label)] rqh=1 but ANDROID_VR exempt — attempting adaptive composition")
                if await attemptComposition(
                    videoURL: videoURL, audioURL: audioURL, for: video, info: info, attempt: composition)
                {
                    return true
                }
                playerLog.notice("[\(label)] rqh=1 adaptive composition failed — falling through")
            case .attempt:
                playerLog.notice("[\(label)] Trying adaptive composition")
                if await attemptComposition(
                    videoURL: videoURL, audioURL: audioURL, for: video, info: info, attempt: composition)
                {
                    return true
                }
                if await tryLateCachedHLS(video: video, info: info, attempt: attempt) { return true }
                playerLog.notice("[\(label)] Adaptive composition failed — trying muxed")
            }
        }

        guard !skipMuxed, let muxedURL = info.bestMuxedDownloadURL else { return false }
        return await tryMuxed(muxedURL, video: video, info: info, attempt: attempt)
    }

    /// One log line with the streams `info` offers. The first adaptive URL tells SABR
    /// (c=TVHTML5) files from standard ones.
    private func logAvailableStreams(of info: PlayerInfo, label: String, skipMuxed: Bool) {
        let firstAdaptiveURL =
            info.formats.first(where: {
                $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
            })?.url?.logDescription ?? "none"
        playerLog.notice(
            "[\(label)] streams: HLS=\(info.hlsURL != nil) DASH=\(info.dashURL != nil) adaptiveVideo=\(qualityCapVideoURL(from: info.formats) != nil) adaptiveAudio=\(info.bestAdaptiveAudioURL != nil) muxed=\(info.bestMuxedDownloadURL != nil) skipMuxed=\(skipMuxed) firstAdaptiveURL=\(firstAdaptiveURL)"
        )
    }

    /// A background prefetch may have stored an HLS URL in the cache while the composition ran
    /// (seen in logs: hls=true stored mid-retry for LSMQ3U1Thzw). Tried before the progressive
    /// file because HLS brings the alternate audio tracks.
    private func tryLateCachedHLS(video: Video, info: PlayerInfo, attempt: StreamAttempt) async -> Bool {
        guard let freshInfo = await preloadCache.consume(videoId: video.id).playerInfo,
            let freshHLSURL = freshInfo.hlsURL, freshHLSURL != info.hlsURL
        else { return false }
        playerLog.notice("[\(attempt.description)] HLS URL appeared in cache after adaptive failed — trying HLS")
        return await attemptURL(freshHLSURL, for: video, info: freshInfo, attempt: attempt.lateHLS)
    }

    /// Tries the progressive (muxed) file, the last resort of an answer.
    private func tryMuxed(_ muxedURL: URL, video: Video, info: PlayerInfo, attempt: StreamAttempt) async -> Bool {
        let label = attempt.description
        // TVHTML5 SABR-protocol URLs serve binary data, not a standard MP4 container:
        // AVPlayer returns -11828 (AVFoundationErrorDomain "Cannot Open") for these.
        guard !muxedURL.absoluteString.contains("c=TVHTML5") else {
            playerLog.notice("[\(label)] Skipping SABR muxed URL (c=TVHTML5) — not a playable MP4")
            return false
        }
        playerLog.notice("[\(label)] Trying muxed")
        let muxedItag =
            URLComponents(url: muxedURL, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "itag" })?.value ?? "?"
        let muxedBitrate = info.formats.first(where: { $0.url == muxedURL })?.bitrate.map { "\($0/1000)kbps" } ?? "?"
        playerLog.notice(
            "[\(label)] muxed candidate: itag=\(muxedItag) bitrate=\(muxedBitrate) url=\(muxedURL.logDescription)")
        if await attemptURL(muxedURL, for: video, info: info, attempt: attempt.using(.muxed)) { return true }
        playerLog.notice("[\(label)] Muxed failed — no more alternatives for this client")
        return false
    }

    // MARK: - Helpers

    /// Auto caps at the display height; H.264 is preferred because Android-client AV1 needs a pot token (HTTP 403).
    private func qualityCapVideoURL(from formats: [VideoFormat]) -> URL? {
        let maxH: Int
        if settings.preferredQuality != .auto, let h = settings.preferredQuality.maxHeight {
            maxH = h
        } else {
            maxH = Self.displayMaxVideoHeight()
        }
        return PlaybackQualityManager.selectBestVideoFormat(
            from: formats,
            preferredMaxHeight: maxH,
            preferH264: true
        )?.url
    }

    /// The shorter native dimension is the height of 16:9 content; 2160 with no scene.
    static func displayMaxVideoHeight() -> Int {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
        guard let bounds = screen?.nativeBounds else { return 2160 }
        return Int(min(bounds.width, bounds.height))
    }
}
