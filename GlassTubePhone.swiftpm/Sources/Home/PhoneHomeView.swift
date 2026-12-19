import GlassTubeKit
import SwiftUI

/// Home: the featured video large, the Recap card, then the feed's rows (Top 10, subscriptions,
/// For You, Trending Music, "Because you watch", recommended, Shorts, playlists…) side-scrolling,
/// as on Apple TV.
/// Settings › Home & Feeds choose the rows; signed out, For You and "Because you watch" come from
/// what is watched on this iPhone.
struct PhoneHomeView: View {
    @Environment(TVHomeFeedViewModel.self) private var home
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var player
    @Environment(\.navigate) private var navigate
    @Environment(\.scenePhase) private var scenePhase
    /// Home is on screen, not under a pushed page or another tab: only then does coming back
    /// to the app reload it (a reload would replace the open "see all" list).
    @State private var isShown = false
    /// The page's width: a wide window gets the billboard as a banner.
    @State private var width: CGFloat = 0

    /// A stored sign-in whose token expired waits this long for the refreshed one before
    /// loading without it (offline, the refresh doesn't come).
    private static let tokenWait: Duration = .seconds(5)

    /// The rows with something to show. Recommended stays when the age filter leaves nothing:
    /// it then says why.
    private var rows: [HomeRow] { home.feed.rows.filter { !$0.cards.isEmpty || $0.kind == .recommended } }
    private var isEmpty: Bool { rows.isEmpty && home.feed.featured.isEmpty }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if let featured = home.feed.featured.first?.video {
                    Button {
                        player.open(featured, navigate: navigate)
                    } label: {
                        FeaturedVideoCard(video: featured, pageWidth: width)
                    }
                    .buttonStyle(.plain)
                    .cardHoverEffect(cornerRadius: FeaturedVideoCard.cornerRadius)
                    .videoMenu(featured)
                    .padding(.horizontal)
                }
                if !isEmpty { PhoneHomeRecapCard() }
                // In the rows' order, every row of a kind ("Because you watch" has up to two): a
                // row whose request failed shows Try Again in its place.
                ForEach(HomeRowKind.allCases, id: \.self) { kind in
                    let ofKind = rows.filter { $0.kind == kind }
                    if ofKind.isEmpty {
                        if failedRowShown(kind) {
                            FailedHomeRow(kind: kind, isRetrying: home.retryingRows.contains(kind)) { home.retry(kind) }
                        }
                    } else {
                        ForEach(ofKind) { HomeRowSection(row: $0) }
                    }
                }
            }
            .padding(.vertical)
        }
        .onWidthChange { width = $0 }
        .overlay {
            FeedStatus(
                isLoading: home.isLoading || home.loadedAt == nil, isEmpty: isEmpty,
                error: home.failedRows.isEmpty ? nil : HomeLoadError()
            ) { home.load() }
        }
        .navigationTitle("GlassTube")
        .refreshable { await home.refresh() }
        .refreshCommand { Task { await home.refresh() } }
        .task(id: AuthState(token: auth.accessToken, isSignedIn: auth.isSignedIn)) {
            home.featuredCount = 1
            home.usesLocalProfile = learnsFromWatching
            home.historyEnabled = store.settings.historyState == .enabled
            home.enabledRows = store.settings.tvHomeRows
            apply(FeedFilter(store.settings, for: .home))
            home.recommendedAge = store.settings.tvRecommendedAge
            if auth.isSignedIn, auth.accessToken == nil {
                // The refresh under way sets a token, or a refused one signs out: either runs
                // this task again.
                try? await Task.sleep(for: Self.tokenWait)
                guard !Task.isCancelled else { return }
            }
            await home.updateAuthToken(auth.accessToken)
        }
        // Once a day at most, and only while learning is on.
        .task { await services.refineGenresIfDue() }
        .onAppear {
            isShown = true
            home.refreshIfStale()
        }
        .onDisappear { isShown = false }
        .onChange(of: player.video) { old, new in
            if old != nil, new == nil { home.refreshContinueWatching() }
        }
        .onChange(of: store.settings.tvHomeRows) { _, rows in home.enabledRows = rows }
        .onChange(of: FeedFilter(store.settings, for: .home)) { _, filter in apply(filter) }
        .onChange(of: store.settings.tvRecommendedAge) { _, age in home.recommendedAge = age }
        .onChange(of: learnsFromWatching) { _, learns in home.usesLocalProfile = learns }
        .onChange(of: store.settings.historyState) { _, state in home.historyEnabled = state == .enabled }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isShown { home.refreshIfStale() }
        }
    }

    /// For You and "Because you watch" need Watch History and "Learn From What I Watch" on.
    private var learnsFromWatching: Bool {
        store.settings.personalizationEnabled && store.settings.historyState == .enabled
    }

    private func apply(_ filter: FeedFilter) {
        home.hideShorts = filter.hidesShorts
        home.blockedChannelIDs = filter.blockedChannelIDs
    }

    /// A row the user wants whose request failed and isn't there. With nothing at all on Home,
    /// the page's own error says it instead.
    private func failedRowShown(_ kind: HomeRowKind) -> Bool {
        guard !isEmpty, home.failedRows.contains(kind), home.enabledRows.contains(kind) else { return false }
        return !(kind == .shorts && home.hideShorts)
    }
}

