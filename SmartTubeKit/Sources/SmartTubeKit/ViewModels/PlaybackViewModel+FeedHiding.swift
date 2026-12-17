import Foundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Videos hidden from the feeds
//
// "Not Interested" and "Don't Recommend Channel" post `.hideVideoFromFeed` and
// `.hideChannelFromFeed`. Related, and with it Next and autoplay, drops what they name, as the
// feeds do: otherwise the video the user just turned down is the one that plays next.

extension PlaybackViewModel {
    /// Watches both notifications while this player lives (the tasks end with it).
    func observeFeedHiding() {
        feedHidingTasks = [
            Task { [weak self] in
                for await note in NotificationCenter.default.notifications(named: .hideVideoFromFeed) {
                    guard let self else { return }
                    guard let videoId = note.userInfo?["videoId"] as? String else { continue }
                    dropFromRelated { $0.id == videoId }
                }
            },
            Task { [weak self] in
                for await note in NotificationCenter.default.notifications(named: .hideChannelFromFeed) {
                    guard let self else { return }
                    guard let channelId = note.userInfo?["channelId"] as? String else { continue }
                    dropFromRelated { $0.channelId == channelId }
                }
            },
        ]
    }

    /// Related without the channels blocked in Settings, as Home leaves them out.
    func withoutBlockedChannels(_ videos: [Video]) -> [Video] {
        videos.excludingChannels(FeedFilter(settings, for: .home).blockedChannelIDs)
    }

    /// Removes the matching videos from Related. Next goes off when none is left (a queue video
    /// keeps the queue's), and an Up Next countdown to a removed video starts over on the next one.
    func dropFromRelated(where isHidden: (Video) -> Bool) {
        let before = relatedVideos.count
        relatedVideos.removeAll(where: isHidden)
        guard relatedVideos.count != before else { return }
        playerLog.notice("[feedHiding] dropped \(before - self.relatedVideos.count) related video(s)")
        if relatedVideos.isEmpty, currentVideo?.playlistId != CurrentQueueStore.playlistID {
            hasNext = false
            // Only while this player holds the commands: another one may be the active player.
            if !remoteCommandTargets.isEmpty { updateTrackCommandAvailability() }
        }
        if let countdown = upNext, isHidden(countdown.video) {
            cancelUpNext()
            handlePlaybackEnd()
        }
    }
}
