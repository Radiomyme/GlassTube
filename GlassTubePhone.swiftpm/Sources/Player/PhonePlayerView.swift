import GlassTubeKit
import SwiftUI

/// The player: the video on top, then its actions, details, chapters and Up Next. The same
/// `PlaybackViewModel` as on Apple TV picks the stream, skips sponsors and records history.
/// On iPhone in landscape the video fills the screen, as in YouTube; in a wide iPad window Up
/// Next has a column beside the video, as in YouTube for iPad (`PlayerLayout`).
struct PhonePlayerView: View {
    let video: Video
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var presenter
    @State private var model = LazyModel<PhonePlayerSession>()
    @State private var notices = NoticeCenter()
    @State private var showsComments = false
    /// F on a keyboard: the video fills the window, as on iPhone in landscape.
    @State private var fillsWindow = false
    /// Where the comments open in the window as it is now: the sheet only shows there.
    @State private var commentsPlacement = CommentsPlacement.sheet
    /// An iPad window smaller than the screen, with its own controls in the top-leading corner.
    @State private var isWindowed = false

    /// A new player, or the one Picture in Picture kept playing after Close.
    private var session: PhonePlayerSession {
        model { presenter.takeResumingSession() ?? PhonePlayerSession(vm: PlaybackViewModel(api: api)) }
    }
    private var vm: PlaybackViewModel { session.vm }
    /// The video fills the screen: iPhone in landscape (an iPad window's height is never
    /// compact, AVKit's full-screen button is the way there), or F on a keyboard.
    private var isFullScreen: Bool { verticalSizeClass == .compact || fillsWindow }

