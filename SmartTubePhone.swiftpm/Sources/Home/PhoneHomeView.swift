import SmartTubeKit
import SwiftUI

/// Home: the featured video large, then the feed's rows (subscriptions, recommended, history…)
/// side-scrolling, as on Apple TV.
struct PhoneHomeView: View {
    @Environment(TVHomeFeedViewModel.self) private var home
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(\.playVideo) private var play

    private var rows: [HomeRow] { home.feed.rows.filter { !$0.videos.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    if let featured = home.feed.featured.first?.video {
                        Button { play(featured) } label: { FeaturedVideoCard(video: featured) }
                            .buttonStyle(.plain)
                            .padding(.horizontal)
                    }
                    ForEach(rows) { row in
                        HomeRowSection(row: row)
                    }
                }
                .padding(.vertical)
            }
            .overlay {
                if rows.isEmpty {
                    if home.isLoading {
                        ProgressView()
                    } else if home.loadedAt != nil {
                        ContentUnavailableView {
                            Label("Nothing to show", systemImage: "play.rectangle")
                        } actions: {
                            Button("Try Again") { home.load() }
                        }
                    }
                }
            }
            .navigationTitle("GlassTube")
            .refreshable { home.load() }
        }
        .task(id: auth.accessToken) {
            home.enabledRows = store.settings.tvHomeRows
            home.recommendedAge = store.settings.tvRecommendedAge
            await home.updateAuthToken(auth.accessToken)
        }
    }
}

/// The Home billboard: a large thumbnail with the title over it.
private struct FeaturedVideoCard: View {
    let video: Video

    var body: some View {
        ThumbnailView(urls: [video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs, maxPixelSize: 1280)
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

/// One Home row: its title, then its videos scrolling sideways.
private struct HomeRowSection: View {
    let row: HomeRow
    @Environment(\.playVideo) private var play

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.title).font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(row.videos) { video in
                        Button { play(video) } label: {
                            if row.kind == .shorts {
                                ShortCard(video: video).frame(width: 140)
                            } else {
                                VideoCard(video: video).frame(width: 250)
                            }
                        }
                        .buttonStyle(.plain)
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
