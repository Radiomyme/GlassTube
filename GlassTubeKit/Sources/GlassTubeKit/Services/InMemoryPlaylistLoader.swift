/// Serves app-generated HLS playlists (see `DASHToHLS`) to AVFoundation. The media segments
/// they list stay https:// byte ranges that AVPlayer fetches natively (AVAssetResourceLoader
/// cannot serve HLS segment data). The one exception is the scrub-preview track's segments:
/// they come here first only to wait their turn (`PreviewSegmentPacer`), then are redirected
/// to their https:// URL.

import AVFoundation
import Foundation
import GlassTubeCore

final class InMemoryPlaylistLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "ytlocalhls"

    /// Immutable after init.
    private let playlists: [String: Data]
    private let previewPacer = PreviewSegmentPacer()

    init(playlists: [String: String]) {
        self.playlists = playlists.mapValues { Data($0.utf8) }
    }

    /// The master playlist text (`master.m3u8`), for Stats for Nerds.
    var multivariantPlaylist: String? { playlists["master.m3u8"].flatMap { String(bytes: $0, encoding: .utf8) } }

    /// `ytlocalhls://playlist/<name>`
    static func url(for name: String) -> URL? {
        URL(string: "\(scheme)://playlist/\(name)")
    }

    func makeAsset(multivariantName: String) -> AVURLAsset? {
        guard let url = Self.url(for: multivariantName) else { return nil }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: .global(qos: .userInitiated))
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme else { return false }
        if let segment = Self.previewSegment(of: url) {
            previewPacer.enqueue(loadingRequest, segment: segment)
            return true
        }
        guard let data = playlists[url.lastPathComponent] else { return false }
        if let info = loadingRequest.contentInformationRequest {
            // UTI, not MIME — a MIME type here fails with CoreMediaErrorDomain -12881.
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = false
        }
        loadingRequest.dataRequest?.respond(with: data)
        loadingRequest.finishLoading()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        previewPacer.cancel(loadingRequest)
    }

    /// The `https://` scrub-preview segment a `ytlocalhls://<cdn host>/…` URL stands for, or nil
    /// for a playlist (`ytlocalhls://playlist/<name>`). The URL is rebuilt as text so the signed
    /// query is kept byte for byte.
    private static func previewSegment(of url: URL) -> URL? {
        guard url.host != "playlist",
            let httpsURL = URL(string: "https" + url.absoluteString.dropFirst(scheme.count))
        else { return nil }
        return ScrubPreviews.segment(of: httpsURL)
    }
}
