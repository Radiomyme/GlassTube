import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Video renderer parsers

extension InnerTubeAPI {

    // MARK: - Shared members-only detection
    //
    // Shared by parseTileRenderer and parsePlaylistVideoRenderer so members-only videos are dropped from both
    // renderer shapes.
    nonisolated func isMembersOnlyVideo(overlays: [[String: Any]]?, badges: [[String: Any]]?) -> Bool {
        if overlays?.contains(where: { $0["thumbnailOverlayMembershipBadgeRenderer"] != nil }) == true {
            return true
        }
        if let badges {
            return badges.contains { badge in
                guard let meta = badge["metadataBadgeRenderer"] as? [String: Any] else { return false }
                let iconType = (meta["icon"] as? [String: Any])?["iconType"] as? String ?? ""
                let label = meta["label"] as? String ?? ""
                return iconType.hasPrefix("MEMBERS") || label.lowercased().contains("member")
            }
        }
        return false
    }

    // MARK: - Shared item field extractors

    /// The last (largest) thumbnail's URL; YouTube lists thumbnails smallest first.
    nonisolated static func lastThumbnailURL(in thumbnails: [[String: Any]]?) -> URL? {
        thumbnails?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }
    }

    /// Whether any thumbnail is taller than wide, a Shorts signal (Shorts thumbnails are 9:16).
    nonisolated static func hasPortraitThumbnail(in thumbnails: [[String: Any]]?) -> Bool {
        thumbnails?.contains {
            let w = ($0["width"] as? Int) ?? 0
            let h = ($0["height"] as? Int) ?? 0
            return h > w && w > 0
        } ?? false
    }

    /// Watched fraction (0...1) from `thumbnailOverlayResumePlaybackRenderer.percentDurationWatched`.
    nonisolated static func resumePlaybackProgress(in overlays: [[String: Any]]?) -> Double? {
        overlays?.compactMap {
            ($0["thumbnailOverlayResumePlaybackRenderer"] as? [String: Any])
                .flatMap { $0["percentDurationWatched"] as? Double }
        }.first.map { $0 / 100.0 }
    }

    /// The channel ID in a byline text's first run (`runs[0].navigationEndpoint.browseEndpoint.browseId`),
    /// as in `shortBylineText` or `ownerText`.
    nonisolated static func firstRunChannelId(in textContainer: [String: Any]?) -> String? {
        guard let runs = textContainer?["runs"] as? [[String: Any]],
            let first = runs.first,
            let nav = first["navigationEndpoint"] as? [String: Any],
            let browse = nav["browseEndpoint"] as? [String: Any]
        else { return nil }
        return browse["browseId"] as? String
    }

    // MARK: – Shorts reelItemRenderer parser
    nonisolated func parseReelItemRenderer(_ r: [String: Any]) -> Video? {
        guard let videoId = r["videoId"] as? String else { return nil }
        let title = (r["headline"] as? [String: Any]).flatMap { extractText($0) } ?? ""
        let thumbnails = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = Self.lastThumbnailURL(in: thumbnails)

        // channelTitle: ownerText or shortBylineText — for collab videos YouTube
        // renders multiple runs ("Inequality Media and Robert Reich"). Take only the
        // first run that has a navigationEndpoint (the primary/uploading channel) so
        // video cards show the uploader name rather than the full collab string (#118).
        let channelTitle: String = {
            let ownerDict = (r["ownerText"] as? [String: Any]) ?? (r["shortBylineText"] as? [String: Any])
            if let runs = ownerDict?["runs"] as? [[String: Any]],
                let first = runs.first(where: { $0["navigationEndpoint"] != nil }),
                let text = first["text"] as? String
            {
                return text
            }
            return ownerDict.flatMap { extractText($0) } ?? ""
        }()

        // channelId: navigationEndpoint.reelWatchEndpoint.channelId (primary)
        // or ownerText/shortBylineText runs[0].navigationEndpoint.browseEndpoint.browseId (fallback)
        let channelId: String? = {
            if let channelId = (r["navigationEndpoint"] as? [String: Any])
                .flatMap({ ($0["reelWatchEndpoint"] as? [String: Any])?["channelId"] as? String })
            {
                return channelId
            }
            let sourceKey = r["ownerText"] != nil ? "ownerText" : "shortBylineText"
            return Self.firstRunChannelId(in: r[sourceKey] as? [String: Any])
        }()

        return Video(
            id: videoId, title: title, channelTitle: channelTitle, channelId: channelId,
            thumbnailURL: thumbURL, duration: nil,
            viewCount: {
                let vcText = (r["viewCountText"] as? [String: Any]).flatMap { extractText($0) }
                return vcText.flatMap { extractNumber($0) }
            }(),
            isLive: false, isShort: true, hasPortraitThumbnail: true, badges: []
        )
    }

    // MARK: – WEB videoRenderer parser
    nonisolated func parseVideoRenderer(_ r: [String: Any]) -> Video? {
        guard let videoId = r["videoId"] as? String else { return nil }
        let title =
            (r["title"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["headline"] as? [String: Any]).flatMap { extractText($0) }
            ?? ""
        let channelTitle =
            (r["ownerText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["shortBylineText"] as? [String: Any]).flatMap { extractText($0) }
            ?? ""

        // channelId: ownerText (videoRenderer) or shortBylineText (gridVideoRenderer)
        let sourceKey = r["ownerText"] != nil ? "ownerText" : "shortBylineText"
        let channelId = Self.firstRunChannelId(in: r[sourceKey] as? [String: Any])

        let thumbnails = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = Self.lastThumbnailURL(in: thumbnails)
        let overlays = r["thumbnailOverlays"] as? [[String: Any]]

        // duration: lengthText (videoRenderer) or thumbnailOverlays[N].thumbnailOverlayTimeStatusRenderer.text (gridVideoRenderer)
        let lengthText: String? =
            (r["lengthText"] as? [String: Any]).flatMap { extractText($0) }
            ?? overlays?
            .compactMap { ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["text"] as? [String: Any] }
            .first.flatMap { extractText($0) }
        let duration = lengthText.flatMap { parseDuration($0) }

        let viewCountText =
            (r["viewCountText"] as? [String: Any]).flatMap { extractText($0) }
            // shortViewCountText when viewCountText is absent (some locales/auth configs).
            ?? (r["shortViewCountText"] as? [String: Any]).flatMap { extractText($0) }
        let viewCount =
            viewCountText.flatMap { extractNumber($0) }
            // Further fallback: direct integer field (rare, but present in some compact API responses).
            ?? r["viewCount"] as? Int

        let isLive =
            (r["badges"] as? [[String: Any]])?.contains {
                (($0["metadataBadgeRenderer"] as? [String: Any])?["style"] as? String) == "BADGE_STYLE_TYPE_LIVE_NOW"
            } ?? false

        let isShort = isShortVideoRenderer(r, duration: duration)
        if isShort {
            let signal: String
            if let nav = r["navigationEndpoint"] as? [String: Any], nav["reelWatchEndpoint"] != nil {
                signal = "reelWatchEndpoint"
            } else {
                let hasShortOverlay =
                    overlays?.contains {
                        ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["style"] as? String == "SHORTS"
                    } ?? false
                signal = hasShortOverlay ? "overlayStyle" : "ustreamerConfig/verticalThumb"
            }
            tubeLog.debug(
                "videoRenderer isShort=true id=\(videoId, privacy: .public) signal=\(signal, privacy: .public) duration=\(Int(duration ?? -1))"
            )
        }

        let badges =
            (r["badges"] as? [[String: Any]])?.compactMap {
                ($0["metadataBadgeRenderer"] as? [String: Any])?["label"] as? String
            } ?? []

        let watchProgress = Self.resumePlaybackProgress(in: overlays)

        // Parse feed feedback tokens keyed by icon type from the video's menuRenderer.
        // All three actions share the /feedback endpoint — only the token differs.
        let feedbackTokens: [String: String] = {
            guard let menu = r["menu"] as? [String: Any],
                let mr = menu["menuRenderer"] as? [String: Any],
                let items = mr["items"] as? [[String: Any]]
            else { return [:] }
            var result: [String: String] = [:]
            for item in items {
                guard let svc = item["menuServiceItemRenderer"] as? [String: Any],
                    let endpoint = svc["serviceEndpoint"] as? [String: Any],
                    let token = (endpoint["feedbackEndpoint"] as? [String: Any])?["feedbackToken"] as? String,
                    let iconType = (svc["icon"] as? [String: Any])?["iconType"] as? String
                else { continue }
                result[iconType] = token
            }
            return result
        }()

        let publishedTimeText: String? = (r["publishedTimeText"] as? [String: Any]).flatMap { extractText($0) }
        let publishedAt: Date? = publishedTimeText.flatMap { parseRelativeDate($0) }
        tubeLog.debug(
            "videoRenderer id=\(videoId, privacy: .public) published='\(publishedTimeText ?? "nil", privacy: .public)'")

        return Video(
            id: videoId,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            thumbnailURL: thumbURL,
            duration: duration,
            viewCount: viewCount,
            publishedAt: publishedAt,
            publishedTimeText: publishedTimeText,
            isLive: isLive,
            isShort: isShort,
            watchProgress: watchProgress,
            badges: badges,
            notInterestedToken: feedbackTokens["NOT_INTERESTED"],
            dontLikeToken: feedbackTokens["DISLIKE"],
            hideChannelToken: feedbackTokens["BLOCK_CHANNEL"]
        )
    }

    // MARK: – WEB playlistVideoRenderer parser (BUG-012 fix)
    // Playlist video items use shortBylineText/shortViewCountText instead of
    // ownerText/viewCountText which parseVideoRenderer expects.
    nonisolated func parsePlaylistVideoRenderer(_ r: [String: Any]) -> Video? {
        guard let videoId = r["videoId"] as? String else { return nil }
        let overlays = r["thumbnailOverlays"] as? [[String: Any]]
        // Drop members-only videos here too: this renderer serves the same feeds as parseTileRenderer.
        if isMembersOnlyVideo(overlays: overlays, badges: r["badges"] as? [[String: Any]]) {
            tubeLog.notice("parsePlaylistVideoRenderer: dropping members-only video id=\(videoId, privacy: .public)")
            return nil
        }
        // The playlist-entry token needed to remove this exact item via ACTION_REMOVE_VIDEO
        // (see InnerTubeAPI+Social.swift's removeFromWatchLater — #122).
        let setVideoId = r["setVideoId"] as? String
        let title = (r["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""

        let channelTitle =
            (r["shortBylineText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["ownerText"] as? [String: Any]).flatMap { extractText($0) }
            ?? ""

        let sourceKey = r["shortBylineText"] != nil ? "shortBylineText" : "ownerText"
        let channelId = Self.firstRunChannelId(in: r[sourceKey] as? [String: Any])

        let thumbnails = (r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = Self.lastThumbnailURL(in: thumbnails)

        let lengthText = (r["lengthText"] as? [String: Any]).flatMap { extractText($0) }
        let duration = lengthText.flatMap { parseDuration($0) }

        let viewCountText =
            (r["shortViewCountText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (r["viewCountText"] as? [String: Any]).flatMap { extractText($0) }
        let viewCount = viewCountText.flatMap { extractNumber($0) } ?? r["viewCount"] as? Int

        let watchProgress = Self.resumePlaybackProgress(in: overlays)

        // isShort: apply same 4 signals as parseVideoRenderer (BUG-019 fix).
        // playlistVideoRenderer items appear in Home, Subscriptions, and History feeds
        // and previously had isShort hard-coded to false, bypassing all hideShorts filtering.
        let isShort = isShortVideoRenderer(r, duration: duration)
        if isShort {
            tubeLog.debug(
                "playlistVideoRenderer isShort=true id=\(videoId, privacy: .public) duration=\(Int(duration ?? -1))")
        }

        let publishedTimeText: String? = (r["publishedTimeText"] as? [String: Any]).flatMap { extractText($0) }
        let publishedAt: Date? = publishedTimeText.flatMap { parseRelativeDate($0) }
        tubeLog.debug(
            "playlistVideoRenderer id=\(videoId, privacy: .public) publishedTimeText='\(publishedTimeText ?? "nil", privacy: .public)'"
        )

        return Video(
            id: videoId,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            thumbnailURL: thumbURL,
            duration: duration,
            viewCount: viewCount,
            publishedAt: publishedAt,
            publishedTimeText: publishedTimeText,
            isLive: false,
            isShort: isShort,
            watchProgress: watchProgress,
            setVideoId: setVideoId,
            badges: []
        )
    }

    /// Whether a `videoRenderer` or `playlistVideoRenderer` is a Short. Only videos that fit
    /// `ShortsLength` (or of unknown length) can be: YouTube sometimes attaches Shorts signals to
    /// regular videos (also published as a Short, shown in Shorts-adjacent shelves, or with a
    /// portrait thumbnail such as a trailer). Any one signal is enough:
    /// - `reelWatchEndpoint` in `navigationEndpoint` (home, search, most feeds);
    /// - the `SHORTS` time-status overlay (the subscriptions feed often has only this);
    /// - `ustreamerConfig == "GgIIBQ=="` (TV subs/history tiles), as in `parseTileRenderer`;
    /// - a portrait thumbnail (height > width), as in `parseTileRenderer`.
    nonisolated private func isShortVideoRenderer(_ renderer: [String: Any], duration: TimeInterval?) -> Bool {
        guard ShortsLength.fits(duration, unknown: true) else { return false }
        let navigationEndpoint = renderer["navigationEndpoint"] as? [String: Any]
        if navigationEndpoint?["reelWatchEndpoint"] != nil { return true }
        let hasShortOverlay =
            (renderer["thumbnailOverlays"] as? [[String: Any]])?.contains {
                ($0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any])?["style"] as? String == "SHORTS"
            } ?? false
        if hasShortOverlay { return true }
        let watchEndpoint = navigationEndpoint?["watchEndpoint"] as? [String: Any]
        if watchEndpoint?["ustreamerConfig"] as? String == "GgIIBQ==" { return true }
        let thumbnails = (renderer["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        return Self.hasPortraitThumbnail(in: thumbnails)
    }

    // MARK: - WEB shortsLockupViewModel parser
    // Used by WEB search responses for #shorts queries (and shelf results in general).
    // YouTube returns Shorts in a reelShelfRenderer → items[] → shortsLockupViewModel
    // structure instead of videoRenderer. The videoId, title, thumbnail, and view
    // count are all available without a secondary network request.
    //
    // Field mapping verified against live API response (2026-05-28):
    //   videoId:   onTap.innertubeCommand.reelWatchEndpoint.videoId
    //   title:     overlayMetadata.primaryText.content
    //   viewCount: overlayMetadata.secondaryText.content  (e.g. "3.3K views")
    //   thumbnail: onTap.innertubeCommand.reelWatchEndpoint.thumbnail.thumbnails[-1].url
    //              or thumbnailViewModel.image.sources[-1].url as fallback
    nonisolated func parseShortsLockupViewModel(_ r: [String: Any]) -> Video? {
        // videoId — from reelWatchEndpoint inside onTap.innertubeCommand
        guard let onTap = r["onTap"] as? [String: Any],
            let command = onTap["innertubeCommand"] as? [String: Any],
            let reelEp = command["reelWatchEndpoint"] as? [String: Any],
            let videoId = reelEp["videoId"] as? String,
            !videoId.isEmpty
        else { return nil }

        let title: String = {
            guard let overlay = r["overlayMetadata"] as? [String: Any],
                let primary = overlay["primaryText"] as? [String: Any],
                let content = primary["content"] as? String
            else { return "" }
            return content
        }()

        let viewCount: Int? = {
            guard let overlay = r["overlayMetadata"] as? [String: Any],
                let secondary = overlay["secondaryText"] as? [String: Any],
                let content = secondary["content"] as? String
            else { return nil }
            return extractNumber(content)
        }()

        let thumbURL: URL? = {
            if let thumbDict = reelEp["thumbnail"] as? [String: Any],
                let thumbs = thumbDict["thumbnails"] as? [[String: Any]],
                let urlStr = thumbs.last?["url"] as? String
            {
                return URL(string: urlStr)
            }
            // Fallback: thumbnailViewModel.image.sources[-1].url
            if let tvm = r["thumbnailViewModel"] as? [String: Any],
                let image = tvm["image"] as? [String: Any],
                let sources = image["sources"] as? [[String: Any]],
                let urlStr = sources.last?["url"] as? String
            {
                return URL(string: urlStr)
            }
            return nil
        }()

        tubeLog.debug(
            "shortsLockupViewModel id=\(videoId, privacy: .public) title=\(title.prefix(40), privacy: .public)")

        return Video(
            id: videoId,
            title: title,
            channelTitle: "",
            channelId: nil,
            thumbnailURL: thumbURL,
            duration: nil,  // not provided; isShort=true is the signal
            viewCount: viewCount,
            publishedAt: nil,
            publishedTimeText: nil,
            isLive: false,
            isShort: true,
            watchProgress: nil,
            badges: []
        )
    }
}
