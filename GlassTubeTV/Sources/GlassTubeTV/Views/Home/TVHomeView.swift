import GlassTubeCore
import SwiftUI

extension Notification.Name {
    /// The Home tab was clicked while already selected: scroll to the top; at the top, reload.
    static let tvHomeTabReselected = Notification.Name("com.radiomyme.glasstube.tvHomeTabReselected")
    /// Open the Library tab on a chip. userInfo: `["section": LibraryView.LibrarySection.rawValue]`.
    static let tvShowLibrarySection = Notification.Name("com.radiomyme.glasstube.tvShowLibrarySection")
}

// MARK: - TVHomeView
//
// tvOS Home: featured videos on top, then rows (Continue Watching, New from Subscriptions,
// Shorts, Playlists) and, last, the endless Recommended for You grid. One vertical scroll view, so
// the system tab bar hides as soon as focus moves into the rows.

struct TVHomeView: View {
    @Environment(AuthService.self) private var auth
    @Environment(TVHomeFeedViewModel.self) private var vm
    @Environment(SettingsStore.self) private var store
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate
    @State private var showSignIn = false
    /// Home is scrolled to (or near) the top, so clicking the Home tab again reloads.
    @State private var isAtTop = true
    /// A reload the user asked for: shows the Refreshing badge until it finishes.
    @State private var isManualRefresh = false
    /// The featured video shown.
    @State private var featuredIndex = 0
    /// The card the focus is on in the rows; nil while it is in the featured area or the tab bar.
    @State private var cardFocus = HomeCardFocus()
    @Namespace private var focusScope
    private var focusedCardVideo: Video? { cardFocus.inRows ? cardFocus.video : nil }
    /// Suggestions come from what this device watched: none while Watch History is off, as the
    /// Personalization setting says (and as on the iPhone).
    private var learnsFromWatching: Bool {
        store.settings.personalizationEnabled && store.settings.historyState == .enabled
    }

    private static let topID = "tvHome.top"
    /// How far down still counts as the top: the featured card can sit a little below it.
    private static let atTopTolerance: CGFloat = 200
    private static let refreshBadgeMinimum: Duration = .seconds(1.2)

