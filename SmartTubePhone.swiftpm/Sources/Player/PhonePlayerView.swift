import SmartTubeKit
import SwiftUI

/// The player: the video on top, then its actions, details, chapters and Up Next. The same
/// `PlaybackViewModel` as on Apple TV picks the stream, skips sponsors and records history.
struct PhonePlayerView: View {
    let video: Video
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var presenter
    @State private var model = LazyModel<PlaybackViewModel>()
    @State private var notices = NoticeCenter()
    @State private var showsComments = false
    /// The video is full screen: the full-screen player covers this view, which SwiftUI then
    /// takes for gone (onDisappear) and back (onAppear) though the player never closed.
    @State private var isFullScreen = false
    @State private var hasStarted = false

    private var vm: PlaybackViewModel { model { PlaybackViewModel(api: api) } }

    var body: some View {
        let current = vm.currentVideo ?? video
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: AppSymbol.closePlayer) { dismiss() }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .padding()
                Spacer()
            }
            SystemVideoPlayer(player: vm.player) { isFullScreen = $0 }
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(.black)
                .overlay { if vm.isLoading { ProgressView().tint(.white) } }
                .overlay(alignment: .bottom) { CaptionOverlay(cue: vm.currentCaptionCue) }
                .overlay(alignment: .bottomTrailing) { SkipSegmentButton(vm: vm) }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let upNext = vm.upNext { UpNextCard(countdown: upNext, vm: vm) }
                    VideoDetails(video: current, vm: vm)
                    PlayerActions(vm: vm, video: current) { showsComments = true }
                    VideoDescription(vm: vm, video: current)
                    if !vm.relatedVideos.isEmpty {
                        Text("Up Next").font(.headline)
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(vm.relatedVideos, id: \.gridID) { related in
                                Button {
                                    vm.load(video: related)
                                } label: {
                                    VideoListRow(video: related)
                                }
                                .buttonStyle(.plain)
                                .videoMenu(related)
                            }
                        }
                    }
                }
                .padding()
            }
        }
        .background(.background)
        .notices(notices)
        // A channel from the player's menus opens in the tab under it.
        .environment(\.navigate, NavigateAction { presenter.leave(for: $0) })
        .sheet(isPresented: $showsComments) { CommentsSheet(comments: vm.comments, videoId: current.id) }
        .onAppear {
            // Back from full screen: the video is still playing.
            guard !hasStarted else { return }
            hasStarted = true
            // Before loading: history, SponsorBlock and the requests need them.
            vm.updateSettings(store.settings)
            applyBackgroundPolicy(store.settings)
            vm.updateAuthToken(auth.accessToken)
            vm.load(video: vm.currentVideo ?? video)
            vm.setPlaybackSpeed(vm.effectivePlaybackSpeed)
        }
        .onChange(of: store.settings) { _, settings in
            vm.updateSettings(settings)
            applyBackgroundPolicy(settings)
        }
        .onChange(of: auth.accessToken) { _, token in vm.updateAuthToken(token) }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background where store.settings.playsInBackground: vm.continueInBackground()
            case .background: vm.handleBackground()
            case .active: vm.handleForeground()
            default: break
            }
        }
        .onDisappear {
            guard !isFullScreen else { return }
            vm.close()
        }
    }

    /// Settings › Player › Play in Background: AVPlayer otherwise pauses a video whose app
    /// leaves the screen.
    private func applyBackgroundPolicy(_ settings: AppSettings) {
        vm.player.audiovisualBackgroundPlaybackPolicy = settings.playsInBackground ? .continuesIfPossible : .pauses
    }
}

/// The title, channel (with Subscribe), views and age of the playing video, and why it
/// doesn't play.
private struct VideoDetails: View {
    let video: Video
    let vm: PlaybackViewModel
    @Environment(\.navigate) private var navigate

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(vm.displayTitle.isEmpty ? video.shownTitle : vm.displayTitle).font(.title3.bold())
            if !video.metadataLine.isEmpty {
                Text(video.metadataLine).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    if let channelId = vm.currentChannelId { navigate(.channel(id: channelId)) }
                } label: {
                    Text(video.channelTitle).font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .disabled(vm.currentChannelId == nil)
                Spacer()
                if let subscribed = vm.subscribedToCurrentChannel {
                    Button(subscribed ? "Subscribed" : "Subscribe") { vm.toggleSubscription() }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(subscribed ? Color(.systemGray4) : PhoneTheme.accent)
                        .controlSize(.small)
                }
            }
            if let error = vm.error {
                Label(error.localizedDescription, systemImage: AppSymbol.warning)
                    .font(.footnote)
                    .foregroundStyle(PhoneTheme.accent)
            }
        }
    }
}
