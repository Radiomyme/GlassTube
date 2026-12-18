import AVFoundation
import SmartTubeKit
import SwiftUI
import UIKit

/// Shorts, full screen, one per page: swipe up for the next one. From the Shorts feed, more are
/// fetched as the end comes near, and with Autoplay on the next one starts when one ends, as on
/// Apple TV.
struct PhoneShortsPlayerView: View {
    @State private var videos: [Video]
    @State private var position: Int?
    /// Whether the list goes on with the Shorts feed (Home's Shorts), not a channel's own Shorts.
    private let fetchesMore: Bool
    @State private var isFetchingMore = false
    /// The Shorts feed's next page; nil before the first fetch, and once the feed has no more.
    @State private var nextPageToken: String?
    @State private var feedEnded = false
    @State private var model = LazyModel<PlaybackViewModel>()
    @State private var notices = NoticeCenter()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var presenter

    private var vm: PlaybackViewModel { model { PlaybackViewModel(api: api) } }
    private var currentIndex: Int { position ?? 0 }

    init(videos: [Video], startIndex: Int, fetchesMore: Bool = false) {
        _videos = State(initialValue: videos)
        _position = State(initialValue: startIndex)
        self.fetchesMore = fetchesMore
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(videos.indices, id: \.self) { index in
                        page(index)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            // `scrollPosition`'s first value isn't scrolled to: the Short tapped is.
            .onAppear { proxy.scrollTo(currentIndex) }
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .background(.black)
        .overlay(alignment: .topLeading) {
            Button("Close", systemImage: AppSymbol.closePlayer) { dismiss() }
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .buttonStyle(.glass)
                .padding()
        }
        .notices(notices)
        .environment(\.navigate, NavigateAction { presenter.leave(for: $0) })
        .onAppear { load(at: currentIndex) }
        .onChange(of: position) { _, index in if let index { load(at: index) } }
        .onChange(of: vm.videoEnded) { _, ended in if ended { advanceAfterEnd() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { vm.handleBackground() }
            if phase == .active { vm.handleForeground() }
        }
        .onDisappear { vm.close() }
    }

    /// The playing Short shows the player; the others their thumbnail until they're scrolled to.
    private func page(_ index: Int) -> some View {
        let video = shownVideo(at: index)
        return ZStack {
            if index == currentIndex {
                PlayerLayerView(player: vm.player)
                    .onTapGesture { vm.togglePlayPause() }
                if vm.isLoading { ProgressView().tint(.white) }
            } else {
                ThumbnailView(
                    urls: [video.portraitThumbnailURL].compactMap { $0 } + video.thumbnailCandidates, maxPixelSize: 720)
            }
        }
        .overlay(alignment: .bottomLeading) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    if !video.channelTitle.isEmpty {
                        Text(video.channelTitle).font(.subheadline.weight(.semibold))
                    }
                    Text(video.shownTitle).font(.footnote).lineLimit(3)
                }
                Spacer()
                Menu {
                    VideoActionsMenu(video: video, context: .short)
                } label: {
                    Image(systemName: AppSymbol.more).font(.title2)
                }
                .buttonStyle(.glass)
            }
            .foregroundStyle(.white)
            .shadow(radius: 4)
            .padding()
            .padding(.bottom, 24)
        }
    }

    private func load(at index: Int) {
        guard videos.indices.contains(index) else { return }
        let video = videos[index]
        guard vm.currentVideoId != video.id else { return }
        var settings = store.settings
        settings.autoplayEnabled = false  // `advanceAfterEnd` scrolls to the next Short instead
        settings.shuffleEnabled = false
        vm.updateSettings(settings)
        vm.playsPlayNextPickAtEnd = false
        vm.markAsShortsPlayer()  // Recap counts its videos as Shorts
        vm.offersTrackCommands = false  // Now Playing's next would play another video under this page
        vm.updateAuthToken(auth.accessToken)
        vm.load(video: video)
        vm.setPlaybackSpeed(store.settings.playbackSpeed)
        if fetchesMore, index >= videos.count - 2 { fetchMore() }
    }

    /// The page's Short; the playing one with the channel its player info names, as a Short from
    /// the "#shorts" search can come without one (its name, Open Channel).
    private func shownVideo(at index: Int) -> Video {
        var video = videos[index]
        guard index == currentIndex, vm.currentVideoId == video.id else { return video }
        if video.channelId?.isEmpty ?? true, let channelId = vm.currentChannelId { video.channelId = channelId }
        if video.channelTitle.isEmpty, let info = vm.playerInfo?.video, info.id == video.id {
            video.channelTitle = info.channelTitle
        }
        return video
    }

    private func advanceAfterEnd() {
        let next = currentIndex + 1
        guard store.settings.autoplayEnabled, next < videos.count else { return }
        withAnimation { position = next }
    }

    /// The Shorts feed's next page, without the Shorts already here and the blocked channels.
    /// The first page is the one Home showed, so only its token is used; a page with nothing new
    /// is followed by the next one, up to `pagesPerFetch`.
    private func fetchMore() {
        guard !isFetchingMore, !feedEnded else { return }
        isFetchingMore = true
        let blocked = FeedFilter(store.settings, for: .home).blockedChannelIDs
        Task {
            defer { isFetchingMore = false }
            for _ in 0..<Self.pagesPerFetch {
                let isFirstPage = nextPageToken == nil
                let group: VideoGroup
                do {
                    if let token = nextPageToken {
                        group = try await api.fetchMoreShorts(continuationToken: token)
                    } else {
                        group = try await api.fetchShorts()
                    }
                } catch {
                    return
                }
                nextPageToken = group.nextPageToken
                if group.nextPageToken == nil { feedEnded = true }
                var known = Set(videos.map(\.id))
                let fresh =
                    isFirstPage ? [] : group.videos.excludingChannels(blocked).filter { known.insert($0.id).inserted }
                videos.append(contentsOf: fresh)
                if !fresh.isEmpty || feedEnded { return }
            }
        }
    }

    /// Pages one fetch may go through to find Shorts not already here.
    private static let pagesPerFetch = 3
}

/// The player's video, filling its frame (cropped), without controls.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerLayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class PlayerLayerUIView: UIView {
        let playerLayer = AVPlayerLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            playerLayer.videoGravity = .resizeAspectFill
            layer.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer.frame = bounds
        }
    }
}
