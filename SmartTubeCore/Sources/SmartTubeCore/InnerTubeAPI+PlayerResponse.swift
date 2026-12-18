import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - The /player response
//
// Every client's `/player` answer is read here: its playability, formats, HLS and DASH
// manifests, captions, tracking URLs, end cards, and the keywords and category.

extension InnerTubeAPI {

    /// The playable answer in a `/player` response. Throws the reason a video doesn't play
    /// (`unplayableError`), `unavailable` without any stream, and `missingStreamURLs` when no
    /// stream has a URL (SABR only, or ciphered ones unless `acceptsSignatureCipher`), so the
    /// caller's fallback runs rather than a confusing "No stream URL".
    nonisolated func parsePlayerInfo(
        from json: [String: Any], videoId: String, acceptsSignatureCipher: Bool = false
    ) throws -> PlayerInfo {
        let streamingData = json["streamingData"] as? [String: Any]
        try checkPlayability(json["playabilityStatus"] as? [String: Any], of: streamingData, videoId: videoId)

        let muxed = streamingData?["formats"] as? [[String: Any]]
        let adaptive = streamingData?["adaptiveFormats"] as? [[String: Any]] ?? []
        if let muxed { Self.logMuxedFormats(muxed, videoId: videoId) }
        // A multi-language upload repeats each itag for every language, each with its own URL.
        var seen = Set<String>()
        let formats = ((muxed ?? []) + adaptive).compactMap(Self.videoFormat(from:))
            .filter { seen.insert($0.deduplicationKey).inserted }
        let hlsURL = (streamingData?["hlsManifestUrl"] as? String).flatMap { URL(string: $0) }
        let dashURL = (streamingData?["dashManifestUrl"] as? String).flatMap { URL(string: $0) }
        Self.logStreams(
            of: streamingData, adaptive: adaptive, formatCount: formats.count, hls: hlsURL != nil, dash: dashURL != nil,
            videoId: videoId)

        let captionTracks = captionTracks(in: json)
        tubeLog.notice("parsePlayerInfo: captionTracks=\(captionTracks.count, privacy: .public)")
        let trackingURLs = Self.playbackTrackingURLs(in: json)

        guard hlsURL != nil || !formats.isEmpty else {
            throw APIError.unavailable("This video is unavailable")
        }
        let hasAnyURL =
            hlsURL != nil || formats.contains { $0.url != nil || acceptsSignatureCipher && $0.signatureCipher != nil }
        guard hasAnyURL else {
            tubeLog.error("❌ parsePlayerInfo: streamingData present but all format URLs are nil (SABR only or cipher)")
            throw APIError.missingStreamURLs
        }
        let endCards = parseEndCards(from: json)
        tubeLog.notice("parsePlayerInfo: endCards=\(endCards.count, privacy: .public)")
        return PlayerInfo(
            video: Self.video(from: json["videoDetails"] as? [String: Any], id: videoId), formats: formats,
            hlsURL: hlsURL, dashURL: dashURL, captionTracks: captionTracks, trackingURLs: trackingURLs,
            endCards: endCards, signals: Self.signals(from: json))
    }

