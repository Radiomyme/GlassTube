@preconcurrency import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")
/// One session for every `rqh=1` probe: a session per probe is never freed.
private let rqhProbeSession = URLSession(configuration: .ephemeral)

// MARK: - Stream attempts
//
// Plays one stream of a client's answer (`StreamAttempt`): an HLS playlist or file through
// `attemptURL`, separate video and audio files through `attemptComposition`, or an item a route
// prepared itself through `playPreparedItem`, which all of them end in. The cascade that orders
// them is in `PlaybackViewModel+Fallback.swift`.

extension PlaybackViewModel {

    // MARK: HLS playlist or file

    /// Plays `url`, an HLS master playlist or a file of `info`. Returns whether it started.
    func attemptURL(_ url: URL, for video: Video, info: PlayerInfo, attempt: StreamAttempt) async -> Bool {
        let label = attempt.description
        playerLog.notice("[\(label)]: \(url.logDescription)")

        let hlsPolicy = HLSPlaybackPolicy.resolve(
            source: attempt.source, isHLS: attempt.isHLS,
            allowsVP9: settings.tvVideoCodec != .h264 && HLSPlaybackPolicy.vp9DecoderAvailable,
            allowsHDR: AVPlayer.eligibleForHDRPlayback
        )
        // The variant fetch comes before any write, so an attempt whose load was replaced
        // meanwhile leaves the next video's formats, user agent and quality cap alone.
        var fetchedVariants: (variants: [Int: URL], fromCache: Bool)?
        if let hlsURL = info.hlsURL, url == hlsURL {
            fetchedVariants = await hlsVariantURLs(for: hlsURL, videoId: video.id, attempt: attempt, policy: hlsPolicy)
        }
        // A stale exhaustiveRetry (cancelled by load() or stop()) must not swap the
        // AVPlayerItem under a correctly-playing video. No await from here to the swap.
        guard isCurrentLoad(video) else {
            playerLog.notice(
                "⚠️ [\(label)] fix235: task cancelled or video changed (current=\(currentVideo?.id ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
            )
            return false
        }
        playerInfo = info
        // The muxed fallback always replaces the menu with the muxed-only formats, so stale
        // rqh=1-blocked adaptive formats never show when they can never play. So does the tvOS
        // VP9 stream: an earlier list's AV1 UHD entries would be dropped by its codec filter
        // below and hide the VP9 1440p/2160p entries.
        adoptMenuFormats(
            hlsPolicy.menuFormats(from: info.formats), inputCount: info.formats.count,
            evenIfPoorer: attempt.method == .muxed || hlsPolicy.keepsVP9, label: label)
        availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks)

        let streamURL: URL
        let isHLSStream: Bool
        if let hlsURL = info.hlsURL, let fetchedVariants {
            streamURL = configureHLSStream(
                multivariant: hlsURL, variants: fetchedVariants.variants, variantsFromCache: fetchedVariants.fromCache,
                policy: hlsPolicy, label: label)
            isHLSStream = true
        } else {
            playerLog.notice("[\(label)] non-HLS URL — no EXT-X-MEDIA, audio tracks will be unavailable")
            streamURL = url
            isHLSStream = false
        }
        session.lastAttemptedStreamURL = streamURL

