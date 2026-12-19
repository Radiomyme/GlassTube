import GlassTubeKit
import SwiftUI

/// A feed's videos for a `ScrollView`: cards, or thumbnail rows with Settings › Interface ›
/// Compact Thumbnails, one under the other on an iPhone and in as many columns as the width
/// holds in a wider window. Tapping plays (a playlist card opens it); a long press opens the
/// video's menu (not on a playlist card).
struct VideoFeed: View {
    let videos: [Video]
    var menuContext: VideoMenuContext = .card()
    /// Plays the video tapped; the default plays it alone.
    var onSelect: ((Video) -> Void)?
    /// Asks for the next page as the last videos come into view.
    var onNearEnd: (() -> Void)?

    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var player
    @Environment(\.navigate) private var navigate
    /// The narrowest a column gets: a card, or a compact row. They grow with the text size,
    /// so large text gives fewer, wider columns.
    @ScaledMetric(relativeTo: .body) private var cardMinimum: CGFloat = 300
    @ScaledMetric(relativeTo: .body) private var rowMinimum: CGFloat = 440
    @State private var width: CGFloat = 0

    private static let columnSpacing: CGFloat = 20

    var body: some View {
        let compact = store.settings.compactThumbnails
        let columns = AdaptiveLayout.columns(
            width: width, minimum: compact ? rowMinimum : cardMinimum, spacing: Self.columnSpacing)
        LazyVGrid(
            columns: AdaptiveLayout.gridItems(columns, spacing: Self.columnSpacing), alignment: .leading,
            spacing: compact ? 14 : 24
        ) {
            ForEach(videos, id: \.gridID) { video in
                let card = Button {
                    if let onSelect { onSelect(video) } else { player.open(video, navigate: navigate) }
                } label: {
                    if compact { VideoListRow(video: video) } else { VideoCard(video: video, large: true) }
                }
                .buttonStyle(.plain)
                .cardHoverEffect()
                .onAppear { if isNearEnd(video, columns: columns) { onNearEnd?() } }
                // A playlist card has no video menu: its actions would act on a placeholder.
                if video.isPlaylistCard {
                    card
                } else {
                    card.videoMenu(video, context: menuContext)
                }
            }
        }
        .onWidthChange { width = $0 }
        .padding(.horizontal)
    }

    /// In the last three rows: the next page loads before the end shows.
    private func isNearEnd(_ video: Video, columns: Int) -> Bool {
        guard let index = videos.firstIndex(where: { $0.gridID == video.gridID }) else { return false }
        return index >= videos.count - 3 * columns
    }
}

/// Shorts in a grid of portrait cards; a tap opens the Shorts player on them.
struct ShortsGrid: View {
    let videos: [Video]
    /// The Shorts player goes on with the Shorts feed after these (Home's Shorts).
    var fetchesMore = false
    var onNearEnd: (() -> Void)?
    @Environment(PlayerPresenter.self) private var player
    /// Three columns on an iPhone; wider windows get more, but not more than eight.
    @ScaledMetric(relativeTo: .body) private var minimum: CGFloat = 110
    @State private var width: CGFloat = 0

    private static let spacing: CGFloat = 10
    private static let mostColumns: CGFloat = 8

    var body: some View {
        let columns = AdaptiveLayout.columns(
            width: width, minimum: max(minimum, width / Self.mostColumns - Self.spacing), spacing: Self.spacing)
        LazyVGrid(columns: AdaptiveLayout.gridItems(columns, spacing: Self.spacing), spacing: Self.spacing) {
            ForEach(videos, id: \.gridID) { video in
                Button {
                    player.playShorts(videos, startingAt: video, fetchesMore: fetchesMore)
                } label: {
                    ShortCard(video: video)
                }
                .buttonStyle(.plain)
                .cardHoverEffect()
                .videoMenu(video, context: .short)
                .onAppear { if video.gridID == videos.last?.gridID { onNearEnd?() } }
            }
        }
        .onWidthChange { width = $0 }
        .padding(.horizontal)
    }
}

/// Loading, empty and error states of a page, over its content.
struct FeedStatus: View {
    let isLoading: Bool
    let isEmpty: Bool
    var error: Error?
    var emptyTitle: LocalizedStringKey = "Nothing here yet"
    var emptySymbol = AppSymbol.stackLayers
    let retry: () -> Void

    var body: some View {
        if isEmpty {
            if isLoading {
                ProgressView()
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn't Load", systemImage: AppSymbol.warningOutline)
                } description: {
                    Text(error.localizedDescription)
                } actions: {
                    Button("Try Again", action: retry)
                }
            } else {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: emptySymbol)
                } actions: {
                    Button("Refresh", action: retry)
                }
            }
        }
    }
}
