import SmartTubeKit
import SwiftUI

/// A video's 16:9 thumbnail with its length (or LIVE) and how much of it was watched. The
/// DeArrow thumbnail comes first when `DeArrowBranded` filled in its time.
struct VideoThumbnail: View {
    let video: Video
    var maxPixelSize = 720

    var body: some View {
        ThumbnailView(
            urls: ([video.deArrowThumbnailURL].compactMap { $0 } + video.thumbnailCandidates).uniqued(),
            maxPixelSize: maxPixelSize
        )
        .aspectRatio(16 / 9, contentMode: .fit)
        .overlay(alignment: .bottomTrailing) { badge.padding(6) }
        .overlay(alignment: .bottom) { progress }
        .clipShape(.rect(cornerRadius: PhoneTheme.cornerRadius))
    }

    @ViewBuilder
    private var badge: some View {
        if video.isLive {
            Text("LIVE").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 2)
                .background(PhoneTheme.accent, in: .rect(cornerRadius: 4))
        } else if !video.formattedDuration.isEmpty {
            Text(video.formattedDuration).font(.caption2.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(.black.opacity(0.75), in: .rect(cornerRadius: 4))
        }
    }

    @ViewBuilder
    private var progress: some View {
        if let watched = video.watchProgress, watched > 0 {
            GeometryReader { proxy in
                Rectangle().fill(PhoneTheme.accent)
                    .frame(width: proxy.size.width * min(watched, 1), height: 3)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}
