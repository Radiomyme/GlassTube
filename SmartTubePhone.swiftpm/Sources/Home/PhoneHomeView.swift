import SmartTubeKit
import SwiftUI

/// Home: the featured video large, then the feed's rows (subscriptions, recommended, Shorts,
/// history…) side-scrolling, as on Apple TV. Settings › Home & Feeds choose the rows.
struct PhoneHomeView: View {
    @Environment(TVHomeFeedViewModel.self) private var home
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var player
    @Environment(\.navigate) private var navigate
    @Environment(\.scenePhase) private var scenePhase

    private var rows: [HomeRow] { home.feed.rows.filter { !$0.videos.isEmpty } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if let featured = home.feed.featured.first?.video {
                    Button {
                        player.open(featured, navigate: navigate)
                    } label: {
                        FeaturedVideoCard(video: featured)
                    }
                    .buttonStyle(.plain)
                    .videoMenu(featured)
                    .padding(.horizontal)
                }
                ForEach(rows) { row in
                    HomeRowSection(row: row)
                }
            }
            .padding(.vertical)
        }
        .overlay {
            FeedStatus(isLoading: home.isLoading || home.loadedAt == nil, isEmpty: rows.isEmpty) { home.load() }
        }
        .navigationTitle("GlassTube")
        .refreshable { home.load() }
        .task(id: auth.accessToken) {
            home.enabledRows = store.settings.tvHomeRows
            apply(FeedFilter(store.settings, for: .home))
            home.recommendedAge = store.settings.tvRecommendedAge
            await home.updateAuthToken(auth.accessToken)
        }
        .onAppear { home.refreshIfStale() }
        .onChange(of: player.video) { old, new in
            if old != nil, new == nil { home.refreshContinueWatching() }
        }
        .onChange(of: store.settings.tvHomeRows) { _, rows in home.enabledRows = rows }
        .onChange(of: FeedFilter(store.settings, for: .home)) { _, filter in apply(filter) }
        .onChange(of: store.settings.tvRecommendedAge) { _, age in home.recommendedAge = age }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { home.refreshIfStale() }
        }
    }

    private func apply(_ filter: FeedFilter) {
        home.hideShorts = filter.hidesShorts
        home.blockedChannelIDs = filter.blockedChannelIDs
    }
}

/// The Home billboard: a large thumbnail with the title over it.
private struct FeaturedVideoCard: View {
    let video: Video

    var body: some View {
        ThumbnailView(
            urls: [video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs,
            maxPixelSize: 1280
        )
        .aspectRatio(16 / 9, contentMode: .fit)
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 4) {
                Text(video.shownTitle).font(.title3.bold()).lineLimit(2)
                Text(video.channelTitle).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.linearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(.rect(cornerRadius: 16))
        .contentShape(.rect)
    }
}

/// One Home row: its title, which opens all of it, then its videos scrolling sideways.
private struct HomeRowSection: View {
    let row: HomeRow
    @Environment(PlayerPresenter.self) private var player
    @Environment(\.navigate) private var navigate

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                navigate(.homeRow(id: row.id))
            } label: {
                HStack(spacing: 4) {
                    Text(LocalizedStringKey(row.title)).font(.title3.bold())
                    Image(systemName: AppSymbol.chevronRight).font(.subheadline.bold()).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(row.videos, id: \.gridID) { video in
                        if row.kind == .shorts {
                            Button {
                                player.playShorts(row.videos, startingAt: video, fetchesMore: true)
                            } label: {
                                ShortCard(video: video).frame(width: 140)
                            }
                            .buttonStyle(.plain)
                            .videoMenu(video, context: .short)
                        } else {
                            Button {
                                player.open(video, navigate: navigate)
                            } label: {
                                VideoCard(video: video).frame(width: 250)
                            }
                            .buttonStyle(.plain)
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
    }
}

/// All of a Home row, as a page.
struct HomeRowPage: View {
    let rowID: String
    @Environment(TVHomeFeedViewModel.self) private var home

    var body: some View {
        let row = home.feed.rows.first { $0.id == rowID }
        let videos = row?.videos ?? []
        ScrollView {
            if row?.kind == .shorts {
                ShortsGrid(videos: videos, fetchesMore: true)
            } else {
                VideoFeed(videos: videos, onNearEnd: row?.kind == .recommended ? { home.loadMoreRecommended() } : nil)
            }
        }
        .navigationTitle(LocalizedStringKey(row?.title ?? ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}
