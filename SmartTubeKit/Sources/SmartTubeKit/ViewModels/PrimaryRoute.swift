import Foundation
import SmartTubeCore

/// How a load plays the answer it got for the video, its "primary" route.
///
/// The whole order of one load (`PlaybackViewModel.loadAsync`):
/// 1. The answer: the preload cache's, an in-flight prefetch's, or a new iOS request. After a
///    network block, the TV sign-in's adaptive formats (`adaptivePlayerInfoWithTVSignIn`).
/// 2. The Video Codec setting's VP9 or AV1 path (`tryTVPreferredCodecPlayback`), which reaches
///    above the 1080p of the H.264 HLS stream. After a network block it is the only way to play.
/// 3. This route, chosen from the answer by `choose(for:isVisionOSAnswer:)`.
/// 4. The fallback clients (`FallbackCascade`), when the route sends there or its stream fails.
enum PrimaryRoute: Equatable {
    /// Why the load goes straight to the fallback clients.
    enum CascadeReason: Equatable {
        /// iOS sent no stream URLs and the answer is VisionOS's: its H.264 stream needs the
        /// cascade's VisionOS handling (codec filter, user agent), which starts with it.
        case visionOSAnswer
        /// No HLS stream, only the 360p progressive file: AndroidVR's adaptive streams are
        /// tried before settling for it.
        case noHLSStream
    }

    /// YouTube's HLS master playlist as it is (`startRegularStream`).
    case regular(streamURL: URL)
    /// Adaptive files only, no HLS and no progressive file: compose them as an iOS answer
    /// (iOS adaptive files may be playable), then the fallback clients.
    case iOSAdaptiveComposition
    /// Straight to the fallback clients.
    case fallbackCascade(CascadeReason)
    /// An answer with nothing to play; the parser normally throws before this.
    case noStream

    static func choose(for info: PlayerInfo, isVisionOSAnswer: Bool) -> PrimaryRoute {
        if isVisionOSAnswer { return .fallbackCascade(.visionOSAnswer) }
        guard let streamURL = info.preferredStreamURL else {
            return info.formats.isEmpty ? .noStream : .iOSAdaptiveComposition
        }
        guard info.hlsURL != nil else { return .fallbackCascade(.noHLSStream) }
        return .regular(streamURL: streamURL)
    }
}

extension FallbackCascade {
    /// Whether a load whose request failed with `error` goes on to the fallback clients
    /// instead of showing the error.
    ///
    /// `signInRequired` and a bare HTTP 403 can come from a broken sign-in (Multilogin
    /// INVALID_TOKENS) even for public videos; the fallback clients ask without the token. Signed
    /// out, they are real: an age-restricted video gets the error at once. An iOS answer without
    /// stream URLs whose VisionOS stand-in failed too may still play from the other clients.
    static func startsAfterLoadError(_ error: any Error, signedIn: Bool) -> Bool {
        guard let apiError = error as? APIError else { return false }
        switch apiError {
        case .signInRequired, .httpError(403): return signedIn
        case .unavailable where apiError.isMissingStreamURLs: return true
        default: return false
        }
    }
}
