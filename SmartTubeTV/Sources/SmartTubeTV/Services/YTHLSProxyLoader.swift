/// Serves the HLS playlists of the native HLS path through URLSession so they are fetched
/// with the playback User-Agent and the youtube.com origin, which
/// AVURLAssetHTTPHeaderFieldsKey does not reliably pass through CoreMedia's HLS stack.
/// On the way it filters the multivariant playlist to the allowed codecs and height, keeps
/// the original-audio variants, adds the scrub-preview track and fills in missing segment
/// durations. Media segments are not proxied: AVPlayer fetches them itself, the preview track's
/// once their turn comes (`ScrubPreviews`).

import AVFoundation
import Foundation
import SmartTubeCore
import os.log

private let proxyScheme = "ytwebhls"
private let proxyLog = Logger(subsystem: appSubsystem, category: "HLSProxy")

// MARK: - URL scheme helpers

extension URL {
    var proxyURL: URL? {
        guard var c = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = proxyScheme
        return c.url
    }
    var realURL: URL? {
        guard scheme == proxyScheme,
            var c = URLComponents(url: self, resolvingAgainstBaseURL: false)
        else { return nil }
        c.scheme = "https"
        return c.url
    }
}

// MARK: - YTHLSProxyLoader

/// `AVAssetResourceLoaderDelegate` that forwards every proxied HLS request through
/// `URLSession.shared` with the playback User-Agent header.
/// Holds a strong reference to itself via the asset to keep it alive.
final class YTHLSProxyLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let ua: String
    /// Optional compatibility filter applied to master manifests before URI rewriting.
    /// The filter runs only when `allowedVideoCodecs` is set; `maximumVideoHeight` is optional.
    let maximumVideoHeight: Int?
    let allowedVideoCodecs: [String]?
    private let lock = NSLock()
    private var _lastMultivariantManifest: String?
    /// The master manifest as handed to AVFoundation (after filtering) — Stats for Nerds
    /// maps the selected variant's bandwidth back to its codec and VIDEO-RANGE.
    var lastMultivariantManifest: String? { lock.withLock { _lastMultivariantManifest } }
    private var activeTasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private let previewPacer = PreviewSegmentPacer()

    init(
        ua: String,
        maximumVideoHeight: Int? = nil,
        allowedVideoCodecs: [String]? = nil
    ) {
        self.ua = ua
        self.maximumVideoHeight = maximumVideoHeight
        self.allowedVideoCodecs = allowedVideoCodecs
    }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let proxyURL = loadingRequest.request.url,
            let realURL = proxyURL.realURL
        else {
            proxyLog.error("[HLSProxy] unexpected scheme: \(loadingRequest.request.url?.scheme ?? "nil")")
            return false
        }
        if let segment = ScrubPreviews.segment(of: realURL) {
            previewPacer.enqueue(loadingRequest, segment: segment)
            return true
        }
        proxyLog.notice("[HLSProxy] GET \(realURL.logDescription, privacy: .public)")
        let key = ObjectIdentifier(loadingRequest)
        // Holds the loader until the request is answered: a released loader left AVPlayer
        // waiting for an answer that never came.
        let task = URLSession.shared.dataTask(with: upstreamRequest(for: realURL)) { data, response, error in
            defer { self.lock.withLock { _ = self.activeTasks.removeValue(forKey: key) } }
            guard !loadingRequest.isCancelled else { return }
            if let error {
                proxyLog.error("[HLSProxy] URLSession error: \(error.localizedDescription)")
                loadingRequest.finishLoading(with: error)
                return
            }
            guard let response = response as? HTTPURLResponse, let data else {
                loadingRequest.finishLoading(with: NSError(domain: "YTHLSProxy", code: -1))
                return
            }
            self.answer(loadingRequest, with: data, response: response, from: realURL)
        }
        lock.withLock { activeTasks[key] = task }
        task.resume()
        return true
    }

    /// The request for `url` (a playlist, or the preview track's variant playlist instead of
    /// its keyframe one) with the playback User-Agent. googlevideo.com requests, manifests and
    /// segments alike, also carry a youtube.com Origin and Referer, which the CDN wants for a
    /// cross-origin request, and the shared youtube.com cookies, if any.
    private func upstreamRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: ScrubPreviews.variant(of: url) ?? url, timeoutInterval: 30)
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        guard let host = url.host, host.contains("googlevideo.com") else { return request }
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        let cookies = HTTPCookieStorage.shared.cookies(for: URL(string: "https://www.youtube.com")!) ?? []
        if !cookies.isEmpty {
            request.setValue(
                cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
            let googlevideoCount = cookies.filter { $0.domain.contains("googlevideo") }.count
            proxyLog.notice(
                "[HLSProxy] attaching \(cookies.count) cookies (\(googlevideoCount) googlevideo) to segment request")
        }
        return request
    }

    /// Answers `loadingRequest` with the upstream answer for `url`: an HTTP error as a URL
    /// error (a 403 reaches the 403 recovery), a playlist rewritten for AVPlayer, anything else
    /// as it came.
    private func answer(
        _ loadingRequest: AVAssetResourceLoadingRequest, with data: Data, response: HTTPURLResponse, from url: URL
    ) {
        proxyLog.notice("[HLSProxy] \(url.lastPathComponent) HTTP=\(response.statusCode) bytes=\(data.count)")
        // The body is logged to diagnose CDN rejections (n challenge, auth…).
        if Self.finishedWithUpstreamError(loadingRequest, response: response, body: data) { return }
        let contentType = response.value(forHTTPHeaderField: "Content-Type")
        // Segment URLs embed "/playlist/index.m3u8/": the MIME type is tested first, then
        // whether the last path component ends in m3u8.
        let isPlaylist =
            contentType?.lowercased().contains("mpegurl") == true || url.pathExtension.lowercased() == "m3u8"
            || url.lastPathComponent.lowercased() == "index.m3u8"
        proxyLog.notice("[HLSProxy] Content-Type=\(contentType ?? "nil") isPlaylist=\(isPlaylist)")
        var body = data
        if isPlaylist, let text = String(data: data, encoding: .utf8) {
            body = servedPlaylist(text, from: url).data(using: .utf8) ?? data
        }
        // Set once the body is final, so the length is right.
        if let info = loadingRequest.contentInformationRequest {
            let uti = Self.uniformType(isPlaylist: isPlaylist, contentType: contentType)
            info.contentType = uti
            info.contentLength = Int64(body.count)
            info.isByteRangeAccessSupported = false
            proxyLog.notice("[HLSProxy] contentInfo: UTI=\(uti) length=\(body.count)")
        }
        loadingRequest.dataRequest?.respond(with: body)
        loadingRequest.finishLoading()
    }

    /// The content type AVFoundation wants: a UTI, not a MIME type (else -12881). YouTube's
    /// fragmented MP4 HLS segments come as video/mp4; anything else is taken for MPEG-2 TS.
    private static func uniformType(isPlaylist: Bool, contentType: String?) -> String {
        let mime = contentType?.lowercased() ?? ""
        if isPlaylist { return "public.m3u-playlist" }
        if mime.contains("mp4") || mime.contains("mpeg-4") { return "public.mpeg-4" }
        return "public.mpeg-2-transport-stream"
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        let task = lock.withLock { activeTasks.removeValue(forKey: key) }
        previewPacer.cancel(loadingRequest)
        task?.cancel()
    }

    // MARK: Playlist rewriting

    /// `playlist` as AVPlayer gets it, with the scrub-preview track in the multivariant one.
    private func servedPlaylist(_ playlist: String, from url: URL) -> String {
        let withPreviews = ScrubPreviews.added(toMultivariant: playlist, scheme: proxyScheme)
        let rerouted = StreamHosts.shared.reroute(playlist: rewritePlaylist(withPreviews))
        guard ScrubPreviews.variant(of: url) != nil else { return rerouted }
        return ScrubPreviews.keyframePlaylist(fromMedia: rerouted, scheme: proxyScheme)
    }

    /// `m3u8` for AVPlayer. A multivariant playlist is filtered to the allowed codecs and
    /// height, remembered for Stats for Nerds, routed through this proxy and cut down to its
    /// original-audio variants. A media playlist without `#EXTINF` gets its segment durations.
    /// Internal for tests.
    func rewritePlaylist(_ m3u8: String) -> String {
        guard m3u8.contains("#EXT-X-STREAM-INF") || m3u8.contains("#EXT-X-MEDIA:") else {
            // Per-quality playlists sometimes lack #EXTINF, which AVPlayer refuses (-12881).
            // Not masters, which lack it too: their URLs would become fake segments (-12642).
            return m3u8.contains("#EXTINF") ? m3u8 : Self.addingSegmentDurations(to: m3u8)
        }
        var text = m3u8
        if let allowedVideoCodecs {
            text = filterHLSMasterManifest(
                text, maximumHeight: maximumVideoHeight, allowedVideoCodecs: allowedVideoCodecs)
            proxyLog.notice(
                "[HLSProxy] filtered master to \(allowedVideoCodecs, privacy: .public) <= \(self.maximumVideoHeight.map { "\($0)p" } ?? "any", privacy: .public)"
            )
        }
        let servedManifest = text
        lock.withLock { _lastMultivariantManifest = servedManifest }
        return Self.keepingOriginalAudioVariants(of: Self.proxyingRenditionsAndVariants(of: text))
    }

    /// A media playlist with an `#EXTINF` before each segment, its duration read from the
    /// segment URL's `/len/{ms}/` (4 s without one), and the header tags and end list it needs.
    static func addingSegmentDurations(to playlist: String) -> String {
        var lines: [String] = []
        var longest: Double = 4
        var segmentCount = 0
        var hasEndList = false
        var targetDurationIndex: Int?
        for line in playlist.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "#EXTM3U" {
                lines.append(line)
                targetDurationIndex = lines.count
                lines += ["", "#EXT-X-VERSION:3", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-ALLOW-CACHE:NO"]
            } else if trimmed.isEmpty || trimmed.hasPrefix("#") {
                if trimmed == "#EXT-X-ENDLIST" { hasEndList = true }
                lines.append(line)
            } else {
                let duration = segmentDuration(in: trimmed) ?? 4
                longest = max(longest, duration)
                lines += ["#EXTINF:\(String(format: "%.6f", duration)),", line]
                segmentCount += 1
            }
        }
        if !hasEndList { lines.append("#EXT-X-ENDLIST") }
        let targetDuration = Int(ceil(longest))
        if let targetDurationIndex { lines[targetDurationIndex] = "#EXT-X-TARGETDURATION:\(targetDuration)" }
        proxyLog.notice(
            "[HLSProxy] synthesized #EXTINF for \(segmentCount) segments; targetDuration=\(targetDuration)s")
        return lines.joined(separator: "\n")
    }

    /// The `/len/{ms}/` of a segment URL, in seconds.
    private static func segmentDuration(in url: String) -> Double? {
        guard let lenStart = url.range(of: "/len/") else { return nil }
        let after = url[lenStart.upperBound...]
        guard let lenEnd = after.firstIndex(of: "/"), let ms = Double(after[..<lenEnd]), ms > 0 else { return nil }
        return ms / 1000
    }

    /// The multivariant playlist with its audio renditions and variant playlists routed
    /// through this proxy, which sends the desktop-Safari User-Agent: manifest.googlevideo.com
    /// refuses AVFoundation's own (403), which leaves loadMediaSelectionGroup empty and the
    /// audio language menu missing. The segments inside stay https:// and AVPlayer fetches
    /// them itself: binary media can't go through AVAssetResourceLoaderDelegate (-12881).
    static func proxyingRenditionsAndVariants(of playlist: String) -> String {
        let lines = playlist.components(separatedBy: "\n")
        if let sample = lines.first(where: { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }) {
            proxyLog.notice("[HLSProxy] first AUDIO EXT-X-MEDIA sample: \(sample.prefix(300))")
        }
        var renditionCount = 0
        var variantCount = 0
        let rewritten = lines.map { line -> String in
            if line.hasPrefix("#EXT-X-MEDIA:") {
                for (https, proxied) in [
                    ("URI=\"https://", "URI=\"\(proxyScheme)://"), ("URI=https://", "URI=\(proxyScheme)://"),
                ]
                where line.contains(https) {
                    renditionCount += 1
                    return line.replacingOccurrences(of: https, with: proxied)
                }
                return line
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), trimmed.hasPrefix("https://") else { return line }
            variantCount += 1
            return trimmed.replacingOccurrences(of: "https://", with: "\(proxyScheme)://")
        }
        guard renditionCount > 0 || variantCount > 0 else {
            let mediaCount = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") }.count
            proxyLog.notice(
                "[HLSProxy] 0 #EXT-X-MEDIA URIs rewritten; total EXT-X-MEDIA lines=\(mediaCount); checking YT-EXT-AUDIO-CONTENT-ID variants"
            )
            return playlist
        }
        proxyLog.notice(
            "[HLSProxy] rewrote \(renditionCount) #EXT-X-MEDIA + \(variantCount) variant URIs to \(proxyScheme)://")
        return rewritten.joined(separator: "\n")
    }

    /// The multivariant playlist without its dubbed variants (those with a
    /// YT-EXT-AUDIO-CONTENT-ID), or unchanged when that would leave none, so AVPlayer can
    /// always load it.
    static func keepingOriginalAudioVariants(of playlist: String) -> String {
        let lines = playlist.components(separatedBy: "\n")
        var kept: [String] = []
        var keepsNextURI: Bool?
        var keptCount = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
                keepsNextURI = !trimmed.contains("YT-EXT-AUDIO-CONTENT-ID=")
                if keepsNextURI == true { kept.append(line) }
            } else if let keeps = keepsNextURI, !trimmed.isEmpty, !trimmed.hasPrefix("#") {
                if keeps {
                    kept.append(line)
                    keptCount += 1
                }
                keepsNextURI = nil
            } else {
                kept.append(line)
            }
        }
        guard keptCount > 0 else {
            if lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#EXT-X-STREAM-INF:") }) {
                proxyLog.notice(
                    "[HLSProxy] language filter: lang=original matched 0 variants — serving unfiltered manifest")
            }
            return playlist
        }
        proxyLog.notice("[HLSProxy] language filter: lang=original kept \(keptCount) variant(s)")
        return kept.joined(separator: "\n")
    }
}

extension YTHLSProxyLoader {
    /// Finishes `loadingRequest` with a URL error when `response` is an HTTP error, logging
    /// the start of its body. Returns `false` (and does nothing) for a response to serve.
    fileprivate static func finishedWithUpstreamError(
        _ loadingRequest: AVAssetResourceLoadingRequest, response: HTTPURLResponse, body: Data
    ) -> Bool {
        guard let upstreamError = hlsProxyUpstreamError(statusCode: response.statusCode) else { return false }
        let errBody = String(bytes: body.prefix(300), encoding: .utf8) ?? "<binary>"
        proxyLog.error("[HLSProxy] ERROR body: \(errBody as NSString)")
        loadingRequest.finishLoading(with: upstreamError)
        return true
    }
}
