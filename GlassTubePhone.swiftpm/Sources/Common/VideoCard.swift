import GlassTubeKit
import SwiftUI

/// A video in a Home row, or full width in a feed: thumbnail, then title, channel and views.
struct VideoCard: View {
    let video: Video
    /// Full width: a sharper thumbnail and a larger title.
    var large = false

    var body: some View {
        DeArrowBranded(video: video) { video in
            VStack(alignment: .leading, spacing: 8) {
                VideoThumbnail(video: video, maxPixelSize: large ? 1000 : 560)
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.shownTitle).font(large ? .headline : .subheadline.weight(.semibold)).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(video.channelTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if !video.metadataLine.isEmpty {
                        Text(video.metadataLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .contentShape(.rect)
        }
    }
}

/// A video in a list (search results, Up Next): thumbnail on the left, text on the right.
struct VideoListRow: View {
    let video: Video

    var body: some View {
        DeArrowBranded(video: video) { video in
            HStack(alignment: .top, spacing: 12) {
                VideoThumbnail(video: video, maxPixelSize: 400).frame(width: 168)
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.shownTitle).font(.subheadline.weight(.semibold)).lineLimit(3)
                        .multilineTextAlignment(.leading)
                    Text(video.channelTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if !video.metadataLine.isEmpty {
                        Text(video.metadataLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
    }
}

/// A Short in its row: the portrait thumbnail with the title over its foot. DeArrow's
/// thumbnails are landscape frames: a Short only takes its title.
struct ShortCard: View {
    let video: Video

    var body: some View {
        DeArrowBranded(video: video) { video in
            ThumbnailView(
                urls: [video.portraitThumbnailURL].compactMap { $0 } + video.thumbnailCandidates, maxPixelSize: 480
            )
            .aspectRatio(9 / 16, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                Text(video.shownTitle).font(.caption.weight(.semibold)).lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        .linearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(.rect(cornerRadius: PhoneTheme.cornerRadius))
            .contentShape(.rect)
        }
    }
}