/// The Recap card under the featured video, while a Recap has enough data. Its own view, so the
/// statistics growing while a video plays update this card only, not the whole Home.
private struct PhoneHomeRecapCard: View {
    @Environment(LocalProfile.self) private var profile

    var body: some View {
        if let recap = RecapEntry.current(profile: profile) {
            PhoneRecapEntryCard(entry: recap).padding(.horizontal)
        }
    }
}

/// What Home's load waits on: a new token, or a sign-out when the stored one is refused.
private struct AuthState: Hashable {
    let token: String?
    let isSignedIn: Bool
}

/// Home's error when nothing could be loaded.
private struct HomeLoadError: LocalizedError {
    var errorDescription: String? { String(localized: "Check your connection and try again.") }
}

private extension HomeRow {
    /// What the row shows: its videos, or its playlists as cards that open them.
    var cards: [Video] {
        guard videos.isEmpty else { return videos }
        return playlists.map { playlist in
            Video(
                id: playlist.id, title: playlist.title,
                channelTitle: playlist.videoCount.map(Self.videoCountText) ?? "",
                thumbnailURL: playlist.thumbnailURL, playlistId: playlist.id)
        }
    }

    /// "1 video", "12 videos": the noun agrees with the count (automatic grammar agreement).
    static func videoCountText(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) video](inflect: true)").characters)
    }
}

/// The Home billboard: a large thumbnail with the title over it. In a wide window, a banner
/// instead (the picture cropped to a wider frame, the title larger on its left), so it doesn't
/// take the whole screen.
private struct FeaturedVideoCard: View {
    let video: Video
    /// Home's width, the card's margins included.
    let pageWidth: CGFloat

    static let cornerRadius: CGFloat = 16
    /// The banner's shape, and the tallest it gets on the largest screens.
    private static let bannerRatio: CGFloat = 2.4
    private static let bannerMaxHeight: CGFloat = 540

    private var isWide: Bool { pageWidth >= AdaptiveLayout.wideWidth }
    private var bannerHeight: CGFloat { min((pageWidth - 32) / Self.bannerRatio, Self.bannerMaxHeight) }

    var body: some View {
        DeArrowBranded(video: video) { video in
            Group {
                if isWide {
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: bannerHeight)
                        .overlay { thumbnail(video) }
                        .overlay(alignment: .bottomLeading) { bannerText(video) }
                } else {
                    thumbnail(video)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay(alignment: .bottomLeading) { caption(video) }
                }
            }
            .clipShape(.rect(cornerRadius: Self.cornerRadius))
            .contentShape(.rect)
        }
    }

    private func thumbnail(_ video: Video) -> some View {
        ThumbnailView(
            urls: ([video.deArrowThumbnailURL, video.maxResThumbnailURL].compactMap { $0 }
                + video.highResThumbnailFallbackURLs).uniqued(),
            maxPixelSize: isWide ? 1920 : 1280
        )
    }

    private func caption(_ video: Video) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(video.shownTitle).font(.title3.bold()).lineLimit(2)
            Text(video.channelTitle).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.linearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
    }

    /// The banner's text, on its lower left over a shade that keeps it legible on any picture.
    private func bannerText(_ video: Video) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(video.channelTitle).font(.headline).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            Text(video.shownTitle).font(.largeTitle.bold()).lineLimit(3).minimumScaleFactor(0.7)
            if !video.metadataLine.isEmpty {
                Text(video.metadataLine).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: 560, alignment: .leading)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background {
            ZStack {
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .leading, endPoint: .center)
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
            }
        }
    }
}

