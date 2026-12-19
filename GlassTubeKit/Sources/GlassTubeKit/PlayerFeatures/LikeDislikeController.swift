import Foundation
import GlassTubeCore

// MARK: - Like / Dislike
//
// Like/dislike for PlaybackViewModel. Signed in: an optimistic update, sent to YouTube, rolled
// back on failure. Signed out: the vote is kept on this device only (`LocalFeedbackStore`), with
// no request; it used to flip back after one round trip. The video and the sign-in state are
// supplied per call, so the controller needs no back-reference to its owning view model.

/// Toggles the like/dislike state for a video: via InnerTubeAPI signed in, with an optimistic
/// update that rolls back on failure; on this device only signed out.
@MainActor
@Observable
public final class LikeDislikeController {

    private(set) var likeStatus: LikeStatus = .none

    private let api: any InnerTubeAPIProtocol
    private let feedback: LocalFeedbackStore
    private let logError: (String) -> Void

    init(api: any InnerTubeAPIProtocol, feedback: LocalFeedbackStore, logError: @escaping (String) -> Void) {
        self.api = api
        self.feedback = feedback
        self.logError = logError
    }

    /// Counts every change of `likeStatus`, so a failed request rolls back only when nothing
    /// (another vote, the next video) has changed it since.
    private var changes = 0

    /// Seeds `likeStatus` from a previously-fetched `nextInfo` without making an API call.
    func setLikeStatus(_ status: LikeStatus) {
        likeStatus = status
        changes += 1
    }

    /// Signed out: the vote kept on this device for `videoId` (or none), before `beginCounts`
    /// takes it as the baseline of the counts.
    func seedLocalVote(videoId: String) {
        setLikeStatus(feedback.vote(for: videoId) ?? .none)
    }

    // MARK: Counts

    /// The counts as fetched, and the user's vote when they were.
    private var fetchedCounts: VideoVoteCounts?
    private var countsBaseline: LikeStatus = .none

    /// The like count to show, with the user's own vote since they were fetched
    /// added or taken away; `nil` when nothing is known.
    var voteCounts: VideoVoteCounts? {
        fetchedCounts?.adjusted(from: countsBaseline, to: likeStatus)
    }

    /// A new video: its YouTube like count (if any), with the vote `likeStatus` holds now.
    func beginCounts(youTubeLikes: Int?) {
        countsBaseline = likeStatus
        fetchedCounts = youTubeLikes.map { VideoVoteCounts(likes: $0) }
    }

    /// Signed in: optimistic update, rolled back on failure. Signed out: kept on this device.
    @discardableResult
    func like(video: Video?, signedIn: Bool) -> Task<Void, Never>? {
        vote(.like, on: video, signedIn: signedIn)
    }

    /// Signed in: optimistic update, rolled back on failure. Signed out: kept on this device.
    @discardableResult
    func dislike(video: Video?, signedIn: Bool) -> Task<Void, Never>? {
        vote(.dislike, on: video, signedIn: signedIn)
    }

    /// Numbers every vote; `latestVote` holds the newest one per video ID while its request is
    /// out. Two quick taps send two requests that can finish out of order: only the newest vote
    /// for a video may reach the device's store. (`changes` can't tell: the next video bumps it
    /// too, and a finished vote must still be kept then.)
    private var voteSerial = 0
    private var latestVote: [String: Int] = [:]

    /// Sets `status`, or clears it when it is already set.
    private func vote(_ status: LikeStatus, on video: Video?, signedIn: Bool) -> Task<Void, Never>? {
        guard let video else { return nil }
        let prev = likeStatus
        let new: LikeStatus = prev == status ? .none : status
        setLikeStatus(new)
        voteSerial += 1
        let serial = voteSerial
        guard signedIn else {
            // The vote never reaches YouTube, so its like count is shown as it is.
            countsBaseline = new
            latestVote[video.id] = nil
            feedback.setVote(new, for: video)
            return nil
        }
        let change = changes
        latestVote[video.id] = serial
        return Task {
            do {
                switch new {
                case .like: try await api.like(videoId: video.id)
                case .dislike: try await api.dislike(videoId: video.id)
                case .none: try await api.removeLike(videoId: video.id)
                }
                // Kept beside the account's vote, so the device's taste learns from it too;
                // a newer vote for this video (still out, or kept signed out) wins.
                guard latestVote[video.id] == serial else { return }
                latestVote[video.id] = nil
                feedback.setVote(new, for: video)
            } catch {
                if latestVote[video.id] == serial { latestVote[video.id] = nil }
                if self.changes == change { self.setLikeStatus(prev) }
                logError("\(status == .like ? "like" : "dislike") failed: \(String(describing: error))")
            }
        }
    }
}
