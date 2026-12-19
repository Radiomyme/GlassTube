import GlassTubeCore
import SwiftUI

// MARK: - TVHomeRowView
//
// One titled row of the tvOS Home screen: a horizontal list of cards and, at the end, a
// See All card. Titles don't take focus, so Down goes from one row's cards straight to the
// next row's. Each row is its own focus section, so Up/Down moves between rows and
// Left/Right within one. Recommended for You is a grid instead: `TVHomeGridLines`.

///
/// Equatable on its row and settings: Home recomposes its feed when one row changes, and the
/// other rows skip their body. The actions (See All too) are the same for every update of a row.
struct TVHomeRowView: View, Equatable {
    let row: HomeRow
    var thumbnails = ThumbnailOptions()
    let onSelectVideo: (Video) -> Void
    let onSelectPlaylist: (PlaylistInfo) -> Void
    var onSeeAll: (() -> Void)?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.thumbnails == rhs.thumbnails
    }

    static let videoCardWidth: CGFloat = 400
    static let shortsCardWidth: CGFloat = 200
    static let horizontalInset: CGFloat = 80
    static let cardSpacing: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            strip
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.homeRow(row.id))
    }

    private var header: some View {
        TVHomeRowHeader(title: row.displayTitle, subtitle: row.subtitle)
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Self.cardSpacing) {
                cards
                if let onSeeAll {
                    TVSeeAllCard(isPortrait: row.kind == .shorts, action: onSeeAll)
                        .frame(width: row.kind == .shorts ? Self.shortsCardWidth : Self.videoCardWidth)
                        .accessibilityIdentifier(AccessibilityID.homeRowSeeAll(row.id))
                }
            }
            .padding(.horizontal, Self.horizontalInset)
            .padding(.vertical, 20)
        }
        // Focused cards lift past the row's bounds.
        .scrollClipDisabled()
    }

    @ViewBuilder private var cards: some View {
        switch row.kind {
        case .playlists:
            ForEach(row.playlists) { playlist in
                TVPlaylistCard(playlist: playlist, width: Self.videoCardWidth) { onSelectPlaylist(playlist) }
            }
        case .shorts:
            ForEach(row.videos) { video in
                ShortsCardView(video: video, onTap: { onSelectVideo(video) })
                    .frame(width: Self.shortsCardWidth, height: Self.shortsCardWidth * 16 / 9)
                    .accessibilityIdentifier(AccessibilityID.shortsCard(video.id))
            }
        case .topTen:
            ForEach(Array(row.videos.enumerated()), id: \.element.id) { index, video in
                TVRankedCard(rank: index + 1, cardWidth: Self.videoCardWidth) { videoCard(video) }
            }
        default:
            ForEach(row.videos) { video in
                videoCard(video)
                    .frame(width: Self.videoCardWidth)
            }
        }
    }

    private func videoCard(_ video: Video) -> some View {
        VideoCardView(video: video, thumbnails: thumbnails, onSelect: { onSelectVideo(video) })
            .accessibilityIdentifier(AccessibilityID.videoCard(video.id))
    }
}

// MARK: - Row header

/// A row's title, localized already (`HomeRow.displayTitle`), and the line under it if the row
/// has one. Not focusable: See All is the card at the end of the row.
struct TVHomeRowHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(GlassTubeTheme.Font.sectionTitle)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(GlassTubeTheme.Font.metadata)
                    .foregroundStyle(GlassTubeTheme.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.leading, TVHomeRowView.horizontalInset)
    }
}

// MARK: - Recommended grid lines

/// Recommended for You as items of Home's own lazy stack (the header, then one item per line
/// of four), not one item holding a nested lazy stack: deep in an endless grid the nested
/// stack made every scroll frame cost more the further down it was.
struct TVHomeGridLines: View {
    let row: HomeRow
    @Binding var age: RecommendedAge
    let onSelectVideo: (Video) -> Void
    var onNearEnd: (() -> Void)?

