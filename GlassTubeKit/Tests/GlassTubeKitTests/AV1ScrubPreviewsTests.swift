import Foundation
import Testing

@testable import GlassTubeCore
@testable import GlassTubeKit

@Suite("AV1 scrub previews")
struct AV1ScrubPreviewsTests {

    private func sampleIndex() -> DASHSegmentIndex {
        DASHSegmentIndex(
            initLength: 700,
            segments: [
                .init(offset: 700, length: 4000, duration: 5.0),
                .init(offset: 4700, length: 5000, duration: 5.0),
            ])
    }

    @Test("av1MediaPlaylists builds keyframe preview playlist and track when 240p H.264 index is available")
    func buildsKeyframeTrack() async throws {
        let av1URL = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=401&expire=1"))
        let audioURL = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=140&expire=1"))
        let h264URL = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=133&expire=1"))
        let av1Format = VideoFormat(
            label: "2160p", width: 3840, height: 2160, fps: 30,
            mimeType: #"video/mp4; codecs="av01.0.12M.08""#, url: av1URL, bitrate: 15_000_000)
        let previewFormat = VideoFormat(
            label: "240p", width: 426, height: 240, fps: 30,
            mimeType: #"video/mp4; codecs="avc1.4D4015""#, url: h264URL, bitrate: 250_000)
        let index = sampleIndex()

        let (playlists, variants, keyframeTrack) = await PlaybackViewModel.av1MediaPlaylists(
            ladder: [av1Format], audioURL: audioURL, audioIndex: index, previewFormat: previewFormat,
            indexes: [av1URL: index, audioURL: index, h264URL: index])

        #expect(variants.count == 1)
        let track = try #require(keyframeTrack)
        #expect(track.uri == "previews.m3u8")
        #expect(track.width == 426)
        #expect(track.height == 240)
        #expect(track.codecs == "avc1.4D4015")
        let previewsPlaylist = try #require(playlists["previews.m3u8"])
        #expect(previewsPlaylist.contains("#EXT-X-I-FRAMES-ONLY"))
        #expect(previewsPlaylist.contains(#"#EXT-X-MAP:URI="\#(h264URL.absoluteString)",BYTERANGE="700@0""#))
        #expect(
            previewsPlaylist.contains(
                "ytlocalhls://rr1.googlevideo.com/videoplayback?itag=133&expire=1&scrub-preview-segment"))

        let multivariant = DASHToHLS.multivariantPlaylist(
            variants: variants, audioURI: "audio.m3u8", audioCodec: "mp4a.40.2",
            audioPeakBitrate: index.peakBitrate, audioAverageBitrate: index.averageBitrate,
            keyframeTrack: track)
        #expect(
            multivariant.contains(
                #"#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=\#(track.peakBitrate),CODECS="avc1.4D4015",RESOLUTION=426x240,URI="previews.m3u8""#
            ))

        let loader = InMemoryPlaylistLoader(playlists: playlists.merging(["master.m3u8": multivariant]) { $1 })
        #expect(loader.makeAsset(multivariantName: "master.m3u8") != nil)
    }

    @Test("av1MediaPlaylists still builds video and audio playlists when preview index is missing")
    func missingPreviewIndexFallsBackGracefully() async throws {
        let av1URL = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=401"))
        let audioURL = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=140"))
        let h264URL = try #require(URL(string: "https://rr1.googlevideo.com/videoplayback?itag=133"))
        let av1Format = VideoFormat(
            label: "2160p", width: 3840, height: 2160, fps: 30,
            mimeType: #"video/mp4; codecs="av01.0.12M.08""#, url: av1URL, bitrate: 15_000_000)
        let previewFormat = VideoFormat(
            label: "240p", width: 426, height: 240, fps: 30,
            mimeType: #"video/mp4; codecs="avc1.4D4015""#, url: h264URL, bitrate: 250_000)
        let index = sampleIndex()

        let (playlists, variants, keyframeTrack) = await PlaybackViewModel.av1MediaPlaylists(
            ladder: [av1Format], audioURL: audioURL, audioIndex: index, previewFormat: previewFormat,
            indexes: [av1URL: index, audioURL: index])

        #expect(variants.count == 1)
        #expect(keyframeTrack == nil)
        #expect(playlists["previews.m3u8"] == nil)
        #expect(playlists["video2160.m3u8"] != nil)
    }
}
