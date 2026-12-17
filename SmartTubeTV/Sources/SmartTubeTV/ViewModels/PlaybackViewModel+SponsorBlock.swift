import AVFoundation
import SmartTubeCore
import os

// MARK: - SponsorBlock (thin wrapper — logic lives in SponsorBlockSkipManager)

extension PlaybackViewModel {

    @discardableResult
    public func checkSponsorSkip(at time: TimeInterval) -> Bool {
        sponsorBlockManager.checkSponsorSkip(at: time)
    }

    public func skipToastSegment() {
        sponsorBlockManager.skipToastSegment()
    }

    /// Whether SponsorBlock segments apply to `video`: the setting is on and its channel is
    /// not excluded.
    func sponsorBlockApplies(to video: Video) -> Bool {
        let channelIsExcluded = video.channelId.map { settings.sponsorBlockExcludedChannels.keys.contains($0) } ?? false
        return settings.sponsorBlockEnabled && !channelIsExcluded
    }

    /// `segments` without those shorter than the minimum duration setting.
    func withoutShortSegments(_ segments: [SponsorSegment]) -> [SponsorSegment] {
        let minimum = settings.sponsorBlockMinSegmentDuration
        return minimum > 0 ? segments.filter { ($0.end - $0.start) >= minimum } : segments
    }
}