    /// The keywords and category of the answer, for the local genre guess. Logs whether this
    /// client sends them (unverified for every client; the guess works without them).
    nonisolated static func signals(from json: [String: Any]) -> ContentSignals {
        let keywords = ((json["videoDetails"] as? [String: Any])?["keywords"] as? [String] ?? [])
            .prefix(ContentSignals.maxKeywords)
        let microformat = (json["microformat"] as? [String: Any])?["playerMicroformatRenderer"] as? [String: Any]
        let category = (microformat?["category"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        tubeLog.debug(
            "parsePlayerInfo: keywords=\(keywords.count, privacy: .public) category=\(category != nil, privacy: .public)"
        )
        return ContentSignals(keywords: Array(keywords), category: category)
    }

    /// Throws for a video that definitely doesn't play (no streaming data, status not OK), so
    /// callers don't spend related-video and SponsorBlock fetches on it. Mirrors Android's
    /// playabilityStatus check.
    nonisolated private func checkPlayability(
        _ playability: [String: Any]?, of streamingData: [String: Any]?, videoId: String
    ) throws {
        let status = playability?["status"] as? String ?? "unknown"
        let reason =
            playability?["reason"] as? String
            ?? (playability?["errorScreen"] as? [String: Any])
            .flatMap { ($0["playerErrorMessageRenderer"] as? [String: Any])?["subreason"] as? [String: Any] }
            .flatMap { extractText($0) }
        tubeLog.notice(
            "parsePlayerInfo id=\(videoId, privacy: .public) playability=\(status, privacy: .public) reason=\(reason ?? "nil", privacy: .public) hasStreamingData=\(streamingData != nil, privacy: .public)"
        )
        guard streamingData == nil, status != "OK" else { return }
        let shownReason = reason ?? "This video is unavailable (\(status))"
        tubeLog.error("❌ parsePlayerInfo: unplayable — \(shownReason, privacy: .public)")
        throw Self.unplayableError(status: status, reason: shownReason)
    }

    /// Classifies a `/player` response that has no streams.
    /// - "Sign in to confirm you're not a bot" is YouTube's bot check on the network, sent as
    ///   `LOGIN_REQUIRED`. It must become `ipBlocked`, checked before the sign-in rules: as
    ///   `signInRequired` it skipped the blocked-network short-circuit, and opening one video
    ///   sent ~40 `/player` requests from the blocked IP.
    /// - Sign-in / age-gate next, so the caller shows "Sign In" not "Try Again".
    /// - Other IP-block wording (VPN, proxy, …), then generic unavailable.
    static func unplayableError(status: String, reason: String) -> APIError {
        let lower = reason.lowercased()
        if lower.contains("not a bot") {
            return .ipBlocked(reason)
        }
        let signInStatuses: Set<String> = ["LOGIN_REQUIRED", "AGE_VERIFICATION_REQUIRED", "AGE_CHECK_REQUIRED"]
        if signInStatuses.contains(status) {
            return .signInRequired
        }
        let signInKeywords = ["sign in", "age-restricted", "age restricted", "18+", "age verification"]
        if signInKeywords.contains(where: { lower.contains($0) }) {
            return .signInRequired
        }
        let ipBlockKeywords = ["your ip", "ip address", "vpn", "proxy", "sign in to confirm"]
        if ipBlockKeywords.contains(where: { lower.contains($0) }) || mentionsBot(lower) {
            return .ipBlocked(reason)
        }
        return .unavailable(reason)
    }

    /// The video in `videoDetails`: title, channel, description, thumbnail, length, views, live.
    nonisolated private static func video(from details: [String: Any]?, id: String) -> Video {
        let thumbnails = (details?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        return Video(
            id: id,
            title: details?["title"] as? String ?? "",
            channelTitle: details?["author"] as? String ?? "",
            channelId: details?["channelId"] as? String,
            description: details?["shortDescription"] as? String,
            thumbnailURL: thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) },
            duration: (details?["lengthSeconds"] as? String).flatMap { Double($0) },
            viewCount: (details?["viewCount"] as? String).flatMap { Int($0) },
            isLive: details?["isLiveContent"] as? Bool ?? false
        )
    }

    /// One entry of `formats` or `adaptiveFormats`, nil without an itag.
    nonisolated private static func videoFormat(from entry: [String: Any]) -> VideoFormat? {
        guard entry["itag"] is Int else { return nil }
        let url = (entry["url"] as? String).flatMap { URL(string: $0) }
        let quality = entry["qualityLabel"] as? String ?? entry["quality"] as? String ?? "unknown"
        var height = entry["height"] as? Int ?? 0
        // SABR adaptive formats (TV auth) often omit the height though their label has it
        // ("720p60"): deduplicatedVideoFormats needs a height.
        if height == 0 { height = Int(quality.prefix { $0.isNumber }) ?? 0 }
        return VideoFormat(
            label: quality, width: entry["width"] as? Int ?? 0, height: height, fps: entry["fps"] as? Int ?? 30,
            mimeType: entry["mimeType"] as? String ?? "", url: url, bitrate: entry["bitrate"] as? Int,
            isOriginalAudio: isOriginalAudio(format: entry),
            signatureCipher: url == nil ? SignatureCipher(format: entry) : nil)
    }

    /// Logs every muxed (video and audio) format, to tell why only 360p plays.
    nonisolated private static func logMuxedFormats(_ muxed: [[String: Any]], videoId: String) {
        let summary = muxed.compactMap { entry -> String? in
            guard let itag = entry["itag"] as? Int else { return nil }
            let quality = entry["qualityLabel"] as? String ?? entry["quality"] as? String ?? "?"
            let bitrate = (entry["bitrate"] as? Int).map { "\($0 / 1000)kbps" } ?? "?"
            return "itag=\(itag) \(quality) \(bitrate) \(entry["url"] is String ? "url=yes" : "url=no")"
        }.joined(separator: "; ")
        tubeLog.notice(
            "muxedFormats for \(videoId, privacy: .public): [\(summary.isEmpty ? "none" : summary, privacy: .public)]")
    }

    // swiftlint:disable function_parameter_count - a private helper with one caller
    /// Logs what the answer streams: manifests, format count, adaptive heights and the client
    /// (`c=`) of the first adaptive video URL.
    nonisolated private static func logStreams(
        of streamingData: [String: Any]?, adaptive: [[String: Any]], formatCount: Int, hls: Bool, dash: Bool,
        videoId: String
    ) {
        // swiftlint:enable function_parameter_count
        let heights = adaptive.compactMap { $0["height"] as? Int }
        let firstVideoURL =
            adaptive.first {
                ($0["mimeType"] as? String)?.hasPrefix("video/") == true && $0["url"] != nil
            }?["url"] as? String
        let client = firstVideoURL?.components(separatedBy: "&").first { $0.hasPrefix("c=") } ?? "none"
        let keys = streamingData.map { Array($0.keys.sorted().prefix(12)) } ?? []
        tubeLog.notice(
            "parsePlayerInfo id=\(videoId, privacy: .public) hls=\(hls, privacy: .public) dash=\(dash, privacy: .public) totalFormats=\(formatCount, privacy: .public) adaptiveHeights=\(heights.prefix(8), privacy: .public) firstAdaptiveC=\(client, privacy: .public) streamingKeys=\(keys, privacy: .public)"
        )
    }

    /// The caption tracks of `captions.playerCaptionsTracklistRenderer`, each asked for as
    /// WebVTT.
    nonisolated private func captionTracks(in json: [String: Any]) -> [CaptionTrack] {
        let renderer = (json["captions"] as? [String: Any])?["playerCaptionsTracklistRenderer"] as? [String: Any]
        return (renderer?["captionTracks"] as? [[String: Any]] ?? []).compactMap { track in
            guard let base = track["baseUrl"] as? String, let rawURL = URL(string: base) else { return nil }
            // fmt=vtt on the encoded items: decoded ones would turn a "%2B" in the signature
            // into a "+", which the server reads as a space.
            var components = URLComponents(url: rawURL, resolvingAgainstBaseURL: false)
            var items = components?.percentEncodedQueryItems ?? []
            items.removeAll { $0.name == "fmt" }
            items.append(URLQueryItem(name: "fmt", value: "vtt"))
            components?.percentEncodedQueryItems = items
            guard let baseURL = components?.url else { return nil }
            let languageCode = track["languageCode"] as? String ?? ""
            let name =
                (track["name"] as? [String: Any]).flatMap { extractText($0) }
                ?? (track["nameTranslated"] as? [String: Any]).flatMap { extractText($0) }
                ?? languageCode
            let vssId = track["vssId"] as? String ?? ""
            return CaptionTrack(
                id: vssId.isEmpty ? languageCode : vssId, baseURL: baseURL, name: name, languageCode: languageCode,
                isAutoGenerated: vssId.hasPrefix("a.") || track["kind"] as? String == "asr",
                isDubTranscript: CaptionTrack.isDubTranscriptURL(base))
        }
    }

    /// The stats URLs to ping so the view counts in YouTube's watch history:
    /// `playbackTracking.videostatsPlaybackUrl.baseUrl` and `.videostatsWatchtimeUrl.baseUrl`.
    nonisolated private static func playbackTrackingURLs(in json: [String: Any]) -> PlaybackTrackingURLs? {
        let tracking = json["playbackTracking"] as? [String: Any]
        func url(_ key: String) -> URL? {
            ((tracking?[key] as? [String: Any])?["baseUrl"] as? String).flatMap { URL(string: $0) }
        }
        guard let playbackURL = url("videostatsPlaybackUrl"), let watchtimeURL = url("videostatsWatchtimeUrl") else {
            tubeLog.notice("parsePlayerInfo: no playbackTracking URLs in response")
            return nil
        }
        tubeLog.notice("parsePlayerInfo: got playbackTracking URLs")
        return PlaybackTrackingURLs(playbackURL: playbackURL, watchtimeURL: watchtimeURL)
    }

    /// Original vs dubbed for one `adaptiveFormats` entry of a multi-language video, from its
    /// `audioTrack` (display name, `audioIsDefault`) and `xtags` (base64 protobuf with
    /// `acont=original` / `acont=dubbed-auto`). `nil` when the format has no `audioTrack`.
    static func isOriginalAudio(format: [String: Any]) -> Bool? {
        guard let track = format["audioTrack"] as? [String: Any] else { return nil }
        let name = (track["displayName"] as? String ?? "").lowercased()
        var tags = ""
        if let xtags = format["xtags"] as? String {
            let base64 =
                xtags.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                + String(repeating: "=", count: (4 - xtags.count % 4) % 4)
            if let data = Data(base64Encoded: base64) {
                tags = String(data: data, encoding: .isoLatin1) ?? ""
            }
        }
        if name.contains("original") || tags.contains("original") { return true }
        if name.contains("dubbed") || tags.contains("dubbed") { return false }
        return track["audioIsDefault"] as? Bool
    }

}
