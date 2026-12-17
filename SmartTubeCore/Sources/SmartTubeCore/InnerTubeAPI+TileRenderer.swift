import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - TVHTML5 tileRenderer parser

extension InnerTubeAPI {

    /// A TVHTML5 `tileRenderer` as a video, nil for ads, other tile types and members-only
    /// videos. Mirrors Android's TileItem: getVideoId(), getTitle(), getThumbnails(),
    /// getBadgeText(), getChannelId().
    nonisolated func parseTileRenderer(_ tile: [String: Any]) -> Video? {
        guard Self.isVideoTile(tile) else { return nil }
        // The video ID, most to least common in TVHTML5 history and subscription responses:
        // 1. reelWatchEndpoint on onSelectCommand, then navigationEndpoint (each directly or
        //    under its innertubeCommand)
        // 2. watchEndpoint, in the same places
        // 3. tile.contentId: TVHTML5 history tiles with commandExecutorCommand keep it there
        //    (confirmed by live log).
        // Newer responses nest the endpoints under innertubeCommand or use navigationEndpoint
        // instead of onSelectCommand: without every path, regular history videos are silently
        // dropped, leaving only the reelItemRenderer Shorts.
        let commands = [tile["onSelectCommand"], tile["navigationEndpoint"]].map { $0 as? [String: Any] }
        let reelWatchEndpoint = Self.nestedEndpoint("reelWatchEndpoint", in: commands)
        let watchEndpoint = Self.nestedEndpoint("watchEndpoint", in: commands)
        guard
            let videoId = reelWatchEndpoint?["videoId"] as? String
                ?? watchEndpoint?["videoId"] as? String
                ?? (tile["contentId"] as? String)
        else { return nil }

        let tileMetadata = (tile["metadata"] as? [String: Any])?["tileMetadataRenderer"] as? [String: Any]
        // The lines after the channel line: view count, published date, members-only text.
        let secondaryLineItems = Self.secondaryLineItems(of: tileMetadata)
        let tileHeader = (tile["header"] as? [String: Any])?["tileHeaderRenderer"] as? [String: Any]
        let overlays = tileHeader?["thumbnailOverlays"] as? [[String: Any]]
        if isMembersOnlyTile(overlays: overlays, tileMetadata: tileMetadata, secondaryLineItems: secondaryLineItems) {
            tubeLog.notice("parseTileRenderer: dropping members-only tile id=\(videoId, privacy: .public)")
            return nil
        }

        // Thumbnail: header.tileHeaderRenderer.thumbnail.thumbnails (Android: getThumbnails()).
        let thumbnails = (tileHeader?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        // Length: the overlays' thumbnailOverlayTimeStatusRenderer text (Android: getBadgeText()).
        let timeStatuses = overlays?.compactMap { $0["thumbnailOverlayTimeStatusRenderer"] as? [String: Any] } ?? []
        let duration = timeStatuses.lazy
            .compactMap { ($0["text"] as? [String: Any]).flatMap { self.extractText($0) } }
            .first.flatMap { parseDuration($0) }
        let timeStatusStyles = timeStatuses.compactMap { $0["style"] as? String }
        let published = tilePublishedDate(in: secondaryLineItems, videoId: videoId)

        return Video(
            id: videoId,
            title: (tileMetadata?["title"] as? [String: Any]).flatMap { extractText($0) } ?? "",
            channelTitle: tileChannelTitle(tileMetadata),
            channelId: Self.tileChannelId(tile, watchEndpoint: watchEndpoint),
            thumbnailURL: Self.lastThumbnailURL(in: thumbnails),
            duration: duration,
            // One secondary line usually reads "N views" or a compact "1.2K views".
            viewCount: secondaryLineItems.lazy
                .compactMap { ($0["text"] as? [String: Any]).flatMap { self.extractText($0) } }
                .compactMap { self.extractViewCount($0) }
                .first,
            publishedAt: published.date,
            publishedTimeText: published.text,
            // A LIVE time-status style (Android: isLive()).
            isLive: timeStatusStyles.contains("LIVE"),
            isUpcoming: published.isUpcoming,
            isShort: Self.isShortTile(
                tile, videoId: videoId, hasReelEndpoint: reelWatchEndpoint != nil, watchEndpoint: watchEndpoint,
                timeStatusStyles: timeStatusStyles, thumbnails: thumbnails, duration: duration),
            // percentDurationWatched of the resume overlay, the same path as WEB's.
            watchProgress: Self.resumePlaybackProgress(in: overlays),
            setVideoId: Self.tileEntryToken(tile, watchEndpoint: watchEndpoint, reelWatchEndpoint: reelWatchEndpoint),
            badges: [],
            feedbackPanel: FeedbackPanelRef.parse(fromTile: tile)
        )
    }

    /// Whether `tile` is a video or a Short (TV tiles for Shorts use TILE_CONTENT_TYPE_REEL).
    /// Ads and other tile types are dropped, logged.
    nonisolated private static func isVideoTile(_ tile: [String: Any]) -> Bool {
        let contentType = tile["contentType"] as? String
        if contentType == "TILE_CONTENT_TYPE_VIDEO" || contentType == "TILE_CONTENT_TYPE_REEL" { return true }
        if let contentType {
            tubeLog.notice("parseTileRenderer: dropping tile contentType=\(contentType, privacy: .public)")
        }
        return false
    }

    /// The playlist-entry token, not the video ID: removal from Watch Later needs it. TV tiles
    /// only nest it as `playlistSetVideoId`, else it is searched for in the tile (Watch Later
    /// tiles may not name a playlist).
    nonisolated private static func tileEntryToken(
        _ tile: [String: Any], watchEndpoint: [String: Any]?, reelWatchEndpoint: [String: Any]?
    ) -> String? {
        watchEndpoint?["playlistSetVideoId"] as? String
            ?? reelWatchEndpoint?["playlistSetVideoId"] as? String
            ?? findPlaylistEntryToken(in: tile)
    }

    /// The text of the first item of the first metadata line, best effort: Android's
    /// TileItem.getUserName() returns null.
    nonisolated private func tileChannelTitle(_ tileMetadata: [String: Any]?) -> String {
        let firstLine = (tileMetadata?["lines"] as? [[String: Any]])?.first
        let firstItem = ((firstLine?["lineRenderer"] as? [String: Any])?["items"] as? [[String: Any]])?.first
        guard let text = (firstItem?["lineItemRenderer"] as? [String: Any])?["text"] as? [String: Any] else {
            return ""
        }
        return extractText(text) ?? ""
    }

    // swiftlint:disable function_parameter_count - a private helper with one caller
    /// Whether a tile is a Short. Its style TILE_STYLE_YTLR_SHORTS says so (Android:
    /// TileItem.isShorts()); so does any of these, for tiles without it:
    ///  • a reelWatchEndpoint: definitive for Shorts tiles with neither that style nor the
    ///    SHORTS overlay;
    ///  • a SHORTS time-status style: the older TV subscription feed's;
    ///  • ustreamerConfig "GgIIBQ==", which encodes proto(field3{field1:5}), 5 being YouTube's
    ///    CONTENT_TYPE_SHORTS hint in the watchEndpoint. Seen on Shorts tiles with none of the
    ///    other signals (TILE_STYLE_YTLR_DEFAULT, no reel endpoint, landscape thumbnail);
    ///    regular videos carry 1 ("GgIIAQ==") or nothing. YouTube also attaches it to long
    ///    videos in Shorts-adjacent shelves (subscription Shorts shelf, history, home), so it
    ///    counts only within the maximum Shorts length (`ShortsLength`), or with no length;
    ///  • a portrait thumbnail within that length: Shorts are 9:16, while news and sports clips
    ///    are always landscape.
    nonisolated private static func isShortTile(
        _ tile: [String: Any], videoId: String, hasReelEndpoint: Bool, watchEndpoint: [String: Any]?,
        timeStatusStyles: [String], thumbnails: [[String: Any]]?, duration: TimeInterval?
    ) -> Bool {
        // swiftlint:enable function_parameter_count
        let tileStyle = tile["style"] as? String
        let isVerticalThumbnail = hasPortraitThumbnail(in: thumbnails)
        let ustreamerConfig = watchEndpoint?["ustreamerConfig"] as? String
        let isUstreamerShorts = ustreamerConfig == "GgIIBQ==" && ShortsLength.fits(duration, unknown: true)
        let isShort =
            tileStyle == "TILE_STYLE_YTLR_SHORTS" || hasReelEndpoint || timeStatusStyles.contains("SHORTS")
            || isUstreamerShorts || (isVerticalThumbnail && ShortsLength.fits(duration, unknown: true))
        if isUstreamerShorts {
            tubeLog.debug(
                "tileRenderer isShort=true id=\(videoId, privacy: .public) signal=ustreamerConfig(\(ustreamerConfig ?? "", privacy: .public))"
            )
        }
        // Every TV-feed tile's Short signals, so Console shows which are (or aren't) there.
        let durationText = duration.map { Int($0).description } ?? "nil"
        tubeLog.debug(
            "tileRenderer id=\(videoId, privacy: .public) tileStyle=\(tileStyle ?? "nil", privacy: .public) reelEp=\(hasReelEndpoint, privacy: .public) overlayStyle=\(timeStatusStyles.first ?? "nil", privacy: .public) dur=\(durationText, privacy: .public) vertThumb=\(isVerticalThumbnail, privacy: .public) ustreamerShorts=\(isUstreamerShorts, privacy: .public) → isShort=\(isShort, privacy: .public)"
        )
        return isShort
    }

    /// The published date in the secondary lines, best effort: a relative one ("2 years ago"),
    /// or a scheduled one ("Scheduled for 5/27/26, 4:00 PM"), which makes the video upcoming.
    nonisolated private func tilePublishedDate(
        in secondaryLineItems: [[String: Any]], videoId: String
    ) -> TilePublishedDate {
        for item in secondaryLineItems {
            guard let text = item["text"] as? [String: Any], let line = extractText(text) else { continue }
            if let date = parseRelativeDate(line) {
                tubeLog.debug(
                    "tileRenderer id=\(videoId, privacy: .public) publishedTimeText='\(line, privacy: .public)'")
                return TilePublishedDate(date: date, text: spellingOutRelativeDate(line), isUpcoming: false)
            }
            if let date = parseScheduledDate(line) {
                return TilePublishedDate(date: date, text: line, isUpcoming: true)
            }
        }
        tubeLog.debug("tileRenderer id=\(videoId, privacy: .public) publishedTimeText=nil (no date in tileMetadata)")
        return TilePublishedDate(date: nil, text: nil, isUpcoming: false)
    }

    /// Whether a tile is membership-gated: YouTube shows these in home, subscriptions and
    /// history, but they don't play without a channel membership. The signals, in order:
    ///  1. a thumbnailOverlayMembershipBadgeRenderer among the overlays;
    ///  2. a metadataBadgeRenderer with the MEMBERS_ONLY icon or a "member" label among the
    ///     metadata badges;
    ///  3. "Members only" on a secondary line, for locales that translate the badge label.
    nonisolated private func isMembersOnlyTile(
        overlays: [[String: Any]]?, tileMetadata: [String: Any]?, secondaryLineItems: [[String: Any]]
    ) -> Bool {
        if isMembersOnlyVideo(overlays: overlays, badges: tileMetadata?["badges"] as? [[String: Any]]) { return true }
        return secondaryLineItems.contains { item in
            // Some responses encode the line item as a badge, whose label is a plain string
            // that extractText does not handle.
            let text = (item["text"] as? [String: Any]).flatMap { extractText($0) }
            let badgeLabel =
                ((item["badge"] as? [String: Any])?["metadataBadgeRenderer"] as? [String: Any])?["label"] as? String
            return (text ?? badgeLabel)?.lowercased().contains("members only") == true
        }
    }

    /// The `lineItemRenderer` of every item on the metadata lines after the first one (which
    /// holds the channel name), in order.
    nonisolated static func secondaryLineItems(of tileMetadata: [String: Any]?) -> [[String: Any]] {
        let lines = tileMetadata?["lines"] as? [[String: Any]] ?? []
        return lines.dropFirst().flatMap { line in
            let items = (line["lineRenderer"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
            return items.compactMap { $0["lineItemRenderer"] as? [String: Any] }
        }
    }

    /// `reelWatchEndpoint` or `watchEndpoint` (`key`) in the first source that has it, directly
    /// or under its `innertubeCommand`.
    nonisolated private static func nestedEndpoint(_ key: String, in sources: [[String: Any]?]) -> [String: Any]? {
        for source in sources {
            if let ep = source?[key] as? [String: Any] { return ep }
            if let inner = source?["innertubeCommand"] as? [String: Any],
                let ep = inner[key] as? [String: Any]
            {
                return ep
            }
        }
        return nil
    }

    /// A tile's channel: in its watchEndpoint, else the "Go to channel" item of its long-press menu,
    /// else the @handle in that menu's subtitle ("ChannelName • @handle"). The TV home feed's tiles
    /// have none of them, only a panel to load (`FeedbackPanelRef`, `VideoChannelStore`).
    nonisolated static func tileChannelId(_ tile: [String: Any], watchEndpoint: [String: Any]?) -> String? {
        if let id = watchEndpoint?["channelId"] as? String { return id }
        let onSelectCommand = tile["onSelectCommand"] as? [String: Any]
        if let id = (onSelectCommand?["browseEndpoint"] as? [String: Any])?["browseId"] as? String { return id }
        guard let showMenu = (tile["onLongPressCommand"] as? [String: Any])?["showMenuCommand"] as? [String: Any]
        else { return nil }
        let menu = (showMenu["menu"] as? [String: Any])?["menuRenderer"] as? [String: Any]
        for item in menu?["items"] as? [[String: Any]] ?? [] {
            let endpoint = (item["menuNavigationItemRenderer"] as? [String: Any])?["navigationEndpoint"]
            if let id = channelBrowseId(in: endpoint) { return id }
        }
        guard let subtitle = (showMenu["subtitle"] as? [String: Any])?["simpleText"] as? String,
            let atIndex = subtitle.firstIndex(of: "@")
        else { return nil }
        return subtitle[atIndex...].components(separatedBy: .whitespacesAndNewlines).first
    }

    /// The `UC…` ID of a command that opens a channel.
    nonisolated static func channelBrowseId(in command: Any?) -> String? {
        let browseEndpoint = (command as? [String: Any])?["browseEndpoint"] as? [String: Any]
        guard let id = browseEndpoint?["browseId"] as? String, id.hasPrefix("UC") else { return nil }
        return id
    }

    /// Depth-limited search for a playlist-entry token (`playlistSetVideoId` or `setVideoId`)
    /// anywhere in a renderer dictionary. Both keys only ever identify a playlist entry, so the
    /// first string value found is the entry this renderer represents.
    static func findPlaylistEntryToken(in value: Any) -> String? {
        JSONSearch.first(in: value, maxDepth: 12) { dict in
            ["playlistSetVideoId", "setVideoId"].lazy
                .compactMap { dict[$0] as? String }.first { !$0.isEmpty }
        }
    }
}

/// A tile's published date: when, the text shown for it, and whether it is still to come.
struct TilePublishedDate {
    let date: Date?
    let text: String?
    let isUpcoming: Bool
}
