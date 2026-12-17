import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - The regular route
//
// The load's own answer played as it is (`PlaybackRoute.Stream.regular`): YouTube's HLS master
// playlist with a 360p fast start, or its progressive file. A failure reloads through
// `reloadInPlace`.

extension PlaybackViewModel {
    /// Plays `streamURL`, the preferred stream of the load's answer `info` for `video`.
    ///
    /// The first item always plays the master HLS playlist, whatever the quality: only it
    /// carries the EXT-X-MEDIA audio renditions (dubbed tracks), and a variant without them
    /// leaves the audio silent. Quality is steered through the item's ABR hints instead:
    /// 360p for a fast first frame, then the preferred quality.
    func startRegularStream(video: Video, info: PlayerInfo, streamURL: URL) async {
        let isHLS = info.hlsURL != nil && streamURL == info.hlsURL
        let route = PlaybackRoute(.regular(hls: isHLS))
        selectPreferredFormat()
        playerLog.notice("Starting AVPlayer with: \(streamURL.logDescription)")
        session.lastAttemptedStreamURL = streamURL
        // Browser UA plus Origin and Referer unlock the higher variants; direct files are signed for iOS.
        var headers = ["User-Agent": isHLS ? InnerTubeClients.Web.userAgent : InnerTubeClients.iOS.userAgent]
        if isHLS {
            headers["Origin"] = "https://www.youtube.com"
            headers["Referer"] = "https://www.youtube.com/"
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: streamURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))
        // At 360p / 1.5 Mbps the 0.5 s startup buffer is ~94 KB, well under a single CDN
        // segment. The quality ramp after readyToPlay resets it.
        applyFastStart(to: item)
        let rampsQuality = info.hlsURL != nil
        if rampsQuality {
            // A low-bitrate first segment puts the first frame on screen as quickly as possible.
            item.preferredMaximumResolution = CGSize(width: 640, height: 360)
            item.preferredPeakBitRate = peakBitRate(for: 360)
            let target = settings.preferredQuality.maxHeight.map { "\($0)p" } ?? "Auto"
            playerLog.notice("[fast-start] initial ABR hint → 360p (preferred target: \(target))")
        }
        // Install the item before wiring the observer, or statusStream may fire with stale state.
        player.replaceCurrentItem(with: item)
        duration = info.video.duration ?? 0
        itemObserverTask?.cancel()
        itemObserverTask = Task { [weak self] in
            for await status in item.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
                // A replaced item's news is not the current video's.
                guard let self, !Task.isCancelled, item === self.player.currentItem else { return }
                switch status {
                case .readyToPlay:
                    self.regularItemBecameReady(item, route: route, rampsQuality: rampsQuality)
                case .failed:
                    playerLog.error("❌ AVPlayerItem failed: \(item.error?.logDescription ?? "nil")")
                    self.reloadAfterPrimaryFailure(error: item.error)
                case .unknown:
                    playerLog.notice("AVPlayerItem status: unknown (loading)")
                @unknown default:
                    break
                }
            }
            // The stream ended without ready or failed: the deadline passed. A route that
            // replaced the item meanwhile has its own handling.
            guard let self, !Task.isCancelled, item.status == .unknown, item === self.player.currentItem
            else { return }
            playerLog.error("❌ AVPlayerItem not ready after \(PlaybackTuning.itemStatusTimeout) — reloading")
            self.reloadAfterPrimaryFailure(error: AVPlayerItem.statusTimeoutError)
        }

        // Commands are removed in suspend()/stop().
        setupRemoteCommandCenter()
        // Re-activate the audio session. stop() calls setActive(false) to release
        // the session to other apps; without this call on the next load() the player
        // starts silently because AVFoundation cannot acquire the inactive session.
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            playerLog.notice("[loadAsync] AVAudioSession activated before playback")
        } catch {
            playerLog.error("[loadAsync] AVAudioSession setActive(true) failed: \(error.localizedDescription)")
        }
        // Audio-only swap, stall watch, rate and Phase 2: the same for every route.
        await didStartPlayback(item, video: video, info: info, route: route)
    }

    /// Selects the menu entry of the preferred quality, if it is not Auto.
    private func selectPreferredFormat() {
        guard settings.preferredQuality != .auto, let maxHeight = settings.preferredQuality.maxHeight else {
            playerLog.notice("Initial quality Auto — unconstrained (no resolution/bitrate cap)")
            return
        }
        selectedFormat = availableFormats.first { $0.height <= maxHeight }
        playerLog.notice("Initial quality \(maxHeight)p — using master URL with ABR hints")
    }

    /// The regular item's first frame is ready: records the time to it, applies duration,
    /// saved position and audio tracks, and schedules the ramp to the preferred quality.
    private func regularItemBecameReady(_ item: AVPlayerItem, route: PlaybackRoute, rampsQuality: Bool) {
        let elapsedMs = recordTimeToPlay(streamType: route.description, error: item.error)
        playerLog.notice(
            "✅ AVPlayerItem readyToPlay — video=\(currentVideo?.id ?? "nil") rate=\(player.rate) timeControlStatus=\(player.timeControlStatus.rawValue) isAudioOnlyMode=\(isAudioOnlyMode)"
        )
        playerLog.notice(
            "[benchmark] readyToPlay in \(elapsedMs) ms since load() — videoId=\(currentVideo?.id ?? "nil") title=\(currentVideo?.title ?? "nil")"
        )
        // Dismisses the spinner now that the first frame is ready, not after player.rate is
        // set, which dismissed it before buffering completed on slow networks (#53).
        itemBecameReady(item)
        guard rampsQuality else { return }
        let targetMaxH = settings.preferredQuality.maxHeight
        Task { [weak self, weak item] in
            try? await Task.sleep(for: PlaybackTuning.fastStartRampDelay)
            // A video loaded meanwhile has its own item and its own timings.
            guard let self, !Task.isCancelled, let item, item === self.player.currentItem else { return }
            self.rampToPreferredQuality(item, maxHeight: targetMaxH)
        }
    }

    /// Lifts the 360p fast-start cap to `maxHeight` (nil: Auto, unconstrained) and gives the
    /// forward buffer back to the system, so scrubbing has lookahead. A hint update, not an
    /// item replacement.
    private func rampToPreferredQuality(_ item: AVPlayerItem, maxHeight: Int?) {
        session.timeToHighQualityMs = Int(Date().timeIntervalSince(session.videoLoadStartedAt) * 1000)
        item.preferredForwardBufferDuration = 0
        if let maxHeight {
            item.preferredMaximumResolution = CGSize(width: CGFloat(maxHeight) * 4, height: CGFloat(maxHeight))
            item.preferredPeakBitRate = peakBitRate(for: maxHeight)
            playerLog.notice("[fast-start] ABR ramp → \(maxHeight)p + buffer unconstrained")
        } else {
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = 0
            playerLog.notice("[fast-start] ABR ramp → Auto (unconstrained) + buffer unconstrained")
        }
    }

    /// The regular path's item failed or never became ready: reload the video with fresh
    /// URLs where it stopped.
    private func reloadAfterPrimaryFailure(error: Error?) {
        guard let video = currentVideo else {
            self.error = error
            return
        }
        session.exhaustiveRetryTask?.cancel()
        session.exhaustiveRetryTask = loadBoundTask { await self.reloadInPlace(video: video, originalError: error) }
    }
}
