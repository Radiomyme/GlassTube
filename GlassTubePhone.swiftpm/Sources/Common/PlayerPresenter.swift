import GlassTubeKit
import SwiftUI

/// Opens the player, or the Shorts player, over the tabs, from any screen. One per window; one
/// video plays at a time: a player opening in one iPad window closes the others' (two would
/// play over each other and fight for the Lock Screen's controls).
@MainActor
@Observable
final class PlayerPresenter {
    /// Every window's presenter.
    private static let all = NSHashTable<PlayerPresenter>.weakObjects()

    /// The video the player is open on; nil when it's closed.
    var video: Video?
    /// The Shorts the Shorts player is open on.
    var shorts: ShortsPresentation?
    /// Set by the root: closes the players and pushes a page in the current tab.
    @ObservationIgnored var leaveForRoute: (PhoneRoute) -> Void = { _ in }
    /// The player closed while its video played on in Picture in Picture: kept until the
    /// window closes or brings the player back.
    @ObservationIgnored private var pictureInPicture: PhonePlayerSession?
    /// The kept session the next player opens with instead of a new one.
    @ObservationIgnored private var resuming: PhonePlayerSession?
    /// Another window's player took over: this one's video doesn't go on in Picture in Picture.
    @ObservationIgnored private var closedForAnotherWindow = false

    init() {
        Self.all.add(self)
    }

    func play(_ video: Video) {
        closeOtherWindowsPlayers()
        // Another video ends the one in Picture in Picture; the same one brings its player back.
        if let kept = pictureInPicture {
            pictureInPicture = nil
            if kept.vm.currentVideo?.id == video.id {
                // Back on screen: the window's callbacks no longer apply until it is kept again.
                kept.restoreUserInterface = nil
                kept.pictureInPictureDidStop = nil
                resuming = kept
            } else {
                kept.end()
            }
        }
        self.video = video
    }

    /// The session a player opening now takes over (Picture in Picture brought back), once.
    func takeResumingSession() -> PhonePlayerSession? {
        defer { resuming = nil }
        return resuming
    }

    /// The player closed during Picture in Picture: the window keeps playing `session`, its
    /// restore button opens the player again, and closing it ends the session.
    func keepInPictureInPicture(_ session: PhonePlayerSession) {
        guard !closedForAnotherWindow else {
            session.end()
            return
        }
        pictureInPicture = session
        session.restoreUserInterface = { [weak self, weak session] in
            guard let self, let session else { return }
            guard pictureInPicture === session, let video = session.vm.currentVideo else {
                session.finishRestore(false)
                return
            }
            play(video)
        }
        session.pictureInPictureDidStop = { [weak self, weak session] in
            guard let self, let session, pictureInPicture === session else { return }
            pictureInPicture = nil
            session.end()
        }
    }

    /// Plays `video` with `queue` as the Current Queue, so Next and Previous follow the list.
    func play(_ video: Video, queue: [Video], at index: Int) {
        Task {
            let position = await CurrentQueueStore.shared.replaceAll(with: queue, around: index)
            play(await CurrentQueueStore.shared.videoAt(index: position) ?? video)
        }
    }

    /// A playlist card opens its playlist; any other card plays.
    func open(_ video: Video, navigate: NavigateAction) {
        if video.isPlaylistCard, let playlistId = video.playlistId {
            navigate(.playlist(id: playlistId, title: video.title))
        } else {
            play(video)
        }
    }

    /// The Shorts player on `videos`, starting at `video`. `fetchesMore`: the list goes on with
    /// the Shorts feed (Home's Shorts), not for a channel's own Shorts.
    func playShorts(_ videos: [Video], startingAt video: Video, fetchesMore: Bool = false) {
        closeOtherWindowsPlayers()
        // The Shorts take over: the video in Picture in Picture ends.
        pictureInPicture?.end()
        pictureInPicture = nil
        let index = videos.firstIndex { $0.id == video.id } ?? 0
        shorts = ShortsPresentation(videos: videos, startIndex: index, fetchesMore: fetchesMore)
    }

    /// The other windows' players close, and their videos in Picture in Picture end.
    private func closeOtherWindowsPlayers() {
        closedForAnotherWindow = false
        for other in Self.all.allObjects where other !== self {
            other.closeForAnotherWindow()
        }
    }

    private func closeForAnotherWindow() {
        guard video != nil || shorts != nil || pictureInPicture != nil else { return }
        closedForAnotherWindow = true
        pictureInPicture?.end()
        pictureInPicture = nil
        video = nil
        shorts = nil
    }

    /// Closes the players, then opens `route` in the tab under them.
    func leave(for route: PhoneRoute) {
        video = nil
        shorts = nil
        leaveForRoute(route)
    }
}

/// The Shorts to open the Shorts player on.
struct ShortsPresentation: Identifiable {
    let id = UUID()
    let videos: [Video]
    let startIndex: Int
    var fetchesMore = false
}