        // HLS requests carry Origin and Referer (browser-style headers).
        var headers = ["User-Agent": hlsPolicy.userAgent]
        if attempt.isHLS {
            headers["Origin"] = "https://www.youtube.com"
            headers["Referer"] = "https://www.youtube.com/"
        }
        let options: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let item: AVPlayerItem
        if isHLSStream {
            // AVFoundation's native HLS sends our UA on manifest and segment requests.
            item = AVPlayerItem(asset: qualityManager.makeHLSAsset(url: streamURL, options: options))
            playerLog.notice("[\(label)] HLS via AVURLAsset (native stack) url=\(streamURL.lastPathComponent)")
            applyQualityHints(to: item, policy: hlsPolicy, label: label)
        } else {
            // Non-HLS (muxed / DASH): direct AVURLAsset with the client's user agent.
            item = AVPlayerItem(asset: AVURLAsset(url: streamURL, options: options))
        }
        return await playPreparedItem(item, for: video, info: info, route: PlaybackRoute(.attempt(attempt))) { _ in
            HLSManifestCache.shared.invalidate(for: video.id, source: attempt.manifestCacheSource)
        }
    }

    /// Adopts `newFormats` as the quality menu unless it is poorer than the one shown (fewer
    /// entries and no taller one): a later attempt never takes options away, unless
    /// `evenIfPoorer`.
    private func adoptMenuFormats(_ newFormats: [VideoFormat], inputCount: Int, evenIfPoorer: Bool, label: String) {
        let maxCurrentHeight = availableFormats.map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        if evenIfPoorer || newFormats.count > availableFormats.count || maxNewHeight > maxCurrentHeight
            || availableFormats.isEmpty
        {
            availableFormats = newFormats
        }
        playerLog.notice(
            "[\(label)] availableFormats after dedup: input=\(inputCount) output=\(newFormats.count) kept=\(availableFormats.count) maxH=\(availableFormats.map(\.height).max() ?? 0)"
        )
    }

    /// Narrows the quality menu to the HLS variants and configures the quality manager for
    /// them. Returns the URL to play: the master playlist, or the chosen variant where the
    /// master would stall.
    private func configureHLSStream(
        multivariant: URL, variants allVariants: [Int: URL], variantsFromCache: Bool, policy: HLSPlaybackPolicy,
        label: String
    ) -> URL {
        var streamURL = multivariant
        let variants = policy.maximumHeight.map { cap in allVariants.filter { $0.key <= cap } } ?? allVariants
        playerLog.notice(
            "[\(label)] HLS: hlsURL=yes variantCount=\(variants.count) effectiveQuality=\(effectiveQuality)")
        if policy.allowedVideoCodecs != nil {
            availableFormats = availableFormats.filter { policy.allowsFormat(height: $0.height, mimeType: $0.mimeType) }
        }
        if variants.isEmpty {
            playerLog.notice("[\(label)] HLS manifest fetch returned 0 variants — using master as-is")
        } else {
            hlsVariantURLs = variants
            availableFormats = availableFormats.filter { variants.keys.contains($0.height) }
            // The per-video pick (when set) takes precedence over the persisted default: a
            // mid-playback 403 recovery must not silently revert the user's choice.
            let preferredMaxH = policy.cappedHeight(requested: effectiveQuality.maxHeight)
            let chosen =
                preferredMaxH.flatMap { h in variants.filter { $0.key <= h }.max(by: { $0.key < $1.key }) }
                ?? variants.max(by: { $0.key < $1.key })
            if let chosen {
                // Variant playlists play where the master stalls on manifest.googlevideo.com
                // (it needs session auth AVPlayer lacks); filtered or cached ones use the master.
                if policy.filtersMasterManifest || variantsFromCache {
                    playerLog.notice(
                        "[\(label)] HLS: using master filtered to \(policy.allowedVideoCodecs ?? []) with \(chosen.key)p cap and audio renditions"
                    )
                } else {
                    streamURL = chosen.value
                    playerLog.notice("[\(label)] HLS: selected variant \(chosen.key)p")
                }
            }
        }
        qualityManager.configureHLSPlayback(
            userAgent: policy.userAgent, maximumHeight: policy.maximumHeight,
            allowedVideoCodecs: policy.allowedVideoCodecs)
        qualityManager.setSelectedFormatForCurrentPreference()
        return streamURL
    }

    /// Caps the HLS item's ABR at the preferred quality, or clears every cap for Auto.
    private func applyQualityHints(to item: AVPlayerItem, policy: HLSPlaybackPolicy, label: String) {
        if let maxH = policy.cappedHeight(requested: effectiveQuality.maxHeight) {
            item.preferredMaximumResolution = CGSize(width: CGFloat(maxH) * 4, height: CGFloat(maxH))
            item.preferredPeakBitRate = peakBitRate(for: maxH)
            playerLog.notice(
                "[\(label)] HLS ABR hints: maxH=\(maxH)p peakBitRate=\(peakBitRate(for: maxH) / 1_000_000)Mbps (master URL preserved)"
            )
        } else {
            // Auto: remove all constraints so AVPlayer picks the best available variant.
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = 0
            playerLog.notice("[\(label)] HLS ABR hints cleared (Auto quality, unconstrained)")
        }
    }

    // MARK: Separate video and audio files

    /// Plays `videoURL` and `audioURL`, adaptive files of `info`, composed into one item.
    /// Returns whether it started.
    func attemptComposition(
        videoURL: URL, audioURL: URL,
        for video: Video, info: PlayerInfo, attempt: StreamAttempt
    ) async -> Bool {
        let label = "\(attempt.description)/adaptive"
        // The files are signed for the client that answered: fetch them with its user agent.
        let profile = attempt.profile
        let videoRqh = videoURL.absoluteString.contains("rqh=1") || videoURL.absoluteString.contains("/rqh/1")
        // Skip every rqh=1 stream except an exempt client's, which is probed first.
        if videoRqh {
            guard profile.exemptFromRqh else {
                playerLog.notice("[\(label)] skipping rqh=1 (client=\(profile.name)) — not exempt")
                return false
            }
        }
        playerLog.notice(
            "[\(label)] videoItag=\(Self.itag(of: videoURL)) client=\(profile.name) audioItag=\(Self.itag(of: audioURL))"
        )
        if videoRqh, await !Self.rqhFileIsReadable(videoURL, userAgent: profile.userAgent, label: label) {
            return false
        }

        let headers = ["User-Agent": profile.userAgent]
        let videoAsset = AVURLAsset(url: videoURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let audioAsset = AVURLAsset(url: audioURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        // Exempt clients get a shorter timeout: their probe passes but loadTracks stalls; their
        // fast files load in ~0.4 s.
        let timeout =
            profile.exemptFromRqh
            ? PlaybackTuning.rqhExemptTrackLoadTimeout : PlaybackTuning.compositionTrackLoadTimeout
        let composition: AVMutableComposition
        do {
            guard let built = try await Self.composition(of: videoAsset, audioAsset, timeout: timeout, label: label)
            else { return false }
            composition = built
        } catch {
            let nsErr = error as NSError
            playerLog.error(
                "❌ [\(label)] setup failed: domain=\(nsErr.domain) code=\(nsErr.code) httpStatus=\(Self.httpStatus(of: nsErr))"
            )
            return false
        }
        playerLog.notice("✅ [\(label)] composition built — testing playback for \(video.id)")
        // Written only now: the probe and track loads above may outlast this video's load.
        guard isCurrentLoad(video) else { return false }
        playerInfo = info
        adoptMenuFormats(
            PlaybackQualityManager.deduplicatedVideoFormats(info.formats), inputCount: info.formats.count,
            evenIfPoorer: false, label: label)
        availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks)
        session.lastAttemptedStreamURL = videoURL
        return await playPreparedItem(
            AVPlayerItem(asset: composition), for: video, info: info, route: PlaybackRoute(.attempt(attempt)))
    }

    /// Reads the first 128 KB of an `rqh=1` file, which covers the moov atom. The CDN serves
    /// such small ranges (206) for files it lets through but stalls larger reads, so a refusal
    /// or a stall predicts a loadTracks failure.
    private static func rqhFileIsReadable(_ url: URL, userAgent: String, label: String) async -> Bool {
        var probe = URLRequest(url: url)
        probe.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        probe.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        probe.timeoutInterval = PlaybackTuning.rqhProbeTimeout / .seconds(1)
        guard let (_, response) = try? await rqhProbeSession.data(for: probe),
            let http = response as? HTTPURLResponse
        else {
            playerLog.notice(
                "⚠️ [\(label)] rqh=1 probe: timeout after \(PlaybackTuning.rqhProbeTimeout) (128KB stall) — CDN enforcing SABR, skipping composition"
            )
            return false
        }
        if http.statusCode == 403 || http.statusCode == 401 {
            playerLog.notice(
                "❌ [\(label)] rqh=1 probe: HTTP \(http.statusCode) — CDN enforcing rqh, skipping composition")
            return false
        }
        playerLog.notice(
            "[\(label)] rqh=1 probe: HTTP \(http.statusCode) 128KB delivered — moov atom accessible, proceeding")
        return true
    }

    /// One item over the video track of `videoAsset` and the audio track of `audioAsset`, nil
    /// when their tracks don't load within `timeout`. loadTracks can stall indefinitely when
    /// rqh=1 CDN URLs don't fail fast; `LoadedTracks` runs it off the main actor, whose
    /// scheduling pressure made a task group unreliable.
    private static func composition(
        of videoAsset: AVURLAsset, _ audioAsset: AVURLAsset, timeout: Duration, label: String
    ) async throws -> AVMutableComposition? {
        guard let tracks = await LoadedTracks.load(video: videoAsset, audio: audioAsset, timeout: timeout) else {
            playerLog.error("❌ [\(label)] loadTracks timed out after \(timeout.components.seconds)s or failed")
            return nil
        }
        return try await composition(of: tracks, duration: videoAsset.load(.duration), label: label)
    }

    /// One item over the first video and audio track of `tracks`, `duration` long. nil, logged,
    /// when either track is missing.
    static func composition(
        of tracks: LoadedTracks, duration: CMTime, label: String
    ) throws
        -> AVMutableComposition?
    {
        guard let videoTrack = tracks.video.first, let audioTrack = tracks.audio.first else {
            playerLog.error("❌ [\(label)] no tracks in remote assets")
            return nil
        }
        let timeRange = CMTimeRange(start: .zero, duration: duration)
        let composition = AVMutableComposition()
        guard
            let compositionVideo = composition.addMutableTrack(
                withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
            let compositionAudio = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            playerLog.error("❌ [\(label)] could not add composition tracks")
            return nil
        }
        try compositionVideo.insertTimeRange(timeRange, of: videoTrack, at: .zero)
        try compositionAudio.insertTimeRange(timeRange, of: audioTrack, at: .zero)
        return composition
    }

    // MARK: Playing an item

    /// Swaps `item` into the player and waits for it: on `.readyToPlay` runs the shared
    /// bookkeeping (duration, seek restore, audio tracks, loading state, Phase 2) and returns
    /// true, unless another video loaded meanwhile; on `.failed` calls `onFailure` and returns
    /// false, as after `PlaybackTuning.itemStatusTimeout` without either.
    func playPreparedItem(
        _ item: AVPlayerItem, for video: Video, info: PlayerInfo, route: PlaybackRoute,
        onFailure: (AVPlayerItem) -> Void = { _ in }
    ) async -> Bool {
        let label = route.logLabel
        applyFastStart(to: item)
        // Guard cancellation and video identity before touching the player.
        guard isCurrentLoad(video) else {
            playerLog.notice(
                "⚠️ [\(label)] fix235: task cancelled or video changed (current=\(currentVideo?.id ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
            )
            return false
        }
        player.replaceCurrentItem(with: item)
        itemObserverTask?.cancel()

        for await status in item.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
            switch status {
            case .readyToPlay:
                guard isCurrentLoad(video) else { return false }
                playerLog.notice("[benchmark] readyToPlay — \(label) — videoId=\(video.id) title=\(video.title)")
                playerLog.notice("✅ [\(label)] readyToPlay")
                itemBecameReady(item)
                recordTimeToPlay(streamType: label)
                await didStartPlayback(item, video: video, info: info, route: route)
                // In audio-only mode the start awaits the audio stream: another video may have
                // loaded meanwhile, and the caller must then leave its state alone.
                guard isCurrentLoad(video) else { return false }
                startQualityPrefetch(video: video, info: info)
                return true
            case .failed:
                let nsErr = item.error as? NSError
                let failingURL = (nsErr?.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.logDescription ?? "nil"
                playerLog.error(
                    "❌ [\(label)] AVPlayerItem failed: \(item.error?.logDescription ?? "nil") httpStatus=\(nsErr.map { Self.httpStatus(of: $0) } ?? -1) failingURL=\(failingURL)"
                )
                onFailure(item)
                return false
            case .unknown:
                continue
            @unknown default:
                continue
            }
        }
        return false
    }

    /// A short startup buffer (0.5 s) so the first frame comes fast, back to the system
    /// default after `PlaybackTuning.startupBufferResetDelay` so scrubbing has lookahead; and
    /// the highest-quality pitch-preserving time-stretch at non-1× speeds.
    func applyFastStart(to item: AVPlayerItem) {
        item.audioTimePitchAlgorithm = .spectral
        item.preferredForwardBufferDuration = 0.5
        Task { [weak item] in
            try? await Task.sleep(for: PlaybackTuning.startupBufferResetDelay)
            item?.preferredForwardBufferDuration = 0
        }
    }

    /// Records the time from `load()` to the first frame, logged as slow past
    /// `PlaybackTuning.slowLoadThreshold`. Returns it in milliseconds.
    @discardableResult
    func recordTimeToPlay(streamType: String, error: (any Error)? = nil) -> Int {
        let elapsedMs = Int(Date().timeIntervalSince(session.videoLoadStartedAt) * 1000)
        session.timeToPlayMs = elapsedMs
        if elapsedMs > Int(PlaybackTuning.slowLoadThreshold / .milliseconds(1)) {
            AppLogger.logSlowVideoLoad(
                videoId: currentVideo?.id ?? "unknown", elapsedMs: elapsedMs, streamType: streamType,
                hasError: error != nil, errorDescription: error?.localizedDescription)
        }
        return elapsedMs
    }

    // MARK: Helpers

    /// The `itag` query parameter of a googlevideo URL, for the log.
    static func itag(of url: URL) -> String {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "itag" }?.value ?? "?"
    }

    /// The HTTP status behind an AVFoundation error: CoreMedia's -12660 wraps a 403.
    private static func httpStatus(of error: NSError) -> Int {
        (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == -12660 ? 403 : error.code
    }
}
