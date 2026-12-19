import Foundation
import Testing

@testable import GlassTubeCore
@testable import GlassTubeKit

@Suite("Primary route and fallback decisions")
struct PrimaryRouteTests {
    private static let hls = URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/master.m3u8")!
    private static let muxedType = #"video/mp4; codecs="avc1.42001E, mp4a.40.2""#
    private static let adaptiveType = #"video/mp4; codecs="avc1.4d401f""#

    private static func info(hls: URL? = nil, formats: [VideoFormat] = []) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: "v", title: "T", channelTitle: "C"), formats: formats, hlsURL: hls, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
    }

    private static func format(_ mimeType: String, url: String) -> VideoFormat {
        VideoFormat(label: "720p", width: 1280, height: 720, fps: 30, mimeType: mimeType, url: URL(string: url))
    }

    // MARK: PrimaryRoute

    @Test("an HLS answer plays as it is")
    func hlsPlaysRegular() {
        #expect(
            PrimaryRoute.choose(for: Self.info(hls: Self.hls), isVisionOSAnswer: false) == .regular(streamURL: Self.hls)
        )
    }

    @Test("VisionOS's stand-in answer goes to the cascade, even with an HLS stream")
    func visionOSAnswerGoesToCascade() {
        #expect(
            PrimaryRoute.choose(for: Self.info(hls: Self.hls), isVisionOSAnswer: true)
                == .fallbackCascade(.visionOSAnswer))
    }

    @Test("a progressive file without HLS goes to the cascade for adaptive quality first")
    func muxedOnlyGoesToCascade() {
        let info = Self.info(formats: [Self.format(Self.muxedType, url: "https://r.googlevideo.com/v?itag=18")])
        #expect(PrimaryRoute.choose(for: info, isVisionOSAnswer: false) == .fallbackCascade(.noHLSStream))
    }

    @Test("adaptive files only are composed as an iOS answer")
    func adaptiveOnlyIsComposed() {
        let info = Self.info(formats: [Self.format(Self.adaptiveType, url: "https://r.googlevideo.com/v?itag=136")])
        #expect(PrimaryRoute.choose(for: info, isVisionOSAnswer: false) == .iOSAdaptiveComposition)
    }

    @Test("an answer without formats has no stream")
    func emptyAnswerHasNoStream() {
        #expect(PrimaryRoute.choose(for: Self.info(), isVisionOSAnswer: false) == .noStream)
    }

    // MARK: FallbackCascade.startsAfterLoadError

    @Test("sign-in and HTTP 403 errors reach the fallback clients only when signed in")
    func authErrorsDependOnSignIn() {
        for error in [APIError.signInRequired, APIError.httpError(403)] {
            #expect(FallbackCascade.startsAfterLoadError(error, signedIn: true))
            #expect(!FallbackCascade.startsAfterLoadError(error, signedIn: false))
        }
    }

    @Test("an answer without stream URLs reaches the fallback clients")
    func missingStreamURLsFallBack() {
        #expect(FallbackCascade.startsAfterLoadError(APIError.missingStreamURLs, signedIn: false))
    }

    @Test("other errors are shown")
    func otherErrorsAreShown() {
        #expect(!FallbackCascade.startsAfterLoadError(APIError.unavailable("Private video"), signedIn: true))
        #expect(!FallbackCascade.startsAfterLoadError(APIError.httpError(500), signedIn: true))
        #expect(!FallbackCascade.startsAfterLoadError(URLError(.timedOut), signedIn: true))
    }

    // MARK: AdaptiveComposition

    @Test("plain adaptive URLs are composed")
    func plainIsAttempted() {
        let info = Self.info(formats: [Self.format(Self.adaptiveType, url: "https://r.googlevideo.com/v?itag=136")])
        #expect(AdaptiveComposition.check(info, exemptFromRqh: false) == .attempt)
    }

    @Test("SABR URLs are skipped, even for an rqh-exempt client")
    func sabrIsSkipped() {
        let info = Self.info(formats: [
            Self.format(Self.adaptiveType, url: "https://r.googlevideo.com/v?itag=136&c=TVHTML5&rqh=1")
        ])
        #expect(AdaptiveComposition.check(info, exemptFromRqh: true) == .skipSABR)
    }

    @Test("rqh=1 URLs are skipped unless the client is exempt")
    func rqhDependsOnExemption() {
        let info = Self.info(formats: [
            Self.format(Self.adaptiveType, url: "https://r.googlevideo.com/v?itag=136&rqh=1")
        ])
        #expect(AdaptiveComposition.check(info, exemptFromRqh: false) == .skipRqh)
        #expect(AdaptiveComposition.check(info, exemptFromRqh: true) == .attemptDespiteRqh)
    }
}
