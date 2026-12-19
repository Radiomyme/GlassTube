import GlassTubeKit
import SwiftUI

/// Where a video's menu is opened.
enum VideoMenuContext: Equatable {
    /// A video card. `playlistId`: the playlist it is listed in, for Remove and Move.
    /// `removesFromHistory`: Library › History, whose menu can take a video off this device's
    /// history.
    case card(playlistId: String? = nil, removesFromHistory: Bool = false)
    /// A Short.
    case short
}

extension View {
    /// The video's long-press menu, the same items as on Apple TV. A playlist card gets none,
    /// as on Apple TV: its items would act on the playlist's ID as a video's.
    @ViewBuilder func videoMenu(_ video: Video, context: VideoMenuContext = .card()) -> some View {
        if video.isPlaylistCard {
            self
        } else {
            contextMenu { VideoActionsMenu(video: video, context: context) }
        }
    }
}

/// A video's menu: channel, Watch Later, playlists, queue, history, and feedback. Results show as
/// notices (`NoticeCenter`). Not Interested works signed out too: it is kept on this device.
struct VideoActionsMenu: View {
    let video: Video
    let context: VideoMenuContext
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(NoticeCenter.self) private var notices
    @Environment(LocalProfile.self) private var profile
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.navigate) private var navigate

    private var channelId: String? { VideoChannelStore.shared.channelId(of: video) }

    var body: some View {
        Section {
            Button("Open Channel", systemImage: AppSymbol.personRectangle) {
                withChannel { navigate(.channel(id: $0)) }
            }
            if auth.isSignedIn, let channelId, channelId.hasPrefix("UC"),
                let subscribed = SubscriptionStateStore.shared.isSubscribed(to: channelId)
            {
                Button(
                    subscribed ? "Unsubscribe" : "Subscribe",
                    systemImage: subscribed ? AppSymbol.unsubscribe : AppSymbol.subscribe
                ) {
                    setSubscribed(!subscribed, channelId: channelId)
                }
            }
        }
        Section {
            if auth.isSignedIn {
                if playlistId == HomeFeedComposer.watchLaterPlaylistID {
                    Button("Remove from Watch Later", systemImage: AppSymbol.watchLater, role: .destructive) {
                        removeFromWatchLater()
                    }
                } else {
                    Button("Save to Watch Later", systemImage: AppSymbol.watchLater) { saveToWatchLater() }
                }
                if case .card = context {
                    Button("Copy to Playlist", systemImage: AppSymbol.addToPlaylist) { pickPlaylist(.copy) }
                    if canMove {
                        Button("Move to Playlist", systemImage: AppSymbol.moveToPlaylist) { pickPlaylist(.move) }
                    }
                }
            }
            Button("Play Next", systemImage: AppSymbol.playNext) {
                Task { await CurrentQueueStore.shared.insertAfterPlaying(video) }
            }
            Button("Add to Queue", systemImage: AppSymbol.addToQueue) {
                Task { await CurrentQueueStore.shared.append(video) }
            }
            if let url = URL(string: "https://youtu.be/\(video.id)") {
                ShareLink(item: url, subject: Text(video.title)) { Label("Share", systemImage: AppSymbol.share) }
            }
        }
        Section {
            if removesFromHistory {
                Button("Remove from History", systemImage: AppSymbol.trash, role: .destructive) {
                    profile.history.remove(videoId: video.id)
                }
            }
            Button("Not Interested", systemImage: AppSymbol.notInterested, role: .destructive) {
                notInterested()
            }
            if auth.isSignedIn {
                if context == .short {
                    Button("Don't Like This Video", systemImage: AppSymbol.thumbsDown, role: .destructive) {
                        sendFeedback("DISLIKE")
                    }
                }
            }
            Button("Don't Recommend Channel", systemImage: AppSymbol.blockChannel, role: .destructive) {
                withChannel(blockChannel)
            }
        }
    }

    private var playlistId: String? {
        if case .card(let playlistId, _) = context { return playlistId }
        return nil
    }

    /// In Library › History, signed out, for a video this device's history holds. Signed in,
    /// History also lists the account's history, which can't be changed from here: the reload
    /// after the removal would bring a video YouTube recorded straight back.
    private var removesFromHistory: Bool {
        guard !auth.isSignedIn, case .card(_, true) = context else { return false }
        return profile.history.entries.contains { $0.video.id == video.id }
    }

    /// Only with the playlist entry's token, and never out of the Current Queue, which isn't a
    /// YouTube playlist.
    private var canMove: Bool {
        guard let playlistId, playlistId != CurrentQueueStore.playlistID else { return false }
        return video.setVideoId != nil
    }

    /// Runs `action` with the video's channel, looked up first when its feed didn't name it.
    private func withChannel(_ action: @escaping @MainActor (String) -> Void) {
        if let channelId {
            action(channelId)
            return
        }
        let video = video
        let api = api
        let notices = notices
        Task {
            await VideoChannelStore.shared.loadChannelIfNeeded(of: video, api: api)
            if let channelId = VideoChannelStore.shared.channelId(of: video) {
                action(channelId)
            } else {
                notices.notify(String(localized: "Couldn't Reach YouTube"), detail: video.channelTitle, isError: true)
            }
        }
    }

    private func setSubscribed(_ subscribe: Bool, channelId: String) {
        let video = video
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
            notices.notify(title, detail: video.channelTitle, isError: !succeeded)
        }
    }

    private func saveToWatchLater() {
        let video = video
        Task {
            do {
                try await WatchLaterMembershipStore.shared.save(video, api: api)
                notices.notify(String(localized: "Saved to Watch Later"), detail: video.title)
            } catch {
                notices.notify(String(localized: "Could Not Save"), detail: error.localizedDescription, isError: true)
            }
        }
    }

    /// Keyed by the playlist entry's token, not the video ID; a video saved this session may be
    /// listed before YouTube gave it one, so the token from the save is used then.
    private func removeFromWatchLater() {
        let video = video
        let watchLater = WatchLaterMembershipStore.shared
        guard let token = watchLater.entryToken(for: video, listedInWatchLater: true) else {
            notices.notify(String(localized: "Could Not Remove"), detail: video.title, isError: true)
            return
        }
        Task {
            do {
                try await watchLater.remove(video, entryToken: token, api: api)
                notices.notify(String(localized: "Removed from Watch Later"), detail: video.title)
            } catch {
                notices.notify(String(localized: "Could Not Remove"), detail: error.localizedDescription, isError: true)
            }
        }
    }

    private func pickPlaylist(_ mode: PlaylistPickerSheet.Mode) {
        notices.playlistPicker = .init(mode: mode, video: video, sourcePlaylistId: playlistId)
    }

    /// Signed out, kept on this device: the video leaves the open feeds, and this device's
    /// suggestions leave it out from now on. Signed in, YouTube is told first, and the device
    /// keeps it too once YouTube took it.
    private func notInterested() {
        guard auth.isSignedIn else {
            profile.feedback.markNotInterested(video)
            NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
            notices.notify(String(localized: "Removed from Your Feed"), detail: video.title)
            return
        }
        let feedback = profile.feedback
        sendFeedback("NOT_INTERESTED") { feedback.markNotInterested($0) }
    }

    /// Tells YouTube, then takes the video off the open feeds; when YouTube can't be told it
    /// stays, as it would come back at the next load anyway. `onSuccess` runs once YouTube took it.
    private func sendFeedback(_ iconType: String, onSuccess: (@MainActor (Video) -> Void)? = nil) {
        let video = video
        Task {
            do {
                try await api.sendFeedback(for: video, iconType: iconType)
                onSuccess?(video)
                NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
                notices.notify(String(localized: "Removed from Your Feed"), detail: video.title)
            } catch {
                notices.notify(
                    String(localized: "Couldn't Reach YouTube"), detail: error.localizedDescription, isError: true)
            }
        }
    }

    /// The channel goes on the device's block list, which every feed leaves out; signed in,
    /// YouTube is told as well.
    private func blockChannel(_ channelId: String) {
        let video = video
        store.settings.blockedChannels[channelId] = video.channelTitle
        NotificationCenter.default.post(name: .hideChannelFromFeed, object: nil, userInfo: ["channelId": channelId])
        NotificationCenter.default.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
        guard auth.isSignedIn else {
            notices.notify(String(localized: "Channel Hidden"), detail: video.channelTitle)
            return
        }
        Task {
            do {
                try await api.sendFeedback(for: video, iconType: "BLOCK_CHANNEL")
                notices.notify(String(localized: "Channel Hidden"), detail: video.channelTitle)
            } catch {
                notices.notify(
                    String(localized: "Channel Hidden Here Only"),
                    detail: String(localized: "YouTube couldn't be told: \(error.localizedDescription)"),
                    isError: true)
            }
        }
    }
}
