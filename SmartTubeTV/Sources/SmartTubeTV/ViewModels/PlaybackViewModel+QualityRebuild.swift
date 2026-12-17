@preconcurrency import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Quality switch for DASH/MP4-only videos

extension PlaybackViewModel {
    /// Plays `videoURL` and `audioURL`, the files of another quality, composed into one item
    /// in place of the playing one. Like `attemptComposition`, but a mid-playback swap: leaves
    /// playerInfo and the quality menu alone, and starts no Phase 2. Any failure goes back to
    /// Auto and reloads with fresh stream URLs.
    func rebuildCompositionForQuality(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {
        guard let video = currentVideo else { return }
        let label = "quality/DASH"
        let videoItag = Self.itag(of: videoURL)
        // The iOS UA works for Android-signed URLs too; the Android UA caused HTTP 403.
        let headers = ["User-Agent": InnerTubeClients.iOS.userAgent]
        playerLog.notice(
            "[\(label)] rebuilding composition — videoItag=\(videoItag) audioItag=\(Self.itag(of: audioURL)) ua=iOS")
        let videoAsset = AVURLAsset(url: videoURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let audioAsset = AVURLAsset(url: audioURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])

        let composition: AVMutableComposition
        do {
            guard let tracks = await qualitySwitchTracks(videoAsset, audioAsset, videoItag: videoItag),
                let built = try await Self.composition(
                    of: tracks, duration: videoAsset.load(.duration), label: label)
            else {
                failQualityRebuild(video: video, error: nil)
                return
            }
            composition = built
        } catch {
            playerLog.error("❌ [\(label)] composition build error: \(error) — triggering 403 recovery retry")
            failQualityRebuild(video: video, error: error)
            return
        }
        playerLog.notice("✅ [\(label)] composition built — swapping item")
        // The track loads above may outlast this video's load.
        guard isCurrentLoad(video) else { return }
        session.lastAttemptedStreamURL = videoURL
        let item = AVPlayerItem(asset: composition)
        isQualityChangePending = true
        isSwappingItem = true
        player.replaceCurrentItem(with: item)
        isSwappingItem = false
        itemObserverTask?.cancel()

        for await status in item.statusStream(timeout: PlaybackTuning.itemStatusTimeout) {
            switch status {
            case .readyToPlay:
                guard isCurrentLoad(video) else { return }
                qualitySwitchBecameReady(item, video: video, seekTo: seekTo, label: label)
                return
            case .failed:
                playerLog.error(
                    "❌ [\(label)] AVPlayerItem failed: \(item.error.map { "\($0)" } ?? "nil") — triggering 403 recovery retry"
                )
                failQualityRebuild(video: video, error: item.error)
                return
            case .unknown:
                continue
            @unknown default:
                continue
            }
        }
        // Neither ready nor failed by the deadline: the switch failed.
        playerLog.error("❌ [\(label)] item not ready after \(PlaybackTuning.itemStatusTimeout) — 403 recovery")
        failQualityRebuild(video: video, error: AVPlayerItem.statusTimeoutError)
    }

    /// The tracks of the two files: from `AVAssetTrackCache` (the quality prefetch fills it),
    /// else loaded within `PlaybackTuning.qualitySwitchTrackLoadTimeout` and cached.
    private func qualitySwitchTracks(
        _ videoAsset: AVURLAsset, _ audioAsset: AVURLAsset, videoItag: String
    ) async -> LoadedTracks? {
        let cache = AVAssetTrackCache.shared
        if let video = cache.videoTracks(for: videoAsset.url), let audio = cache.audioTracks(for: audioAsset.url),
            !video.isEmpty, !audio.isEmpty
        {
            playerLog.notice("⚡ [quality/DASH] loadTracks cache hit (itag=\(videoItag)) — skipping CDN round-trip")
            return LoadedTracks(video: video, audio: audio)
        }
        let timeout = PlaybackTuning.qualitySwitchTrackLoadTimeout
        guard let tracks = await LoadedTracks.load(video: videoAsset, audio: audioAsset, timeout: timeout) else {
            playerLog.error("❌ [quality/DASH] loadTracks timed out after \(timeout) — triggering 403 recovery retry")
            return nil
        }
        cache.store(
            videoTracks: tracks.video, audioTracks: tracks.audio, videoURL: videoAsset.url, audioURL: audioAsset.url)
        return tracks
    }

    /// The new quality's first frame is ready: back to where playback was, with its audio
    /// tracks, playing if it played before.
    private func qualitySwitchBecameReady(_ item: AVPlayerItem, video: Video, seekTo: TimeInterval, label: String) {
        let size = item.presentationSize
        playerLog.notice("[benchmark] readyToPlay — \(label) — videoId=\(video.id) title=\(video.title)")
        playerLog.notice("✅ [\(label)] readyToPlay — presentationSize=\(Int(size.width))x\(Int(size.height))")
        isQualityChangePending = false
        // currentTime (frozen by the time observer during the swap) honours a seek the user
        // made during the rebuild; seekTo is where the switch started.
        let seekTarget = currentTime > 0 ? currentTime : seekTo
        playerLog.notice(
            "[\(label)] readyToPlay — seekTarget=\(seekTarget)s (currentTime=\(currentTime)s savedSeekTo=\(seekTo)s)")
        if seekTarget > 0 { seek(to: seekTarget) }
        loadAudioTracks(from: item)
        resumeAfterQualityChange()
    }

    /// A DASH quality switch failed: back to Auto in the menu, then fresh stream URLs and a
    /// reload where it stopped. Nothing when another video loaded meanwhile.
    private func failQualityRebuild(video: Video, error: Error?) {
        guard isCurrentLoad(video) else { return }
        selectedFormat = nil
        if statsForNerdsVisible { updateStatsSnapshot() }
        recoverFailedQualitySwitch(video: video, error: error)
    }
}