    var body: some View {
        let thumbnails = ThumbnailOptions(store.settings)
        return ZStack {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    // Scroll anchor outside the stack, so the stack spacing doesn't push the
                    // artwork below the top edge.
                    Color.clear.frame(height: 0).id(Self.topID)
                    LazyVStack(alignment: .leading, spacing: 40) {
                        if !vm.feed.featured.isEmpty {
                            TVFeaturedView(
                                items: vm.feed.featured,
                                index: $featuredIndex,
                                onPlay: { play($0) },
                                onFocusEnter: {
                                    cardFocus.reset()
                                    withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
                                },
                                isPaused: player?.video != nil || cardFocus.inRows,
                                focusScope: focusScope)
                        }
                        // Below the featured video, not above it: Down from the tab bar then reaches
                        // the featured video and the banners in screen order, and the banners are what
                        // shows below the artwork.
                        TVHomeBanners(
                            showsSignIn: !auth.isSignedIn, belowTabBar: vm.feed.featured.isEmpty,
                            signIn: { showSignIn = true })
                        ForEach(HomeRowKind.allCases.filter { failedRowShown($0) }, id: \.self) { kind in
                            TVHomeFailedRow(
                                kind: kind, isRetrying: vm.retryingRows.contains(kind),
                                retry: { vm.retry(kind) })
                        }
                        ForEach(vm.feed.rows) { row in
                            if row.kind == .recommended {
                                TVHomeGridLines(
                                    row: row,
                                    age: Bindable(store).settings.tvRecommendedAge,
                                    onSelectVideo: { play($0) },
                                    onNearEnd: { vm.loadMoreRecommended() })
                            } else {
                                TVHomeRowView(
                                    row: row, thumbnails: thumbnails,
                                    onSelectVideo: { play($0) },
                                    onSelectPlaylist: { navigate?(.playlist(id: $0.id, title: $0.title)) },
                                    onSeeAll: seeAllAction(for: row)
                                )
                                .equatable()
                            }
                        }
                    }
                    .padding(.bottom, 60)
                    .environment(\.homeCardFocus, cardFocus)
                    .focusScope(focusScope)
                }
                // The featured artwork runs under the glass tab bar.
                .ignoresSafeArea(edges: [.horizontal, .top])
                .accessibilityIdentifier(AccessibilityID.homeFeed)
                .overlay { emptyState }
                .overlay(alignment: .top) { refreshingBadge }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top < Self.atTopTolerance
                } action: { _, atTop in
                    isAtTop = atTop
                }
                // Like the Apple TV app: the first click goes back to the top, a click at the top
                // reloads (tvOS has no pull-to-refresh).
                .onReceive(NotificationCenter.default.publisher(for: .tvHomeTabReselected)) { _ in
                    if isAtTop {
                        isManualRefresh = true
                        vm.load()
                    } else {
                        withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
                    }
                }
                // A first paint can take well under a second: keep the badge up long enough to read.
                .task(id: isManualRefresh && !vm.isLoading) {
                    guard isManualRefresh, !vm.isLoading else { return }
                    try? await Task.sleep(for: Self.refreshBadgeMinimum)
                    guard !Task.isCancelled else { return }
                    withAnimation { isManualRefresh = false }
                }
            }
        }
        // Behind everything, the tab bar too: the artwork reaches the top of the screen.
        .background {
            TVHomeBackdrop(video: backdropVideo, dimmed: cardFocus.inRows)
                .ignoresSafeArea()
        }
        .onChange(of: isAtTop) { _, atTop in
            // Back at the top (Menu, or Up past the first row): the featured video again.
            if atTop { cardFocus.reset() }
        }
        .sheet(isPresented: $showSignIn) { SignInView() }
        .task(id: auth.accessToken) {
            vm.enabledRows = store.settings.tvHomeRows
            vm.usesLocalProfile = learnsFromWatching
            vm.historyEnabled = store.settings.historyState == .enabled
            apply(FeedFilter(store.settings, for: .home))
            vm.recommendedAge = store.settings.tvRecommendedAge
            await vm.updateAuthToken(auth.accessToken)
        }
        // Back from the player or another tab: the app can stay in the foreground for days.
        .onAppear { vm.refreshIfStale() }
        // Back from the player: the video just watched belongs in Continue Watching.
        .onChange(of: player?.video) { old, new in
            if old != nil, new == nil { vm.refreshContinueWatching() }
        }
        // Apart from the feed's load: learning genres must not hold Home back.
        .task { await services.refineGenresIfDue() }
        .onChange(of: store.settings.tvHomeRows) { _, rows in vm.enabledRows = rows }
        .onChange(of: learnsFromWatching) { _, learns in vm.usesLocalProfile = learns }
        .onChange(of: store.settings.historyState) { _, state in vm.historyEnabled = state == .enabled }
        .onChange(of: FeedFilter(store.settings, for: .home)) { _, filter in apply(filter) }
        .onChange(of: store.settings.tvRecommendedAge) { _, age in vm.recommendedAge = age }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { vm.refreshIfStale() }
        }
    }

    // MARK: - Pieces

    /// Behind the page: the focused card's artwork in the rows, the featured video's above them.
    private var backdropVideo: Video? {
        if let focusedCardVideo { return focusedCardVideo }
        let featured = vm.feed.featured
        guard !featured.isEmpty else { return nil }
        return featured[min(featuredIndex, featured.count - 1)].video
    }

    /// A row the user wants whose request failed, and isn't there: a Try Again card instead.
    private func failedRowShown(_ kind: HomeRowKind) -> Bool {
        guard vm.failedRows.contains(kind), vm.enabledRows.contains(kind) else { return false }
        if kind == .shorts, vm.hideShorts { return false }
        // Recommended failing with nothing else on Home is the page's own empty state.
        if kind == .recommended, vm.feed.rows.isEmpty, vm.feed.featured.isEmpty { return false }
        return !vm.feed.rows.contains { $0.kind == kind }
    }

    /// Shown during a reload the user asked for, below the tab bar.
    @ViewBuilder private var refreshingBadge: some View {
        if isManualRefresh, !vm.feed.rows.isEmpty {
            HStack(spacing: 16) {
                ProgressView()
                Text("Refreshing")
                    .font(.headline)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 16)
            .glassEffect(.regular, in: Capsule())
            .padding(.top, 140)  // below the tab bar
            .transition(.opacity)
            .accessibilityIdentifier(AccessibilityID.homeRefreshing)
        }
    }

    @ViewBuilder private var emptyState: some View {
        if vm.feed.featured.isEmpty && vm.feed.rows.isEmpty {
            if vm.isLoading || vm.loadedAt == nil {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("Couldn't Load Your Feed", systemImage: AppSymbol.warning)
                } description: {
                    Text("Check your connection and try again.")
                } actions: {
                    Button("Try Again") { vm.load() }
                        .primaryActionButtonStyle()
                }
            }
        }
    }

    // MARK: - Actions

    private func seeAllAction(for row: HomeRow) -> () -> Void {
        switch row.kind {
        case .continueWatching: return { showLibrary(.history) }
        case .subscriptions: return { showLibrary(.subscriptions) }
        case .playlists: return { showLibrary(.playlists) }
        case .shorts, .recommended, .forYou, .becauseYouWatch, .topTen, .trendingMusic:
            return { navigate?(.homeSeeAll(rowID: row.id)) }
        }
    }

    private func showLibrary(_ section: LibraryView.LibrarySection) {
        NotificationCenter.default.post(
            name: .tvShowLibrarySection, object: nil, userInfo: ["section": section.rawValue])
    }

    /// Home leaves out what the filter does row by row (the Shorts row goes with Hide Shorts).
    private func apply(_ filter: FeedFilter) {
        vm.hideShorts = filter.hidesShorts
        vm.blockedChannelIDs = filter.blockedChannelIDs
    }

    private func play(_ video: Video) {
        TVHomeView.open(video, player: player, navigate: navigate)
    }

    /// A playlist's card (in Recommended) opens the playlist; a video plays.
    static func open(_ video: Video, player: VideoPlayerPresenter?, navigate: NavigateAction?) {
        if video.isPlaylistCard, let playlistId = video.playlistId {
            navigate?(.playlist(id: playlistId, title: video.title))
        } else {
            player?.play(video)
        }
    }
}

