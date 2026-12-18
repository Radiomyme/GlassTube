import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeKit

@Suite("Like counts")
struct VoteCountsTests {

    // MARK: Compact formatting

    @Test(
        arguments: [
            (0, "0"), (340, "340"), (999, "999"), (1_000, "1K"), (1_234, "1.2K"), (1_299, "1.2K"),
            (12_345, "12K"), (999_999, "999K"), (1_000_000, "1M"), (1_234_567, "1.2M"),
            (12_345_678, "12M"), (3_400_000_000, "3.4B"), (-5, "0"),
        ])
    func compactCount(count: Int, expected: String) {
        #expect(CompactCount.format(count) == expected)
    }

    // MARK: The user's own vote

    @Test func ownVoteAdjustsTheLikes() {
        let counts = VideoVoteCounts(likes: 10)
        #expect(counts.adjusted(from: .none, to: .like) == VideoVoteCounts(likes: 11))
        #expect(counts.adjusted(from: .like, to: .dislike) == VideoVoteCounts(likes: 9))
        #expect(counts.adjusted(from: .none, to: .dislike) == counts)
        #expect(counts.adjusted(from: .like, to: .like) == counts)
        #expect(VideoVoteCounts(likes: 0).adjusted(from: .like, to: .none) == VideoVoteCounts(likes: 0))
    }

    // MARK: Player

    @MainActor
    @Test func playerShowsTheUsersLikeAtOnce() {
        let vm = PlaybackViewModel()
        vm.likeDislike.setLikeStatus(.none)
        vm.likeDislike.beginCounts(youTubeLikes: 42)
        #expect(vm.voteCounts == VideoVoteCounts(likes: 42))
        vm.likeDislike.setLikeStatus(.like)
        #expect(vm.voteCounts?.likes == 43)
    }

    @MainActor
    @Test func unknownCountsShowNothing() {
        let vm = PlaybackViewModel()
        vm.likeDislike.beginCounts(youTubeLikes: nil)
        #expect(vm.voteCounts == nil)
    }

    // MARK: Failed votes

    @MainActor
    @Test func failedVoteRollsBack() async {
        let api = FakePlaybackAPI()
        await api.failVotes()
        let votes = LikeDislikeController(
            api: api, feedback: PlaybackFixtures.scratchFeedbackStore(), logError: { _ in })
        await votes.like(video: PlaybackFixtures.video("A"), signedIn: true)?.value
        #expect(votes.likeStatus == .none)
    }

    @MainActor
    @Test func failedVoteLeavesTheNextVideoAlone() async {
        let api = FakePlaybackAPI()
        await api.failVotes()
        let votes = LikeDislikeController(
            api: api, feedback: PlaybackFixtures.scratchFeedbackStore(), logError: { _ in })
        let request = votes.like(video: PlaybackFixtures.video("A"), signedIn: true)
        votes.setLikeStatus(.dislike)  // the next video's own state arrives
        await request?.value
        #expect(votes.likeStatus == .dislike)
    }

    @MainActor
    @Test func failedSignedInVoteIsNotKeptOnTheDevice() async {
        let api = FakePlaybackAPI()
        await api.failVotes()
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let votes = LikeDislikeController(api: api, feedback: feedback, logError: { _ in })
        await votes.dislike(video: PlaybackFixtures.video("A"), signedIn: true)?.value
        #expect(votes.likeStatus == .none)
        #expect(feedback.entries.isEmpty)
        #expect(await api.voteRequests == ["dislike A"])
    }

    // MARK: Signed in

    @MainActor
    @Test func signedInVoteIsSentAndKeptOnTheDevice() async {
        let api = FakePlaybackAPI()
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let votes = LikeDislikeController(api: api, feedback: feedback, logError: { _ in })
        let video = PlaybackFixtures.video("A")
        await votes.like(video: video, signedIn: true)?.value
        #expect(votes.likeStatus == .like)
        #expect(feedback.vote(for: "A") == .like)
        await votes.like(video: video, signedIn: true)?.value
        #expect(votes.likeStatus == .none)
        #expect(feedback.vote(for: "A") == nil)
        #expect(await api.voteRequests == ["like A", "removeLike A"])
    }