/// One Home row: its title, which opens all of it, then its videos (or playlists) scrolling
/// sideways.
private struct HomeRowSection: View {
    let row: HomeRow
    @Environment(TVHomeFeedViewModel.self) private var home
    @Environment(PlayerPresenter.self) private var player
    @Environment(\.navigate) private var navigate
    /// The narrowest a card gets: a wider window shows more cards, larger text fewer.
    @ScaledMetric(relativeTo: .body) private var videoMinimum: CGFloat = 280
    @ScaledMetric(relativeTo: .body) private var shortMinimum: CGFloat = 170

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if row.cards.isEmpty {
                // Nothing to open: the page would be empty and never ask for more.
                title.padding(.horizontal)
                emptyRecommended.padding(.horizontal)
            } else {
                Button {
                    navigate(.homeRow(id: row.id))
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        title
                        Image(systemName: AppSymbol.chevronRight).font(.subheadline.bold()).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
                if row.kind == .topTen {
                    RankedVideoCards(videos: row.videos)
                } else {
                    cards
                }
            }
        }
    }

    /// The title, then the row's reason (a "Because you watch" line) or For You's origin.
    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.displayTitle).font(.title3.bold())
            if let subtitle = row.subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            } else if row.kind == .forYou {
                Text(
                    DeviceWording.text(
                        iPhone: "From what you watch on this iPhone", iPad: "From what you watch on this iPad")
                )
                .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
    }

    /// Recommended with no card: still paging for recent enough videos, or all of it older
    /// than Settings › Recommended From allows.
    @ViewBuilder private var emptyRecommended: some View {
        if home.isLoading || home.isFillingRecommended {
            ProgressView()
        } else {
            Text("None this recent: see Recommended From in Settings › Home & Feeds.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var cards: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: AdaptiveLayout.rowSpacing) {
                ForEach(row.cards, id: \.gridID) { video in
                    if row.kind == .shorts {
                        Button {
                            player.playShorts(row.videos, startingAt: video, fetchesMore: true)
                        } label: {
                            ShortCard(video: video)
                                .containerRelativeFrame(.horizontal) { length, _ in
                                    AdaptiveLayout.rowCardWidth(length: length, minimum: shortMinimum)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain)
                        .cardHoverEffect()
                        .videoMenu(video, context: .short)
                    } else if video.isPlaylistCard {
                        // A playlist has no video menu: its actions would act on a placeholder.
                        Button {
                            player.open(video, navigate: navigate)
                        } label: {
                            videoCard(video)
                        }
                        .buttonStyle(.plain)
                        .cardHoverEffect()
                    } else {
                        Button {
                            player.open(video, navigate: navigate)
                        } label: {
                            videoCard(video)
                        }
                        .buttonStyle(.plain)
                        .cardHoverEffect()
                        .videoMenu(video)
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollIndicators(.hidden)
    }

    private func videoCard(_ video: Video) -> some View {
        // Its own height: a two-line title beside a one-line one must not shrink its thumbnail.
        VideoCard(video: video)
            .containerRelativeFrame(.horizontal) { length, _ in
                AdaptiveLayout.rowCardWidth(length: length, minimum: videoMinimum)
            }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row the user wants whose request failed: its title, and Try Again in place of its videos.
private struct FailedHomeRow: View {
    let kind: HomeRowKind
    let isRetrying: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LocalizedStringKey(kind.settingsTitle)).font(.title3.bold())
            HStack(spacing: 12) {
                Label("This row couldn't be loaded.", systemImage: AppSymbol.warningOutline)
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if isRetrying {
                    ProgressView()
                } else {
                    Button("Try Again", action: retry).buttonStyle(.bordered)
                }
            }
        }
        .padding(.horizontal)
    }
}

/// All of a Home row, as a page.
struct HomeRowPage: View {
    let rowID: String
    @Environment(TVHomeFeedViewModel.self) private var home

    var body: some View {
        let row = home.feed.rows.first { $0.id == rowID }
        let videos = row?.cards ?? []
        ScrollView {
            if row?.kind == .shorts {
                ShortsGrid(videos: videos, fetchesMore: true)
            } else {
                VideoFeed(videos: videos, onNearEnd: row?.kind == .recommended ? { home.loadMoreRecommended() } : nil)
            }
        }
        .navigationTitle(Text(row?.displayTitle ?? ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}
