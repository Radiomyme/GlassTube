import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

/// The answer a load plays.
private struct LoadAnswer {
    let info: PlayerInfo
    /// iOS sent no stream URLs and this is VisionOS's answer instead: its HLS stream needs the
    /// VisionOS handling (codec filter, user agent), not the regular route.
    let isVisionOS: Bool
}

// MARK: - Load Video Lifecycle

extension PlaybackViewModel {

    /// Plays `video`. The video it replaces goes into the history Previous Video goes back
    /// through, unless `addingCurrentToHistory` is false (Previous Video itself).
    public func load(video: Video, addingCurrentToHistory: Bool = true) {
        playerLog.notice(
            "[load] load() called — id=\(video.id) currentVideo=\(self.currentVideo?.id ?? "nil") isLoading=\(self.isLoading) player.item=\(self.player.currentItem != nil)"
        )
        playerLog.notice("[benchmark] load started — videoId=\(video.id) title=\(video.title)")
        if currentVideo?.id == video.id, !isLoading {
            playerLog.notice("[load] re-opening same video \(video.id) — stop() may have deactivated AVAudioSession")
        } else if let prev = currentVideo, prev.id != video.id, !isLoading {
            playerLog.notice("[load] switching from \(prev.id) to \(video.id) after stop()")
        }
        // If the exact same video is already being loaded, ignore the duplicate call.
        // SwiftUI can trigger load() multiple times during a single navigation (e.g.
        // selectedVideo binding re-evaluated while a queue autoplay is in flight).
        // Each duplicate would spawn its own loadAsync and its own burst of log lines.
        if currentVideo?.id == video.id, isLoading {
            playerLog.notice("[load] already loading \(video.id) — ignoring duplicate call")
            return
        }
        playerLog.notice("[load] active video \(video.id) (\(video.title.prefix(120)))")
        isClosed = false
        // A pick (a related video, Previous) replaces the countdown to the recommendation.
        cancelUpNext()
        loadOriginalTitle(of: video.id)
        // Cancel the previous load's tasks so we never have two concurrent API fetches for
        // the same (or different) video running at the same time.
        session.cancelTasks()
        // The last item's ready, failed and duration handlers must not run for this video.
        itemObserverTask?.cancel()
        itemObserverTask = nil
        durationObserverTask?.cancel()
        durationObserverTask = nil

        if reopenParkedItem(for: video) { return }

        // The last load's VisionOS request ends with it.
        forgetVisionOSAnswer()
        session = PlaybackSession(generation: session.generation &+ 1)
        // Different video or parked item expired — clear parked state and tear down old item.
        if parkedVideoId != nil {
            player.replaceCurrentItem(with: nil)
            parkedVideoId = nil
        }
        recordReplacedVideo(nextVideoId: video.id)
        // #150: on-device history, kept alongside the account reporting (which YouTube
        // doesn't always credit for device-code sign-in).
        if settings.historyState == .enabled {
            LocalWatchHistoryStore.shared.record(video)
        }
        clearLastVideo()
        makeCurrent(video, addingCurrentToHistory: addingCurrentToHistory)

        // Show the loading spinner synchronously — set before the Task starts so the
        // first frame of PlayerView already has isLoading=true. Without this, there is a
        // one-frame gap (one run-loop cycle) where the PlayerView renders with isLoading=false,
        // making the spinner invisible until the Task runs and sets it inside loadAsync().
        isLoading = true
        session.loadTask = task(forLoad: session.generation) { await self.loadAsync(video: video) }

        // Prefetch now so the whole video duration is warm-up time.
        let queueIndex = video.playlistId == CurrentQueueStore.playlistID ? video.playlistIndex : nil
        Task { await CurrentQueueStore.shared.setPlayingIndex(queueIndex, videoId: video.id) }
        if let nextIndex = queueIndex.map({ $0 + 1 }) {
            prefetchQueueVideo(at: nextIndex)
            hasNext = true
        }
    }