    @MainActor
    @Test func onlyTheNewestVoteIsKeptWhenRepliesCrossOver() async {
        let api = FakePlaybackAPI()
        await api.hold("like A")
        await api.hold("removeLike A")
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let votes = LikeDislikeController(api: api, feedback: feedback, logError: { _ in })
        let video = PlaybackFixtures.video("A")
        let likeRequest = votes.like(video: video, signedIn: true)
        let removeRequest = votes.like(video: video, signedIn: true)  // a second tap takes it back
        await api.requestArrived("like A")
        await api.requestArrived("removeLike A")
        // The second tap's reply comes first.
        await api.release("removeLike A")
        await removeRequest?.value
        await api.release("like A")
        await likeRequest?.value
        #expect(votes.likeStatus == .none)
        #expect(feedback.entries["A"] == nil)
    }

    @MainActor
    @Test func aVoteKeptSignedOutWinsOverAnOlderReply() async {
        let api = FakePlaybackAPI()
        await api.hold("like A")
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let votes = LikeDislikeController(api: api, feedback: feedback, logError: { _ in })
        let video = PlaybackFixtures.video("A")
        let likeRequest = votes.like(video: video, signedIn: true)
        await api.requestArrived("like A")
        votes.dislike(video: video, signedIn: false)  // signed out meanwhile
        await api.release("like A")
        await likeRequest?.value
        #expect(feedback.vote(for: "A") == .dislike)
    }

    @MainActor
    @Test func aFinishedVoteIsKeptAfterTheNextVideoStarts() async {
        let api = FakePlaybackAPI()
        await api.hold("like A")
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let votes = LikeDislikeController(api: api, feedback: feedback, logError: { _ in })
        let likeRequest = votes.like(video: PlaybackFixtures.video("A"), signedIn: true)
        await api.requestArrived("like A")
        votes.setLikeStatus(.none)  // the next video's own state arrives
        await api.release("like A")
        await likeRequest?.value
        #expect(feedback.vote(for: "A") == .like)
    }

    // MARK: Signed out

    @MainActor
    @Test func signedOutLikeStaysOnTheDevice() async {
        let api = FakePlaybackAPI()
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let votes = LikeDislikeController(api: api, feedback: feedback, logError: { _ in })
        votes.beginCounts(youTubeLikes: 42)
        let request = votes.like(video: PlaybackFixtures.video("A"), signedIn: false)
        #expect(request == nil)
        #expect(votes.likeStatus == .like)
        #expect(feedback.vote(for: "A") == .like)
        // The vote never reached YouTube: its count is shown as it is.
        #expect(votes.voteCounts == VideoVoteCounts(likes: 42))
        #expect(await api.voteRequests.isEmpty)
    }

    @MainActor
    @Test func signedOutToggleOffForgetsTheVote() async {
        let api = FakePlaybackAPI()
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let votes = LikeDislikeController(api: api, feedback: feedback, logError: { _ in })
        let video = PlaybackFixtures.video("A")
        votes.dislike(video: video, signedIn: false)
        #expect(feedback.vote(for: "A") == .dislike)
        votes.dislike(video: video, signedIn: false)
        #expect(votes.likeStatus == .none)
        #expect(feedback.entries["A"] == nil)
        #expect(await api.voteRequests.isEmpty)
    }

    @MainActor
    @Test func playerVotesSignedOutOnTheCurrentVideo() async {
        let api = FakePlaybackAPI()
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let player = PlaybackFixtures.player(api: api, feedback: feedback)
        player.currentVideo = PlaybackFixtures.video("A")
        player.like()
        #expect(player.likeStatus == .like)
        #expect(feedback.vote(for: "A") == .like)
        #expect(await api.voteRequests.isEmpty)
    }

    @MainActor
    @Test func signedOutWatchNextShowsTheVoteKeptOnTheDevice() {
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let video = PlaybackFixtures.video("A")
        feedback.setVote(.like, for: video)
        let player = PlaybackFixtures.player(api: FakePlaybackAPI(), feedback: feedback)
        player.apply(NextInfo(relatedVideos: [], likeStatus: .none, chapters: [], likeCount: 42), to: video)
        #expect(player.likeStatus == .like)
        // Seeded before the counts: YouTube's count is shown as it is.
        #expect(player.voteCounts == VideoVoteCounts(likes: 42))
    }

    @MainActor
    @Test func signedInWatchNextShowsTheAccountsVote() {
        let feedback = PlaybackFixtures.scratchFeedbackStore()
        let video = PlaybackFixtures.video("A")
        feedback.setVote(.like, for: video)
        let player = PlaybackFixtures.player(api: FakePlaybackAPI(), feedback: feedback)
        player.hasAuthToken = true
        player.apply(NextInfo(relatedVideos: [], likeStatus: .dislike, chapters: [], likeCount: 42), to: video)
        #expect(player.likeStatus == .dislike)
    }
}
