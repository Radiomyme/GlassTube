import SmartTubeKit
import SwiftUI

/// A feed's videos, one under the other, for a `ScrollView`: full-width cards, or thumbnail
/// rows with Settings › Thumbnails › Compact. Tapping plays (a playlist card opens it); a
/// long press opens the video's menu (not on a playlist card).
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

    var body: some View {
        let compact = store.settings.compactThumbnails
        LazyVStack(alignment: .leading, spacing: compact ? 14 : 24) {
            ForEach(videos, id: \.gridID) { video in
                let card = Button {
                    if let onSelect { onSelect(video) } else { player.open(video, navigate: navigate) }
                } label: {
                    if compact { VideoListRow(video: video) } else { VideoCard(video: video, large: true) }
                }
                .buttonStyle(.plain)
                .onAppear { if isNearEnd(video) { onNearEnd?() } }
                // A playlist card has no video menu: its actions would act on a placeholder.
                if video.isPlaylistCard {
                    card
                } else {
                    card.videoMenu(video, context: menuContext)
                }
            }
        }
        .padding(.horizontal)
    }

    private func isNearEnd(_ video: Video) -> Bool {
        guard let index = videos.firstIndex(where: { $0.gridID == video.gridID }) else { return false }
        return index >= videos.count - 3
    }
}

/// Shorts in a grid of portrait cards; a tap opens the Shorts player on them.
struct ShortsGrid: View {
    let videos: [Video]
    /// The Shorts player goes on with the Shorts feed after these (Home's Shorts).
    var fetchesMore = false
    var onNearEnd: (() -> Void)?
    @Environment(PlayerPresenter.self) private var player

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
            ForEach(videos, id: \.gridID) { video in
                Button {
                    player.playShorts(videos, startingAt: video, fetchesMore: fetchesMore)
                } label: {
                    ShortCard(video: video)
                }
                .buttonStyle(.plain)
                .videoMenu(video, context: .short)
                .onAppear { if video.gridID == videos.last?.gridID { onNearEnd?() } }
            }
        }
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
