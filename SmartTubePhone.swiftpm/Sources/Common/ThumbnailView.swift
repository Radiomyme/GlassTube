import SmartTubeKit
import SwiftUI
import UIKit

/// The first of `urls` that loads, filling its frame; a gray box until then. The picture shown
/// stays while the new `urls` still hold its URL (a DeArrow one put first); a card that now
/// shows another video goes gray at once instead of keeping the old video's picture.
struct ThumbnailView: View {
    let urls: [URL]
    var maxPixelSize = 720
    @State private var shown: (url: URL, image: UIImage)?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let shown, urls.contains(shown.url) {
                    Image(uiImage: shown.image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: urls) { await load() }
    }

    /// Shows a decoded picture of the list at once, then tries the URLs before it (a sharper or
    /// DeArrow one) in order, except those that failed in the last `retryDelay`.
    private func load() async {
        let loader = ThumbnailLoader.shared
        var candidates = urls[...]
        if let index = urls.firstIndex(where: { loader.cachedImage($0, maxPixelSize: maxPixelSize) != nil }),
            let cached = loader.cachedImage(urls[index], maxPixelSize: maxPixelSize)
        {
            shown = (urls[index], cached)
            let now = ContinuousClock.now
            candidates = urls[..<index].filter { Self.failed[$0].map { now - $0 > Self.retryDelay } ?? true }[...]
        }
        for url in candidates {
            if let loaded = await loader.image(url, maxPixelSize: maxPixelSize) {
                shown = (url, loaded)
                return
            }
            guard !Task.isCancelled else { return }
            Self.failed[url] = .now
        }
    }

    /// When URLs last failed to load: not asked again for a while when a later one shows. Not
    /// for good: DeArrow answers with no image until it has rendered the frame it was asked for.
    @MainActor private static var failed: [URL: ContinuousClock.Instant] = [:]
    private static let retryDelay: Duration = .seconds(60)
}

extension Video {
    /// The landscape thumbnail, then YouTube's fixed-size ones in case it fails.
    var thumbnailCandidates: [URL] {
        ([thumbnailURL].compactMap { $0 } + thumbnailFallbackURLs).uniqued()
    }

    /// The DeArrow title when there is one.
    var shownTitle: String { deArrowTitle ?? title }

    /// "1.2M views · 3 days ago", in the device's language.
    var metadataLine: String {
        [localizedViewCount, localizedAge ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