    /// A parked, still-ready item for the same video plays on, which skips the whole load.
    /// Returns whether it did.
    private func reopenParkedItem(for video: Video) -> Bool {
        guard let parked = parkedVideoId, parked == video.id,
            let parkedItem = player.currentItem, parkedItem.status == .readyToPlay
        else { return false }
        playerLog.notice("[fix12] same-video re-open — reusing parked AVPlayerItem for \(video.id)")
        // The parked item plays on, so its session (route, answers) stays, under a new
        // generation: tasks still running for the last load must not write this one's state.
        session.generation &+= 1
        session.restartClock()
        parkedVideoId = nil
        currentVideo = video
        isLoading = false
        isPlaying = false
        videoEnded = false
        error = nil
        wasPlayingBeforeSuspend = false
        // Re-wire the observers stop() removed (end of playback among them) and the stall
        // observer on the still-alive item.
        setupRateObserver()
        setupPlaybackFailureObservers()
        observeStalls(of: parkedItem)
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            playerLog.error("[fix12] AVAudioSession setActive failed: \(error.localizedDescription)")
        }
        setupRemoteCommandCenter()
        player.rate = Float(effectivePlaybackSpeed)
        isPlaying = true
        return true
    }

    /// Reports the watchtime of the video being replaced and starts tracking the next one.
    /// This is the only opportunity when switching via load() directly (e.g. autoplay),
    /// since stop()/suspend() are not called in that path.
    private func recordReplacedVideo(nextVideoId: String) {
        if settings.historyState == .enabled, duration > 0 {
            let flush = tracker.transition(
                to: nextVideoId, cpn: InnerTubeAPI.generateCPN(),
                flushPosition: currentTime, flushDuration: duration)
            Task { await flush() }
        } else {
            tracker.transition(
                to: nextVideoId, cpn: InnerTubeAPI.generateCPN(),
                flushPosition: 0, flushDuration: 0)
        }
    }

    /// Stops and clears the last video's item and everything shown about it, so its frame,
    /// votes, chapters or related videos never show while the next one loads.
    private func clearLastVideo() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        videoEnded = false
        wasPlayingBeforeSuspend = false
        currentTime = 0
        duration = 0
        error = nil
        playerInfo = nil
        publishedAt = nil
        nextTitle = nil
        nextDescription = nil
        // The last video's vote and like count go now, not when this one's arrive.
        likeDislike.setLikeStatus(.none)
        likeDislike.beginCounts(youTubeLikes: nil)
        controlsVisible = false
        controlsTimer?.cancel()
        chapters = []
        // Next, shuffle and Related must not use the last video's list while this one loads,
        // nor after its load fails; a queue with a next item turns Next back on in load().
        relatedVideos = []
        hasNext = false
        sponsorBlockManager.reset()
        captionsManager.reset()
        audioManager.reset()
        endCards = []
    }

    /// Makes `video` the current one, with nothing left of the last video's stream.
    private func makeCurrent(_ video: Video, addingCurrentToHistory: Bool) {
        // A reload of the same video is no step back.
        if addingCurrentToHistory, let prev = currentVideo, prev.id != video.id {
            history.append(prev)
        }
        currentVideo = video
        // Lets checkWrongVideoOnFirstPlay() detect a stale task swapping currentVideo before readyToPlay.
        intendedVideoId = video.id
        intendedVideoTitle = video.title
        pendingWrongVideoCheck = true
        hasPrevious = !history.isEmpty
        qualityManager.reset()
        isQualityChangePending = false
        av1PlaylistLoader = nil
        webMRemuxServer?.stop()
        webMRemuxServer = nil
        AVAssetTrackCache.shared.clear()
    }

    // MARK: - The load

    /// The load itself. The order of the routes it tries is described on `PrimaryRoute`.
    func loadAsync(video: Video) async {
        // Re-establish rateObserver: suspend() invalidates it and load() may run without resume().
        setupRateObserver()
        setupPlaybackFailureObservers()
        // isLoading = false is set in the .readyToPlay observer so the spinner stays until the
        // first frame is ready (#53).
        isLoading = true
        playerLog.notice(
            "[loadAsync] start id=\(video.id) title=\(video.title) player.rate=\(self.player.rate) timeControlStatus=\(self.player.timeControlStatus.rawValue)"
        )
        startTVCodecInfoFetch(videoId: video.id)
        preSeedNowPlaying()

        do {
            // Fresh hits skip the network call entirely; partial hits fill only the missing
            // pieces in parallel.
            let cached = await preloadCache.consume(videoId: video.id)
            guard isCurrentLoad(video) else { return }
            adoptPrefetchedData(cached, for: video)
            // cached.trackingURLs is .some(nil) when the prefetch kept none; treat that as a miss.
            let authTrackingTask = await startTrackingURLs(
                videoId: video.id, cached: cached.trackingURLs.flatMap { $0 })

            let answer = try await loadAnswer(for: video, cached: cached, authTrackingTask: authTrackingTask)
            // Discard the result if the user navigated away while awaiting.
            guard let answer, isCurrentLoad(video) else {
                playerLog.notice("[loadAsync] superseded: discarding playerInfo for \(video.id)")
                return
            }
            adopt(answer)
            applyCachedSponsorSegments(cached, for: video)
            guard await prepareSavedPosition(of: video) else { return }
            if !answer.isVisionOS, let hlsURL = answer.info.hlsURL {
                narrowQualityMenuToHLSVariants(of: hlsURL, video: video, info: answer.info)
            }

            // Settings → video codec (VP9 / AV1): try before the primary route, which caps at 1080p H.264.
            if await tryTVPreferredCodecPlayback(video: video) { return }
            guard isCurrentLoad(video) else { return }
            let route = PrimaryRoute.choose(for: answer.info, isVisionOSAnswer: answer.isVisionOS)
            try await play(route, video: video, info: answer.info)
        } catch {
            handleLoadFailure(error, video: video)
        }
    }

    /// Seeds the Now Playing info before the ~10 s network phase so the title and channel show
    /// in Control Center at once. stop() calls setActive(false), which tears down the
    /// MediaRemote XPC connection; re-activating here (rather than at readyToPlay) closes the gap
    /// during which PlayerRemoteXPC reports err=-12860/-12785 and the widget is absent.
    private func preSeedNowPlaying() {
        setupRemoteCommandCenter()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            playerLog.notice("[loadAsync] AVAudioSession activated early (Now Playing pre-seed)")
        } catch {
            playerLog.error("[loadAsync] early setActive failed: \(error.localizedDescription)")
        }
        updateNowPlayingInfo()
    }

    /// Keeps what the preload cache held for Phase 2 and applies the DeArrow title at once.
    private func adoptPrefetchedData(_ cached: CachedVideoData, for video: Video) {
        // Phase 2 uses it whichever route ends up playing.
        session.prefetched = (video.id, cached)
        // The full cache verdict as a single line, so wrong-video and prefetch-race
        // scenarios are immediately visible in the device log.
        let cacheVerdict =
            "playerInfo=\(cached.playerInfo != nil) nextInfo=\(cached.nextInfo != nil) sponsor=\(cached.sponsorSegments != nil) endCards=\(cached.endCards != nil) tracking=\(cached.trackingURLs != nil) complete=\(cached.isComplete)"
        playerLog.notice(
            "\(cached.playerInfo != nil ? "PREFETCH_HIT" : "PREFETCH_MISS"): \(video.id) — \(cacheVerdict)")
        session.cacheStatusSummary = "pi:\(cached.playerInfo != nil ? "HIT" : "MISS")"
        // Applied before Phase 2 so the player screen shows the override at once.
        if settings.deArrowEnabled, let deArrow = cached.deArrowBranding {
            currentVideo?.deArrowTitle = deArrow.title
            currentVideo?.deArrowThumbnailTimestamp = deArrow.thumbnailTimestamp
        }
    }

    /// The load's answer: the preload cache's, an in-flight prefetch's, or a new iOS request
    /// (VisionOS's when iOS sends no stream URLs). After a network block, the TV sign-in's
    /// adaptive formats. nil when another load replaced this one meanwhile.
    private func loadAnswer(
        for video: Video, cached: CachedVideoData, authTrackingTask: Task<PlaybackTrackingURLs?, Never>?
    ) async throws -> LoadAnswer? {
        if let cachedInfo = cached.playerInfo {
            playerLog.notice(
                "PREFETCH_HIT: playerInfo for \(video.id) — skipping network (hls=\(cachedInfo.hlsURL != nil) dash=\(cachedInfo.dashURL != nil) formats=\(cachedInfo.formats.count))"
            )
            return LoadAnswer(info: cachedInfo, isVisionOS: false)
        }
        if let inFlight = await preloadCache.inFlightPlayerFetch(videoId: video.id),
            let coalescedInfo = await inFlight.value
        {
            playerLog.notice("PREFETCH_COALESCE: playerInfo for \(video.id) — joined in-flight prefetch task")
            return LoadAnswer(info: coalescedInfo, isVisionOS: false)
        }
        let answer: LoadAnswer
        do {
            if Self.forcesBotCheck { throw APIError.ipBlocked("simulated for testing") }
            let (info, isVisionOS) = try await api.fetchPlayerInfo(
                videoId: video.id, withoutURLs: { await self.visionOSInfo(videoId: video.id) })
            answer = LoadAnswer(info: info, isVisionOS: isVisionOS)
        } catch APIError.ipBlocked(let reason) {
            // An IP block: every extra /player call can extend it, so no retries.
            playerLog.error("⚠️ iOS client detected IP block — reason: \(reason)")
            // Feed prefetches would keep asking from the same blocked network,
            // and the parallel tracking request has not reached /player yet.
            authTrackingTask?.cancel()
            await preloadCache.pauseForNetworkBlock()
            // The TV sign-in still gets adaptive formats (see fetchPlayerInfoTVSamsungSignedIn);
            // that is the only way to play. Else report the block.
            let signedInInfo = await adaptivePlayerInfoWithTVSignIn(videoId: video.id)
            // `session` is the next video's once another load came meanwhile.
            guard isCurrentLoad(video) else { return nil }
            guard let signedInInfo else { throw APIError.ipBlocked(reason) }
            session.blockedWithoutHLS = true
            answer = LoadAnswer(info: signedInInfo, isVisionOS: false)
        }
        // A TV sign-in stream after a block needs this load's solved n; don't cache it for
        // prefetch. Nor a VisionOS one: a cached answer is played as an iOS one.
        if !session.blockedWithoutHLS, !answer.isVisionOS {
            await preloadCache.store(playerInfo: answer.info, for: video.id)
        }
        return answer
    }

    /// Shows what the answer offers: the quality menu and the captions.
    private func adopt(_ answer: LoadAnswer) {
        let info = answer.info
        playerInfo = info
        session.iOSAnswered = !answer.isVisionOS && !session.blockedWithoutHLS
        availableFormats = PlaybackQualityManager.deduplicatedVideoFormats(info.formats)
        playerLog.notice(
            "[loadAsync] availableFormats after initial dedup: raw=\(info.formats.count) deduped=\(availableFormats.count) maxH=\(availableFormats.map(\.height).max() ?? 0)"
        )
        availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks)
        selectedFormat = nil

        playerLog.notice(
            "playerInfo: formats=\(info.formats.count) hlsURL=\(info.hlsURL?.logDescription ?? "nil") dashURL=\(info.dashURL?.logDescription ?? "nil")"
        )
        for (i, fmt) in info.formats.enumerated() {
            playerLog.notice(
                "  format[\(i)] mimeType=\(fmt.mimeType) quality=\(fmt.label) url=\(fmt.url?.logDescription ?? "nil")"
            )
        }
        playerLog.notice("preferredStreamURL=\(info.preferredStreamURL?.logDescription ?? "nil")")
    }

    /// Applies the cached SponsorBlock segments at once, stale or not (zero network cost).
    /// Without them, Phase 2 fetches them while AVPlayer buffers, so the spinner never waits on
    /// SponsorBlock; stale ones are revalidated there too.
    private func applyCachedSponsorSegments(_ cached: CachedVideoData, for video: Video) {
        sponsorSegments = []
        let channelIsExcluded = video.channelId.map { settings.sponsorBlockExcludedChannels.keys.contains($0) } ?? false
        playerLog.notice(
            "[sponsorBlock] enabled=\(settings.sponsorBlockEnabled) channelExcluded=\(channelIsExcluded) categories=\(settings.activeSponsorCategories.count)"
        )
        guard settings.sponsorBlockEnabled, !channelIsExcluded else {
            playerLog.notice("[sponsorBlock] skipped (disabled or channel excluded)")
            return
        }
        guard let cachedSegments = cached.sponsorSegments else {
            playerLog.notice("[sponsorBlock] cache MISS — will fetch in phase2")
            return
        }
        let minDur = settings.sponsorBlockMinSegmentDuration
        let filtered = minDur > 0 ? cachedSegments.filter { ($0.end - $0.start) >= minDur } : cachedSegments
        sponsorSegments = filtered
        let sbCacheLabel = cached.staleFields.contains(.sponsorSegments) ? "STALE" : "HIT"
        playerLog.notice(
            "[sponsorBlock] cache \(sbCacheLabel): \(cachedSegments.count) raw -> \(filtered.count) applied")
    }

    /// Sets the saved position the first item seeks to, unless the video was finished on
    /// another device. Returns false when another load replaced this one meanwhile.
    private func prepareSavedPosition(of video: Video) async -> Bool {
        let savedState = await VideoStateStore.shared.state(for: video.id)
        guard isCurrentLoad(video) else { return false }
        if savedState != nil, video.isFinishedRemotely {
            // Finished on another device: the local position is stale, start from the top.
            await VideoStateStore.shared.clear(videoId: video.id)
            playerLog.notice("Not restoring position for \(video.id): finished on another device")
        } else if let pos = savedState?.position, pos > 5 {
            session.savedPositionToRestore = pos
            playerLog.notice("Restoring position \(Int(pos))s for \(video.id)")
        }
        return true
    }

    /// Narrows the quality menu to the heights the HLS master playlist offers, fetched in the
    /// background, off the critical path.
    private func narrowQualityMenuToHLSVariants(of hlsURL: URL, video: Video, info: PlayerInfo) {
        _ = loadBoundTask { [weak self] in
            let variantURLs = await self?.fetchHLSVariantURLs(url: hlsURL) ?? [:]
            // A later load, or another route (VP9 and AV1 reach above the HLS stream's
            // 1080p), may have moved on: these variants are not its quality menu.
            guard let self, !variantURLs.isEmpty, self.isCurrentLoad(video),
                self.route.map({ $0.stream == .regular(hls: true) }) ?? true
            else { return }
            self.hlsVariantURLs = variantURLs
            let beforeCount = self.availableFormats.count
            self.availableFormats = PlaybackQualityManager.hlsQualityOptions(
                playable: self.availableFormats, response: info.formats, variants: variantURLs)
            playerLog.notice(
                "HLS variants (bg): \(variantURLs.keys.sorted().reversed()) — filtered quality picker \(beforeCount) → \(self.availableFormats.count) options"
            )
            if let sel = self.selectedFormat, !variantURLs.keys.contains(sel.height) {
                self.selectedFormat = nil
            }
        }
    }

    /// Plays the answer `info` on `route`.
    private func play(_ route: PrimaryRoute, video: Video, info: PlayerInfo) async throws {
        switch route {
        case .regular(let streamURL):
            await startRegularStream(video: video, info: info, streamURL: streamURL)
        case .iOSAdaptiveComposition:
            // attemptComposition skips rqh=1 files at once; then, or if AVPlayer gets a 403, the
            // fallback clients follow.
            playerLog.notice("⚠️ adaptive-only iOS response — trying adaptive composition (c=IOS may be rqh=0)")
            let attempt = StreamAttempt(.iOS, .firstChoice)
            if await tryAllStreams(video: video, info: info, attempt: attempt, skipMuxed: true) { return }
            playerLog.notice("⚠️ iOS adaptive composition failed — retrying exhaustively")
            await exhaustiveRetry(video: video, originalError: nil)
        case .fallbackCascade(.visionOSAnswer):
            // H.264 setting, or nothing above 1080p: the cascade starts with VisionOS's H.264 stream.
            await exhaustiveRetry(video: video, originalError: nil)
        case .fallbackCascade(.noHLSStream):
            playerLog.notice(
                "⚠️ iOS response: no HLS — routing to exhaustiveRetry for adaptive quality before muxed fallback")
            await exhaustiveRetry(video: video, originalError: nil)
        case .noStream:
            playerLog.error("❌ No stream URL after successful parse (should not happen)")
            throw APIError.decodingError("No stream URL")
        }
    }

    /// Shows the load's error, or hands the video to the fallback clients when they may still
    /// play it (`FallbackCascade.startsAfterLoadError`).
    private func handleLoadFailure(_ error: any Error, video: Video) {
        // A load replaced or stopped meanwhile leaves the spinner and error to the next one.
        guard isCurrentLoad(video) else { return }
        isLoading = false
        // CancellationError is expected when stop() or a new load() cancels an in-flight
        // loadTask. Surfacing it would show a spurious error banner on the next video open.
        guard !(error is CancellationError) else { return }
        playerLog.error("❌ loadAsync error: \(String(describing: error))")
        guard FallbackCascade.startsAfterLoadError(error, signedIn: hasAuthToken) else {
            self.error = error
            return
        }
        playerLog.notice(
            "⚠️ \(error.localizedDescription) from primary client — routing to exhaustiveRetry for fallback clients")
        session.exhaustiveRetryTask?.cancel()
        session.exhaustiveRetryTask = loadBoundTask { [weak self] in
            await self?.exhaustiveRetry(video: video, originalError: error)
        }
    }

    // MARK: - Cleanup

    public func stop() {
        playerLog.notice(
            "[stop] stop() called — currentVideo=\(self.currentVideo?.id ?? "nil") currentTime=\(Int(self.currentTime))s isLoading=\(self.isLoading)"
        )
        if settings.historyState == .enabled, duration > 0 {
            let pos = self.currentTime
            let dur = self.duration
            Task {
                await self.tracker.checkpoint(position: pos, duration: dur)
                playerLog.notice("Saved position \(Int(pos))s for stop")
            }
        }
        player.pause()
        // Keep the parked item so a same-video re-open can reuse it; load() clears it for another video.
        parkedVideoId = currentVideo?.id
        isPlaying = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            playerLog.error("AVAudioSession deactivation failed: \(error.localizedDescription)")
        }
        // The load, its retries (a stale exhaustiveRetry must not call replaceCurrentItem after stop() returns),
        // the upgrade, Phase 2 and the prefetch.
        session.cancelTasks()
        cancelUpNext()
        // A quality switch under way: its new item's handlers would restart playback or a reload.
        qualityManager.cancel()
        isQualityChangePending = false
        // Reset isLoading immediately so a same-video re-open via play() does not hit
        // the early-return guard in load() before the cancelled task cleans up.
        isLoading = false
        AVAssetTrackCache.shared.clear()
        itemObserverTask?.cancel()
        itemObserverTask = nil
        endObserverTask?.cancel()
        endObserverTask = nil
        stallObserverTask?.cancel()
        stallObserverTask = nil
        durationObserverTask?.cancel()
        durationObserverTask = nil
        // Defense in depth: a live rateObserver could start a retry after stop(); it is re-established in loadAsync().
        rateObserver?.invalidate()
        rateObserver = nil
        stopPlaybackFailureObservers()
        clearNowPlayingInfo()
        removeOwnRemoteCommandTargets()
        if let obs = audioSessionObserver {
            NotificationCenter.default.removeObserver(obs)
            audioSessionObserver = nil
        }
    }
}
