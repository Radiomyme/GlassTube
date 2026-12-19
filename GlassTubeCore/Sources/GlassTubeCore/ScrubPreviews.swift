import Foundation

/// Preview pictures while scrubbing. AVPlayer takes them from an HLS keyframe playlist, which
/// YouTube's manifests don't have. Each of its segments starts with a keyframe, so the playlist
/// of a small variant, marked as keyframes only, does the job.
///
/// AVPlayer asks for about a hundred of its segments at once. YouTube refuses every URL of a
/// `/player` response, for good, once they get about 100 requests within a second (tested
/// 2026-12-15), so the segments go through the app, which lets one start per `segmentInterval`.
public enum ScrubPreviews {
    /// The tallest variant used: larger ones load too slowly to keep up with scrubbing.
    public static let maximumHeight = 240
    /// Leaves most of YouTube's request allowance to the video and audio.
    public static let segmentInterval: Duration = .milliseconds(125)
    /// Query flag that marks a variant's playlist URL as the one for previews.
    private static let marker = "scrub-previews"
    /// Query flag that marks a preview segment's URL.
    private static let segmentMarker = "scrub-preview-segment"

    /// `multivariant` with a keyframe track made from its best small H.264 variant (every Apple TV
    /// decodes those). `scheme` is the one the playlist is requested with.
    public static func added(toMultivariant multivariant: String, scheme: String) -> String {
        guard !multivariant.contains("yt_live_broadcast") else { return multivariant }
        var lines = multivariant.components(separatedBy: "\n")
        var best: (height: Int, tag: String)?
        for (line, next) in zip(lines, lines.dropFirst()) {
            guard let match = line.firstMatch(of: /#EXT-X-STREAM-INF:.*CODECS="(avc1[^,"]*)/),
                let bandwidth = line.firstMatch(of: /[:,]BANDWIDTH=(\d+)/),
                let size = line.firstMatch(of: /RESOLUTION=(\d+x(\d+))/), let height = Int(size.2),
                height <= maximumHeight, height > best?.height ?? 0, next.hasPrefix("https://"),
                let uri = markedURI(next.trimmingCharacters(in: .whitespaces), flag: marker, scheme: scheme)
            else { continue }
            best = (
                height,
                "#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=\(bandwidth.1),CODECS=\"\(match.1)\",RESOLUTION=\(size.1),URI=\"\(uri)\""
            )
        }
        guard let best else { return multivariant }
        lines.insert(best.tag, at: 1)
        return lines.joined(separator: "\n")
    }

    /// `url` routed through `scheme` and tagged for preview segment pacing, preserving any
    /// existing query parameters (e.g. YouTube DASH `videoplayback?...` URLs) verbatim.
    public static func previewSegmentURL(for url: URL, scheme: String) -> URL? {
        markedURI(url.absoluteString, flag: segmentMarker, scheme: scheme).flatMap { URL(string: $0) }
    }

    /// The variant playlist a preview playlist URL is made from, or nil for any other URL.
    public static func variant(of url: URL) -> URL? {
        unmarkedURL(url, flag: marker)
    }

    /// The segment a preview segment URL stands for, or nil for any other URL.
    public static func segment(of url: URL) -> URL? {
        unmarkedURL(url, flag: segmentMarker)
    }

    /// A variant's playlist marked as keyframes only, which takes at least HLS version 4, with
    /// its segments requested with `scheme`.
    public static func keyframePlaylist(fromMedia playlist: String, scheme: String) -> String {
        playlist.components(separatedBy: "\n").flatMap { line -> [String] in
            if line.hasPrefix("https://"),
                let marked = markedURI(line, flag: segmentMarker, scheme: scheme)
            {
                return [marked]
            }
            guard line.hasPrefix("#EXT-X-VERSION:"), let version = Int(line.dropFirst("#EXT-X-VERSION:".count))
            else { return [line] }
            return ["#EXT-X-VERSION:\(max(version, 4))", "#EXT-X-I-FRAMES-ONLY"]
        }
        .joined(separator: "\n")
    }

    /// Appends `flag` via `?` or `&` without re-encoding existing signed query parameters.
    private static func markedURI(_ urlString: String, flag: String, scheme: String) -> String? {
        guard urlString.hasPrefix("https://") else { return nil }
        let separator = urlString.contains("?") ? "&" : "?"
        return scheme + urlString.dropFirst("https".count) + separator + flag
    }

    /// Strips a trailing `?\(flag)` or `&\(flag)` back to the exact original URL, or nil if absent.
    private static func unmarkedURL(_ url: URL, flag: String) -> URL? {
        let raw = url.absoluteString
        guard raw.hasSuffix("?\(flag)") || raw.hasSuffix("&\(flag)") else { return nil }
        return URL(string: String(raw.dropLast(flag.count + 1)))
    }
}