    var body: some View {
        let current = vm.currentVideo ?? video
        GeometryReader { proxy in
            let layout = PlayerLayout(
                size: proxy.size, isFullScreen: isFullScreen, isRegular: horizontalSizeClass == .regular)
            // The video keeps its place in the view tree whatever the layout (the same column,
            // the side column only added after it, the rest hidden in place): turning the
            // device or resizing the window neither reloads nor pauses it.
            VStack(spacing: 0) {
                if !isFullScreen { topBar }
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        SystemVideoPlayer(session: session, cornerRadius: layout.videoCornerRadius)
                            .frame(width: layout.videoSize.width, height: layout.videoSize.height)
                            .background(.black, in: .rect(cornerRadius: layout.videoCornerRadius))
                            .overlay(alignment: .bottomTrailing) {
                                // Full screen: clear of the rounded corners and the camera.
                                SkipSegmentButton(vm: vm).padding(isFullScreen ? proxy.safeAreaInsets : EdgeInsets())
                            }
                            .padding(layout.videoPadding)
                        underVideo(current, layout)
                            .frame(height: isFullScreen ? 0 : nil)
                            .opacity(isFullScreen ? 0 : 1)
                            .allowsHitTesting(!isFullScreen)
                            .accessibilityHidden(isFullScreen)
                    }
                    .frame(width: layout.primaryWidth)
                    if layout.hasSideColumn {
                        besideVideo(current).frame(width: PlayerLayout.sideColumnWidth)
                    }
                }
            }
            .onChange(of: layout.commentsPlacement, initial: true) { _, placement in commentsPlacement = placement }
        }
        .ignoresSafeArea(edges: isFullScreen ? .all : [])
        .background(isFullScreen ? Color.black : Color(.systemBackground))
        .persistentSystemOverlays(isFullScreen ? .hidden : .automatic)
        .overlay(alignment: .topTrailing) {
            // Out of the full window F opened, without a keyboard too; clear of an iPad window's
            // own controls, in the other corner.
            if fillsWindow, verticalSizeClass != .compact {
                Button("Exit Full Screen", systemImage: AppSymbol.exitFullScreen) { fillsWindow = false }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(.white)
                    .hoverEffect(.highlight)
                    .padding()
            }
        }
        .animation(.snappy, value: fillsWindow)
        .playerKeyCommands(keyCommands)
        .notices(notices)
        // A channel from the player's menus opens in the tab under it.
        .environment(\.navigate, NavigateAction { presenter.leave(for: $0) })
        .sheet(isPresented: commentsSheet) { CommentsSheet(comments: vm.comments, videoId: current.id) }
        .onAppear {
            // Brought back from Picture in Picture: AVKit can end its window now.
            session.finishRestore(true)
            // Back from full screen, or opened again from Picture in Picture: already playing.
            guard !session.hasStarted else { return }
            session.hasStarted = true
            // Now, before loading, and on every change, also in Picture in Picture after Close.
            session.followSettings(of: store)
            vm.updateAuthToken(auth.accessToken)
            // A caption or speed picked in the player is kept for the next videos, as on Apple TV.
            vm.persistCaptionLanguage = { store.settings.preferredCaptionLanguage = $0 }
            vm.saveChannelPlaybackSpeeds = { store.settings.channelPlaybackSpeeds = $0 }
            vm.load(video: vm.currentVideo ?? video)
            vm.setPlaybackSpeed(vm.effectivePlaybackSpeed)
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

    /// Close, at the leading edge as in YouTube; at the trailing edge in an iPad window, whose
    /// own controls take the leading corner.
    private var topBar: some View {
        HStack {
            if isWindowed { Spacer() }
            Button("Close", systemImage: AppSymbol.closePlayer) { dismiss() }
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .tint(.primary)
                .hoverEffect(.highlight)
                .padding()
            if !isWindowed { Spacer() }
        }
        .readsWindowed($isWindowed)
    }

    /// The details, or the comments where they open under the video.
    @ViewBuilder
    private func underVideo(_ current: Video, _ layout: PlayerLayout) -> some View {
        if showsComments, layout.commentsPlacement == .below {
            CommentsPanel(comments: vm.comments, videoId: current.id) { showsComments = false }
                .padding()
        } else {
            PlayerDetailsColumn(
                video: current, vm: vm, upNextBeside: layout.hasSideColumn,
                horizontalPadding: layout.hasSideColumn ? PlayerLayout.videoInset : 16
            ) { showsComments = true }
        }
    }

    /// Up Next's column, or the comments in its place.
    @ViewBuilder
    private func besideVideo(_ current: Video) -> some View {
        if showsComments {
            CommentsPanel(comments: vm.comments, videoId: current.id) { showsComments = false }
                .padding([.top, .bottom, .trailing], PlayerLayout.videoInset)
        } else {
            UpNextColumn(vm: vm)
        }
    }

    /// The sheet is up while the comments are open and the window has no room for their panel.
    /// It goes when the window grows (the panel takes over); swiped down, the comments close.
    private var commentsSheet: Binding<Bool> {
        Binding(
            get: { showsComments && commentsPlacement == .sheet },
            set: { isPresented in if !isPresented, commentsPlacement == .sheet { showsComments = false } })
    }

    /// Space plays or pauses, the arrows seek 10 s, F fills the window, C opens the comments and
    /// Esc leaves the full window, then closes the player.
    private var keyCommands: [PlayerKeyCommand] {
        [
            PlayerKeyCommand(title: "Play or Pause", key: .space) { vm.togglePlayPause() },
            PlayerKeyCommand(title: "Back 10 Seconds", key: .leftArrow) { vm.seekRelative(seconds: -10) },
            PlayerKeyCommand(title: "Forward 10 Seconds", key: .rightArrow) { vm.seekRelative(seconds: 10) },
            PlayerKeyCommand(title: fillsWindow ? "Exit Full Screen" : "Full Screen", key: "f") {
                fillsWindow.toggle()
            },
            PlayerKeyCommand(title: "Comments", key: "c") { showsComments.toggle() },
            PlayerKeyCommand(title: "Close", key: .escape) {
                if fillsWindow { fillsWindow = false } else { dismiss() }
            },
        ]
    }
}