// MARK: - Banners

/// Below the featured video: the Recap capsule (when this month has enough to show, signed in or
/// out) and, signed out, the sign-in capsule. Its own view, so the statistics growing while a
/// video plays update the capsule only, not Home.
private struct TVHomeBanners: View {
    let showsSignIn: Bool
    /// No featured video (still loading, or none): the banners are first, below the tab bar.
    let belowTabBar: Bool
    let signIn: () -> Void
    @Environment(LocalProfile.self) private var profile

    var body: some View {
        let recap = profile.recapEntry
        if recap != nil || showsSignIn {
            HStack(spacing: 30) {
                if let recap {
                    TVRecapCapsule(entry: recap)
                }
                if showsSignIn {
                    signInBanner
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TVHomeRowView.horizontalInset)
            .padding(.top, belowTabBar ? 140 : 0)
            .focusSection()
        }
    }

    private var signInBanner: some View {
        HStack(spacing: 24) {
            Image(systemName: AppSymbol.personCircleQuestion)
                .font(.system(size: 34))
            Text("Sign in to add your YouTube subscriptions and playlists.")
                .font(.system(size: 26, weight: .medium))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 16)
            Button("Sign In", action: signIn)
                .buttonStyle(GlassTubePrimaryButtonStyle())
        }
        .padding(.leading, 34)
        .padding(.trailing, 16)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: Capsule())
        .accessibilityIdentifier(AccessibilityID.homeSignInBanner)
    }
}

// MARK: - See All (Shorts, Recommended)

struct TVHomeSeeAllView: View {
    let rowID: String
    @Environment(TVHomeFeedViewModel.self) private var vm
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate

    var body: some View {
        let row = vm.feed.rows.first { $0.id == rowID }
        let videos = row?.videos ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(row?.displayTitle ?? "")
                    .font(.title2.weight(.bold))
                VideoGrid(
                    videos: videos, kind: row?.kind == .shorts ? .shorts : .video(),
                    onSelect: { TVHomeView.open($0, player: player, navigate: navigate) },
                    onNearEnd: row?.kind == .recommended ? { vm.loadMoreRecommended() } : nil)
            }
            .padding(.horizontal, TVHomeRowView.horizontalInset)
        }
    }
}
