import SmartTubeKit
import SwiftUI

/// The player: the video on top, then its actions, details, chapters and Up Next. The same
/// `PlaybackViewModel` as on Apple TV picks the stream, skips sponsors and records history.
/// In landscape the video fills the screen, as in YouTube.
struct PhonePlayerView: View {
    let video: Video
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var presenter
    @State private var model = LazyModel<PhonePlayerSession>()
    @State private var notices = NoticeCenter()
    @State private var showsComments = false

    /// A new player, or the one Picture in Picture kept playing after Close.
    private var session: PhonePlayerSession {
        model { presenter.takeResumingSession() ?? PhonePlayerSession(vm: PlaybackViewModel(api: api)) }
    }
    private var vm: PlaybackViewModel { session.vm }
    /// The video fills the screen. The rest stays in place, hidden: the player keeps its place
    /// in the view tree, so turning the phone neither reloads nor pauses the video.
    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        let current = vm.currentVideo ?? video
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if !isLandscape {
                    HStack {
                        Button("Close", systemImage: AppSymbol.closePlayer) { dismiss() }
                            .labelStyle(.iconOnly)
                            .font(.title3.weight(.semibold))
                            .padding()
                        Spacer()
                    }
                }
                SystemVideoPlayer(session: session)
                    .frame(width: proxy.size.width, height: isLandscape ? proxy.size.height : proxy.size.width * 9 / 16)
                    .background(.black)
                    .overlay(alignment: .bottomTrailing) {
                        // Full screen in landscape: clear of the rounded corners and the camera.
                        SkipSegmentButton(vm: vm).padding(isLandscape ? proxy.safeAreaInsets : EdgeInsets())
                    }
                details(current)
                    .frame(height: isLandscape ? 0 : nil)
                    .opacity(isLandscape ? 0 : 1)
                    .allowsHitTesting(!isLandscape)
                    .accessibilityHidden(isLandscape)
            }
        }
        .ignoresSafeArea(edges: isLandscape ? .all : [])
        .background(isLandscape ? Color.black : Color(.systemBackground))
        .persistentSystemOverlays(isLandscape ? .hidden : .automatic)
        .notices(notices)
        // A channel from the player's menus opens in the tab under it.
        .environment(\.navigate, NavigateAction { presenter.leave(for: $0) })
        .sheet(isPresented: $showsComments) { CommentsSheet(comments: vm.comments, videoId: current.id) }
        .onAppear {
            // Brought back from Picture in Picture: AVKit can end its window now.
            session.finishRestore(true)
            // Back from full screen, or opened again from Picture in Picture: already playing.
            guard !session.hasStarted else { return }
            session.hasStarted = true
            // Before loading: history, SponsorBlock and the requests need them.
            vm.updateSettings(store.settings)
            applyBackgroundPolicy(store.settings)
            vm.updateAuthToken(auth.accessToken)
            // A caption or speed picked in the player is kept for the next videos, as on Apple TV.
            vm.persistCaptionLanguage = { store.settings.preferredCaptionLanguage = $0 }
            vm.saveChannelPlaybackSpeeds = { store.settings.channelPlaybackSpeeds = $0 }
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
            // A Picture in Picture window the user opened plays on, whatever the setting.
            case .background where store.settings.playsInBackground || session.isInPictureInPicture:
                vm.continueInBackground()
            case .background: vm.handleBackground()
            case .active: vm.handleForeground()
            default: break
            }
        }
        .onDisappear {
            // Still the presented video: Apple's full-screen player covers this view, which
            // SwiftUI takes for gone, though the player never closed (also when a swipe out of
            // full screen is cancelled).
            guard presenter.video?.id != video.id else { return }
            if session.isInPictureInPicture {
                presenter.keepInPictureInPicture(session)
            } else {
                vm.close()
            }
        }
    }

    /// Up Next, the title and channel, the actions, the description and the related videos.
    private func details(_ current: Video) -> some View {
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
    @Environment(SettingsStore.self) private var store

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
                    // Subscribe takes the accent color picked in Settings, as the root's tint.
                    Button(subscribed ? "Subscribed" : "Subscribe") { vm.toggleSubscription() }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .tint(subscribed ? Color(.systemGray4) : store.settings.accentColor.color ?? PhoneTheme.accent)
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
