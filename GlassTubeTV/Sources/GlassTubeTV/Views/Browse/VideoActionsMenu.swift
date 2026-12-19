import GlassTubeCore
import SwiftUI

// MARK: - VideoActionsMenu
//
// A video's long-press menu, the same on every card. The context decides which items show;
// results show in the shared alert and playlist picker (`TVCardPresenter`).

/// Where the menu is opened.
enum VideoMenuContext: Equatable {
    /// A video card. `playlistId`: the playlist it is listed in, for Remove and Move.
    case card(playlistId: String?)
    /// A Shorts card.
    case short
    /// Home's featured video.
    case featured
}

struct VideoActionsMenu: View {
    let video: Video
    let context: VideoMenuContext

    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.openChannel) private var openChannel
    @Environment(TVCardPresenter.self) private var presenter: TVCardPresenter?
    @Environment(LocalProfile.self) private var environmentProfile: LocalProfile?
    @Environment(\.videoMenuRemovesFromHistory) private var removesFromHistory

    private var profile: LocalProfile { environmentProfile ?? .shared }

    var body: some View {
        if let channelId = VideoChannelStore.shared.channelId(of: video) {
            if let openChannel {
                Button {
                    openChannel(channelId)
                } label: {
                    Label("Open Channel", systemImage: AppSymbol.personRectangle)
                }
            }
            subscribeButton(channelId)
        }
        if auth.isSignedIn {
            if playlistId == HomeFeedComposer.watchLaterPlaylistID {
                removeFromWatchLaterButton
            } else {
                Button(action: saveToWatchLater) {
                    Label("Save to Watch Later", systemImage: AppSymbol.watchLater)
                }
            }
            if case .card = context {
                Button {
                    showPlaylistPicker(.copy)
                } label: {
                    Label("Copy to Playlist", systemImage: AppSymbol.addToPlaylist)
                }
                if canMove {
                    Button {
                        showPlaylistPicker(.move)
                    } label: {
                        Label("Move to Playlist", systemImage: AppSymbol.moveToPlaylist)
                    }
                }
            }
        }
        Button {
            Task { await CurrentQueueStore.shared.append(video) }
        } label: {
            Label("Add to Queue", systemImage: AppSymbol.addToQueue)
        }
        if context != .featured {
            Button {
                Task { await CurrentQueueStore.shared.insertAfterPlaying(video) }
            } label: {
                Label("Play Next", systemImage: AppSymbol.playNext)
            }
        }
        // Signed out only: signed in, History merges in the account's history, which would bring
        // the video straight back.
        if removesFromHistory, !auth.isSignedIn,
            LocalWatchHistoryStore.shared.entries.contains(where: { $0.video.id == video.id })
        {
            Button(role: .destructive) {
                LocalWatchHistoryStore.shared.remove(videoId: video.id)
            } label: {
                Label("Remove from History", systemImage: AppSymbol.trash)
            }
        }
        // Signed out too: kept on this device, out of its suggestions.
        Button(role: .destructive) {
            notInterested()
        } label: {
            Label("Not Interested", systemImage: AppSymbol.notInterested)
        }
        if auth.isSignedIn, context == .short {
            Button(role: .destructive) {
                sendFeedback("DISLIKE")
            } label: {
                Label("Don't Like This Video", systemImage: AppSymbol.thumbsDown)
            }
        }
        if context != .featured {
            DontRecommendChannelButton(video: video)
        }
    }

    /// Whether Move to Playlist can take the video out of the playlist it is listed in: only
    /// with that entry's token, and never out of the Current Queue, which isn't a YouTube
    /// playlist.
    private var canMove: Bool {
        guard let playlistId, playlistId != CurrentQueueStore.playlistID else { return false }
        return video.setVideoId != nil
    }

    private var playlistId: String? {
        if case .card(let playlistId) = context { return playlistId }
        return nil
    }

    // MARK: - Subscribe

    /// Hidden until the subscriptions list says which, and for an @handle, which YouTube takes
    /// no subscription for.
    @ViewBuilder private func subscribeButton(_ channelId: String) -> some View {
        if auth.isSignedIn, channelId.hasPrefix("UC"),
            let subscribed = SubscriptionStateStore.shared.isSubscribed(to: channelId)
        {
            Button {
                setSubscribed(!subscribed, channelId: channelId)
            } label: {
                Label(
                    subscribed ? "Unsubscribe" : "Subscribe",
                    systemImage: subscribed ? AppSymbol.unsubscribe : AppSymbol.subscribe)
            }
        }
    }

    private func setSubscribed(_ subscribe: Bool, channelId: String) {
        Task {
            let succeeded = await SubscriptionStateStore.shared.setSubscribed(
                subscribe, channelId: channelId, channel: Channel(id: channelId, title: video.channelTitle), api: api)
            let title =
                switch (subscribe, succeeded) {
                case (true, true): String(localized: "Subscribed")
                case (true, false): String(localized: "Could Not Subscribe")
                case (false, true): String(localized: "Unsubscribed")
                case (false, false): String(localized: "Could Not Unsubscribe")
                }
            showAlert(title, video.channelTitle, isError: !succeeded)
        }
    }

    // MARK: - Watch Later

    private var removeFromWatchLaterButton: some View {
        Button(role: .destructive) {
            // Removal is keyed by setVideoId (the playlist-entry token), not the video ID
            // (#122). A video saved this session may be listed before YouTube indexed it,
            // without its own token; use the one returned when it was saved.
            let watchLater = WatchLaterMembershipStore.shared
            guard let setVideoId = watchLater.entryToken(for: video, listedInWatchLater: true) else {
                showAlert(
                    String(localized: "Could Not Remove"),
                    String(localized: "Missing playlist entry information for \"\(video.title)\"."), isError: true)
                return
            }
            Task {
                do {
                    try await watchLater.remove(video, entryToken: setVideoId, api: api)
                    showAlert(
                        String(localized: "Removed from Watch Later"),
                        String(
                            localized: "\"\(video.title)\" was removed from your Watch Later playlist."))
                } catch {
                    showAlert(String(localized: "Could Not Remove"), error.localizedDescription, isError: true)
                }
            }
        } label: {
            Label("Remove from Watch Later", systemImage: AppSymbol.watchLater)
        }
    }

    private func saveToWatchLater() {
        Task {
            do {
                try await WatchLaterMembershipStore.shared.save(video, api: api)
                showAlert(
                    String(localized: "Saved to Watch Later"),
                    String(
                        localized: "\"\(video.title)\" was added to your Watch Later playlist."))
            } catch {
                showAlert(String(localized: "Could Not Save"), error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Playlists

    private func showPlaylistPicker(_ mode: PlaylistPickerSheet.Mode) {
        let video = video
        let presenter = presenter
        presenter?.playlistPicker = TVCardPresenter.PlaylistPickerRequest(
            mode: mode, video: video, sourcePlaylistId: playlistId,
            onFinished: { result in
                switch result {
                case .success(let playlist):
                    presenter?.notify(
                        String(localized: "Added to Playlist"),
                        detail: String(localized: "\"\(video.title)\" was added to \"\(playlist.title)\"."))
                case .failure(let error):
                    presenter?.notify(
                        String(localized: "Could Not Update Playlist"), detail: error.localizedDescription,
                        isError: true)
                }
            })
    }

    // MARK: - Feedback

    /// Signed out, the device keeps the choice and the video leaves the open feeds at once.
    /// Signed in, YouTube is told first (`sendFeedback`), and the device keeps it once it was.
    private func notInterested() {
        guard auth.isSignedIn else {
            profile.feedback.markNotInterested(video)
            Self.hideFromFeeds(video)
            presenter?.notify(String(localized: "Removed from Your Feed"), detail: video.title)
            return
        }
        let feedback = profile.feedback
        sendFeedback("NOT_INTERESTED") { feedback.markNotInterested($0) }
    }

    /// Tells YouTube, then takes the video off the open feeds. When YouTube can't be told the
    /// video stays, and a notice says so: it would come back at the next load anyway.
    private func sendFeedback(_ iconType: String, onSent: (@MainActor (Video) -> Void)? = nil) {
        let video = video
        let presenter = presenter
        Task {
            do {
                try await api.sendFeedback(for: video, iconType: iconType)
                onSent?(video)
                Self.hideFromFeeds(video)
                presenter?.notify(String(localized: "Removed from Your Feed"), detail: video.title)
            } catch {
                presenter?.notify(
                    String(localized: "Couldn't Reach YouTube"), detail: error.localizedDescription, isError: true)
            }
        }
    }

    private static func hideFromFeeds(_ video: Video) {
        NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
    }

    /// A notice in the corner rather than an alert to dismiss.
    private func showAlert(_ title: String, _ message: String, isError: Bool = false) {
        presenter?.notify(title, detail: message, isError: isError)
    }
}

// MARK: - Remove from History

extension EnvironmentValues {
    /// The menus below offer Remove from History for videos of this device's history (Library's
    /// History). The cards build their menus themselves, so the screen sets it around them.
    @Entry var videoMenuRemovesFromHistory = false
}

// MARK: - Channel lookup

extension View {
    /// Looks up the channel of a focused card's video, if its feed doesn't name it, so the menu
    /// is complete by the time a long press opens it.
    func loadsChannelForMenu(of video: Video, isFocused: Bool) -> some View {
        modifier(MenuChannelLoader(video: video, isFocused: isFocused))
    }
}

private struct MenuChannelLoader: ViewModifier {
    let video: Video
    let isFocused: Bool

    /// Focus passing over a card asks for nothing; a long press takes longer than this.
    private static let focusDelay: Duration = .milliseconds(200)

    @Environment(\.innerTubeAPI) private var api

    func body(content: Content) -> some View {
        content.task(id: isFocused ? video.id : nil) {
            guard isFocused else { return }
            try? await Task.sleep(for: Self.focusDelay)
            guard !Task.isCancelled else { return }
            await VideoChannelStore.shared.loadChannelIfNeeded(of: video, api: api)
        }
    }
}
