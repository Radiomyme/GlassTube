import AVFoundation
import GlassTubeKit
import SwiftUI
import UIKit

/// Shorts, full screen, one per page: swipe up for the next one. From the Shorts feed, more are
/// fetched as the end comes near, and with Autoplay on the next one starts when one ends, as on
/// Apple TV. In a page much wider than 9:16 (iPad, a phone in landscape) the Short is a card in
/// the middle, its actions beside it, rather than cropped to fill the page.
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
    /// The page, safe areas included: whether the Short is a card, and its size.
    @State private var pageSize = CGSize.zero
    /// An iPad window smaller than the screen, with its own controls in the top-leading corner:
    /// Close moves to the other one, as in the main player.
    @State private var isWindowed = false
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
        .onGeometryChange(for: CGSize.self, of: \.size) { pageSize = $0 }
        .background(.black)
        .overlay(alignment: isWindowed ? .topTrailing : .topLeading) {
            Button("Close", systemImage: AppSymbol.closePlayer) { dismiss() }
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .buttonStyle(.glass)
                .hoverEffect(.highlight)
                .padding()
                .readsWindowed($isWindowed)
        }
        .playerKeyCommands([
            PlayerKeyCommand(title: "Previous Short", key: .upArrow) { move(by: -1) },
            PlayerKeyCommand(title: "Next Short", key: .downArrow) { move(by: 1) },
            PlayerKeyCommand(title: "Play or Pause", key: .space) { vm.togglePlayPause() },
            PlayerKeyCommand(title: "Close", key: .escape) { dismiss() },
        ])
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
    /// The Short keeps its place in the page whatever its form: a page that changes form keeps
    /// its player.
    private func page(_ index: Int) -> some View {
        let video = shownVideo(at: index)
        let card = cardSize
        return HStack(spacing: Self.cardSpacing) {
            // As wide as the actions on the other side: the Short stays in the middle.
            if card != nil { Color.clear.frame(width: Self.actionsWidth) }
            ZStack {
                if index == currentIndex {
                    PlayerLayerView(player: vm.player)
                        .onTapGesture { vm.togglePlayPause() }
                    if vm.isLoading { ProgressView().tint(.white) }
                } else {
                    ThumbnailView(
                        urls: [video.portraitThumbnailURL].compactMap { $0 } + video.thumbnailCandidates,
                        maxPixelSize: 720)
                }
            }
            .frame(width: card?.width, height: card?.height)
            .overlay(alignment: .bottomLeading) { shortInfo(video, isCard: card != nil) }
            .clipShape(.rect(cornerRadius: card == nil ? 0 : Self.cardCornerRadius))
            if card != nil { cardActions(video) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The channel and title over the foot of the Short, with the actions' menu when there's no
    /// room beside it.
    private func shortInfo(_ video: Video, isCard: Bool) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if !video.channelTitle.isEmpty {
                    Text(video.channelTitle).font(.subheadline.weight(.semibold))
                }
                Text(video.shownTitle).font(.footnote).lineLimit(3)
            }
            Spacer()
            if !isCard { moreMenu(video).font(.title2) }
        }
        .foregroundStyle(.white)
        .shadow(radius: 4)
        .padding()
        .padding(.bottom, isCard ? 0 : 24)
        .background {
            if isCard {
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    /// Beside the card: the previous and next Shorts at the top, for a pointer (swiping and the
    /// arrow keys work too), and Share and the actions' menu at the foot.
    private func cardActions(_ video: Video) -> some View {
        VStack(spacing: 14) {
            Button("Previous Short", systemImage: AppSymbol.previousShort) { move(by: -1) }
                .disabled(currentIndex == 0)
            Button("Next Short", systemImage: AppSymbol.nextShort) { move(by: 1) }
                .disabled(currentIndex >= videos.count - 1)
            Spacer()
            if let url = URL(string: "https://youtube.com/shorts/\(video.id)") {
                ShareLink(item: url, subject: Text(video.title)) {
                    Label("Share", systemImage: AppSymbol.share)
                }
            }
            moreMenu(video)
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .controlSize(.large)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .tint(.white)
        .frame(width: Self.actionsWidth, height: cardSize?.height)
    }

    private func moreMenu(_ video: Video) -> some View {
        Menu {
            VideoActionsMenu(video: video, context: .short)
        } label: {
            Label("More", systemImage: AppSymbol.more).labelStyle(.iconOnly)
        }
        .buttonStyle(.glass)
        .hoverEffect(.highlight)
    }

    /// The Short's size as a card, in the middle of a page much wider than 9:16; nil when it
    /// fills the page (a phone held upright, a narrow window).
    private var cardSize: CGSize? {
        guard pageSize.height > 0, pageSize.width >= pageSize.height * 9 / 16 * 1.1 else { return nil }
        // Clear of the Close button above the card on a tall page; less on a short one, where
        // the button is beside the card.
        let margin = min(Self.cardVerticalMargin, max(16, pageSize.height * 0.06))
        var height = pageSize.height - 2 * margin
        var width = height * 9 / 16
        // Room for the actions on one side and as much on the other, so the Short stays centred.
        let maxWidth = pageSize.width - 2 * (Self.actionsWidth + Self.cardSpacing + 16)
        if width > maxWidth {
            width = maxWidth
            height = width * 16 / 9
        }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// The previous or next Short, from the buttons beside the card or the arrow keys.
    private func move(by offset: Int) {
        let target = currentIndex + offset
        guard videos.indices.contains(target) else { return }
        withAnimation(.snappy) { position = target }
    }

    private static let cardCornerRadius: CGFloat = 20
    /// Room above and below the card, at most.
    private static let cardVerticalMargin: CGFloat = 64
    private static let cardSpacing: CGFloat = 16
    private static let actionsWidth: CGFloat = 56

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
