import SmartTubeKit
import SwiftUI
import UIKit

/// The first of `urls` that loads, filling its frame; a gray box until then.
struct ThumbnailView: View {
    let urls: [URL]
    var maxPixelSize = 720
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: urls) { await load() }
    }

    private func load() async {
        if let cached = urls.lazy.compactMap({ ThumbnailLoader.shared.cachedImage($0, maxPixelSize: maxPixelSize) })
            .first
        {
            image = cached
            return
        }
        for url in urls {
            if let loaded = await ThumbnailLoader.shared.image(url, maxPixelSize: maxPixelSize) {
                image = loaded
                return
            }
        }
    }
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