    var body: some View {
        HStack(spacing: 32) {
            TVHomeRowHeader(title: row.displayTitle)
            ageMenu
        }
        // Full width, so Up and Down reach the button from every column.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        if row.videos.isEmpty {
            Text("No recommendations this recent yet.")
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVHomeRowView.horizontalInset)
                .onAppear { onNearEnd?() }
        }
        VideoGridLines(
            videos: row.videos, lineSpacing: 0, horizontalPadding: TVHomeRowView.horizontalInset,
            onSelect: onSelectVideo,
            onNearEnd: onNearEnd)
    }

    private var ageMenu: some View {
        Menu {
            Picker("Show Videos From", selection: $age) {
                ForEach(RecommendedAge.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(LocalizedStringKey(age.title), systemImage: AppSymbol.filter)
                .accessibilityIdentifier(AccessibilityID.homeRecommendedAge)
        }
        .buttonStyle(.glass)
    }
}

// MARK: - See All card

/// The last card of a row: a thumbnail-sized tile that lifts like the video cards.
struct TVSeeAllCard: View {
    /// Shorts rows: a 9:16 tile.
    var isPortrait = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: GlassTubeTheme.cardCorner)
                .fill(.fill.tertiary)
                .aspectRatio(isPortrait ? 9 / 16 : 16 / 9, contentMode: .fit)
                .overlay {
                    VStack(spacing: 12) {
                        Image(systemName: AppSymbol.seeAll)
                            .font(.title)
                        Text("See All")
                            .font(.headline)
                    }
                    .foregroundStyle(.secondary)
                }
                .hoverEffect(.highlight)
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Playlist card

private struct TVPlaylistCard: View {
    let playlist: PlaylistInfo
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                thumbnail
                    .frame(width: width, height: width * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: GlassTubeTheme.cardCorner))
                    .hoverEffect(.highlight)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if let count = playlist.videoCount {
                        Text("\(count) videos")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(AccessibilityID.playlistCard(playlist.id))
    }

    @ViewBuilder private var thumbnail: some View {
        if let url = playlist.thumbnailURL {
            ThumbnailImage(urls: [url], maxPointSize: width * 1.2) { _ in
                Color.secondary.opacity(0.2)
            }
        } else {
            ZStack {
                Color.secondary.opacity(0.2)
                Image(systemName: playlist.id == "WL" ? AppSymbol.clock : AppSymbol.stackLayers)
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - A row that couldn't load

/// In place of a row whose request failed: its title, a short line and Try Again, which loads
/// that row alone again.
struct TVHomeFailedRow: View {
    let kind: HomeRowKind
    let isRetrying: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TVHomeRowHeader(title: String(localized: String.LocalizationValue(kind.settingsTitle)))
            HStack(spacing: 30) {
                Image(systemName: AppSymbol.warning)
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(GlassTubeTheme.warning)
                VStack(alignment: .leading, spacing: 4) {
                    Text("This row couldn't be loaded.")
                        .font(GlassTubeTheme.Font.bodyEmphasis)
                    Text("YouTube didn't answer. The rest of Home is up to date.")
                        .font(.system(size: 24))
                        .foregroundStyle(GlassTubeTheme.secondaryText)
                }
                Spacer(minLength: 30)
                Button(action: retry) {
                    if isRetrying {
                        ProgressView()
                            .padding(.horizontal, 30)
                    } else {
                        Label("Try Again", systemImage: "arrow.clockwise")
                            .font(GlassTubeTheme.Font.bodyEmphasis)
                    }
                }
                .buttonStyle(.glass)
                .disabled(isRetrying)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 30)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 34))
            .padding(.horizontal, TVHomeRowView.horizontalInset)
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.homeFailedRow(kind.rawValue))
    }
}

// MARK: - Focused card

/// Home's: which video card has the focus (the page's backdrop follows it). A reference in the
/// environment, so the cards don't depend on a closure that changes at every update.
@MainActor
@Observable
final class HomeCardFocus {
    /// The focused video card's video (kept while the focus is on a Shorts card).
    var video: Video?
    /// The focus is in the rows, not in the featured area or the tab bar.
    var inRows = false

    func reset() {
        video = nil
        inRows = false
    }
}

extension EnvironmentValues {
    @Entry var homeCardFocus: HomeCardFocus?
}
