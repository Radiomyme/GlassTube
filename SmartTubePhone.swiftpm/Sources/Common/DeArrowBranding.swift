import SmartTubeKit
import SwiftUI

/// Shows `content` with the video's DeArrow title, and its DeArrow thumbnail time, filled in
/// as Settings › DeArrow ask; with DeArrow off, the video's own. Feeds don't carry DeArrow's
/// answers: each card looks its video up once it shows.
struct DeArrowBranded<Content: View>: View {
    let video: Video
    @ViewBuilder let content: (Video) -> Content
    @Environment(SettingsStore.self) private var store
    @State private var loaded: (videoId: String, branding: DeArrowService.BrandingInfo)?

    var body: some View {
        let enabled = store.settings.deArrowEnabled && !video.isPlaylistCard
        content(branded(enabled: enabled, thumbnails: enabled && store.settings.deArrowThumbnailsEnabled))
            .task(id: enabled ? video.id : nil) {
                guard enabled, let branding = await DeArrowBrandings.shared.branding(for: video.id) else { return }
                loaded = (video.id, branding)
            }
    }

    private func branded(enabled: Bool, thumbnails: Bool) -> Video {
        var branded = video
        let branding =
            loaded?.videoId == video.id ? loaded?.branding : DeArrowBrandings.shared.cached(video.id)
        branded.deArrowTitle = enabled ? branding?.title : nil
        branded.deArrowThumbnailTimestamp = thumbnails ? branding?.thumbnailTimestamp : nil
        return branded
    }
}

/// DeArrow's answers for the videos shown this session, so a card scrolled back into view
/// doesn't ask again. A failed lookup isn't kept: the card asks again next time.
@MainActor
final class DeArrowBrandings {
    static let shared = DeArrowBrandings()

    /// Past this many answers the cache starts over (a long session of scrolling).
    private static let limit = 2000

    private let service = DeArrowService()
    private var known: [String: DeArrowService.BrandingInfo] = [:]
    private var pending: [String: Task<DeArrowService.BrandingInfo?, Never>] = [:]

    func cached(_ videoId: String) -> DeArrowService.BrandingInfo? { known[videoId] }

    /// The video's DeArrow title and thumbnail time; one request per video however many cards ask.
    func branding(for videoId: String) async -> DeArrowService.BrandingInfo? {
        if let branding = known[videoId] { return branding }
        let service = service
        let task = pending[videoId] ?? Task { await service.fetchBranding(videoId: videoId) }
        pending[videoId] = task
        let branding = await task.value
        pending[videoId] = nil
        if let branding {
            if known.count >= Self.limit { known.removeAll() }
            known[videoId] = branding
        }
        return branding
    }
}

extension Video {
    /// The DeArrow thumbnail, when Settings › DeArrow Thumbnails filled in its time
    /// (`DeArrowBranded`). The server answers with no image until it has rendered the frame.
    var deArrowThumbnailURL: URL? {
        deArrowThumbnailTimestamp.flatMap { DeArrowService.thumbnailURL(videoId: id, timestamp: $0) }
    }
}
