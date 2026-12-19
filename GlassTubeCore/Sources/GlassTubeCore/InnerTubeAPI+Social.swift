import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Social interaction endpoints (like/dislike, next, comments)

extension InnerTubeAPI {

    // MARK: - Like / Dislike

    /// Requires authentication: signed out, throws `notAuthenticated` without a request (the
    /// player keeps the vote on the device instead).
    public func like(videoId: String) async throws {
        guard authToken != nil else { throw APIError.notAuthenticated }
        var body = makeBody(client: .tv)
        body["target"] = ["videoId": videoId]
        _ = try await send(profile: .tv, endpoint: "like/like", body: body)
    }

    /// Requires authentication: signed out, throws `notAuthenticated` without a request.
    public func dislike(videoId: String) async throws {
        guard authToken != nil else { throw APIError.notAuthenticated }
        var body = makeBody(client: .tv)
        body["target"] = ["videoId": videoId]
        _ = try await send(profile: .tv, endpoint: "like/dislike", body: body)
    }

    /// Requires authentication: signed out, throws `notAuthenticated` without a request.
    public func removeLike(videoId: String) async throws {
        guard authToken != nil else { throw APIError.notAuthenticated }
        var body = makeBody(client: .tv)
        body["target"] = ["videoId": videoId]
        _ = try await send(profile: .tv, endpoint: "like/removelike", body: body)
    }

    /// Adds a video to the authenticated user's Watch Later playlist (id "WL").
    /// Uses the TVHTML5 client's `browse_edit_playlist` endpoint with ACTION_ADD_VIDEO.
    /// Requires authentication.
    ///
    /// Returns the new entry's `setVideoId` when the response carries one
    /// (`playlistEditResults[].playlistEditVideoAddedResultData.setVideoId`), so a video shown
    /// in the Watch Later list before YouTube's index catches up can still be removed (#157).
    @discardableResult
    public func addToWatchLater(videoId: String) async throws -> String? {
        var body = makeBody(client: .tv)
        body["playlistId"] = "WL"
        body["actions"] = [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]
        let response = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        let setVideoId = Self.findPlaylistEntryToken(in: response)
        tubeLog.notice(
            "addToWatchLater videoId=\(videoId, privacy: .public) setVideoId=\(setVideoId ?? "nil", privacy: .public)")
        return setVideoId
    }

    /// Removal is keyed by `setVideoId` (the playlist-entry token), not the video ID: a playlist can hold a
    /// video twice, and a raw `removedVideoId` is silently ignored (#122).
    /// Requires authentication.
    public func removeFromWatchLater(setVideoId: String) async throws {
        var body = makeBody(client: .tv)
        body["playlistId"] = "WL"
        body["actions"] = [["setVideoId": setVideoId, "action": "ACTION_REMOVE_VIDEO"]]
        _ = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("removeFromWatchLater setVideoId=\(setVideoId, privacy: .public)")
    }

    /// Adds a video to an arbitrary user playlist (#8). Same mechanics as `addToWatchLater`,
    /// generalized to any `playlistId` from `fetchUserPlaylists()`.
    /// Requires authentication.
    public func addToPlaylist(playlistId: String, videoId: String) async throws {
        var body = makeBody(client: .tv)
        body["playlistId"] = playlistId
        body["actions"] = [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]
        _ = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("addToPlaylist playlistId=\(playlistId, privacy: .public) videoId=\(videoId, privacy: .public)")
    }

    /// Removes a video from an arbitrary user playlist (#8). Same mechanics as
    /// `removeFromWatchLater` — keyed by `setVideoId`, not the raw video ID (see that
    /// function's doc comment for why).
    /// Requires authentication.
    public func removeFromPlaylist(playlistId: String, setVideoId: String) async throws {
        var body = makeBody(client: .tv)
        body["playlistId"] = playlistId
        body["actions"] = [["setVideoId": setVideoId, "action": "ACTION_REMOVE_VIDEO"]]
        _ = try await send(profile: .tv, endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice(
            "removeFromPlaylist playlistId=\(playlistId, privacy: .public) setVideoId=\(setVideoId, privacy: .public)"
        )
    }

    /// Sends a feed feedback signal to YouTube.
    /// Used for "Not interested", "Don't like this video", and "Don't recommend channel" —
    /// all three actions share this endpoint and differ only in their `feedbackToken`.
    /// Tokens are parsed from `videoRenderer.menu.menuRenderer.items` in the feed response.
    /// Requires authentication.
    public func sendFeedback(token: String) async throws {
        var body = makeBody(client: .tv)
        body["feedbackTokens"] = [token]
        _ = try await send(profile: .tv, endpoint: "feedback", body: body)
        tubeLog.notice("sendFeedback token=\(token.prefix(20), privacy: .public)…")
    }

    /// Sends a feed feedback signal when no pre-fetched token is available.
    ///
    /// The TV client home feed omits per-video feedback menu items, so
    /// `Video.notInterestedToken` / `dontLikeToken` / `hideChannelToken` are `nil`
    /// for authenticated home-feed results. This method fetches the token on-demand
    /// via a WEB client `/next` request for the given video, then calls `sendFeedback`.
    ///
    /// - Parameters:
    ///   - iconType: The InnerTube icon type string identifying the action:
    ///     `"NOT_INTERESTED"`, `"DISLIKE"`, or `"BLOCK_CHANNEL"`.
    ///
    /// If YouTube's response does not include a matching token, the method returns
    /// silently (it logs a warning but does not throw) so the caller's hide-from-feed
    /// notification can still be posted.
    public func sendFeedbackForVideo(videoId: String, iconType: String) async throws {
        var body = makeBody(client: .web)
        body["videoId"] = videoId
        let nextData = try await send(profile: .web, endpoint: "next", body: body)
        guard let token = parseFeedbackToken(iconType: iconType, from: nextData) else {
            tubeLog.warning(
                "sendFeedbackForVideo: no \(iconType, privacy: .public) token in /next for videoId=\(videoId, privacy: .public)"
            )
            return
        }
        try await sendFeedback(token: token)
    }

    /// Sends feedback for `video`: its own token first, then the TV home tile's feedback panel
    /// (`get_panel`, the format YouTube moved to in September 2026), then the `/next` lookup.
    public func sendFeedback(for video: Video, iconType: String) async throws {
        if let token = video.feedbackToken(iconType: iconType) {
            try await sendFeedback(token: token)
            return
        }
        if let panel = video.feedbackPanel, iconType != "DISLIKE" {
            let tokens = try? await fetchFeedbackPanelTokens(panel)
            let token = iconType == "BLOCK_CHANNEL" ? tokens?.dontRecommendChannel : tokens?.notInterested
            if let token {
                try await sendFeedback(token: token)
                return
            }
            tubeLog.warning(
                "sendFeedback: feedback panel had no \(iconType, privacy: .public) token for videoId=\(video.id, privacy: .public)"
            )
        }
        try await sendFeedbackForVideo(videoId: video.id, iconType: iconType)
    }

    /// Loads a TV home tile's feedback panel and returns its tokens. Requires authentication.
    public func fetchFeedbackPanelTokens(_ panel: FeedbackPanelRef) async throws -> FeedbackPanelTokens {
        var body = makeBody(client: .tv)
        body["panelId"] = panel.panelId
        body["params"] = panel.params
        let json = try await send(profile: .tv, endpoint: "get_panel", body: body)
        return FeedbackPanelTokens.parse(panelResponse: json)
    }

    /// Walks a `/next` (WEB) response and returns the first `feedbackEndpoint` token
    /// whose `menuServiceItemRenderer.icon.iconType` matches `iconType`.
    nonisolated private func parseFeedbackToken(iconType: String, from json: [String: Any]) -> String? {
        JSONSearch.first(in: json, maxDepth: 50) { dict in
            guard let svc = dict["menuServiceItemRenderer"] as? [String: Any],
                let endpoint = svc["serviceEndpoint"] as? [String: Any],
                let token = (endpoint["feedbackEndpoint"] as? [String: Any])?["feedbackToken"] as? String,
                let type = (svc["icon"] as? [String: Any])?["iconType"] as? String,
                type == iconType
            else { return nil }
            return token
        }
    }

    // MARK: - Comments

    /// The next page of comments, from a page's `continuation`. Also a comment's replies, from
    /// its `repliesContinuation`: they come back in the same shape, with a next-page token too.
    public func fetchMoreComments(continuation: String) async throws -> CommentsPage {
        let body = makeBody(client: .web, continuationToken: continuation)
        let data = try await send(profile: .web, endpoint: "next", body: body)
        return try await parsed(data) {
            CommentsPage(
                comments: self.parseComments(from: $0), continuation: Self.parseCommentsNextPageToken(from: $0))
        }
    }

    /// The token of the next comments page: the `continuationItemRenderer` at the end of the
    /// list. The sort menu's tokens (in the header) are not followed.
    static func parseCommentsNextPageToken(from json: [String: Any]) -> String? {
        guard let endpoints = json["onResponseReceivedEndpoints"] as? [[String: Any]] else {
            tubeLog.notice("parseCommentsNextPageToken: no onResponseReceivedEndpoints in response")
            return nil
        }
        var token: String?
        for endpoint in endpoints {
            let command =
                (endpoint["reloadContinuationItemsCommand"] ?? endpoint["appendContinuationItemsAction"])
                as? [String: Any]
            guard (command?["slot"] as? String) != "RELOAD_CONTINUATION_SLOT_HEADER",
                let items = command?["continuationItems"] as? [[String: Any]],
                let renderer = items.last?["continuationItemRenderer"] as? [String: Any]
            else { continue }
            token = findContinuationToken(in: renderer) ?? token
        }
        return token
    }

    private static func findContinuationToken(in obj: Any) -> String? {
        JSONSearch.first(in: obj, maxDepth: 12) {
            ($0["continuationCommand"] as? [String: Any])?["token"] as? String
        }
    }

    /// Each comment thread's replies token, by comment ID. A thread is a
    /// `commentThreadRenderer`: its comment (`commentViewModel`, or the legacy `commentRenderer`)
    /// and, when it has replies, a `continuationItemRenderer` in `replies.commentRepliesRenderer`.
    static func parseReplyTokens(from json: [String: Any]) -> [String: String] {
        var tokens: [String: String] = [:]
        for thread in JSONSearch.allDictionaries(forKey: "commentThreadRenderer", in: json, maxDepth: 30) {
            let viewModel = (thread["commentViewModel"] as? [String: Any])?["commentViewModel"]
            let legacy = (thread["comment"] as? [String: Any])?["commentRenderer"]
            let id = ((viewModel ?? legacy) as? [String: Any])?["commentId"] as? String
            let replies = (thread["replies"] as? [String: Any])?["commentRepliesRenderer"] as? [String: Any]
            let item = (replies?["contents"] as? [[String: Any]])?
                .lazy.compactMap { $0["continuationItemRenderer"] }.first
            if let id, let item, let token = findContinuationToken(in: item) { tokens[id] = token }
        }
        return tokens
    }

    /// A comment's like or reply count as shown, or "" when it has none: YouTube sends a blank
    /// (a single space) or "0" for a comment nobody liked.
    static func commentCount(_ raw: String?) -> String {
        let count = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return count == "0" ? "" : count
    }

    /// Comments in the entity format: `frameworkUpdates.entityBatchUpdate.mutations[].payload.commentEntityPayload`.
    static func parseCommentEntities(from json: [String: Any]) -> [Comment] {
        guard let frameworkUpdates = json["frameworkUpdates"] as? [String: Any],
            let entityBatch = frameworkUpdates["entityBatchUpdate"] as? [String: Any],
            let mutations = entityBatch["mutations"] as? [[String: Any]]
        else { return [] }
        return mutations.compactMap { mutation in
            guard let payload = mutation["payload"] as? [String: Any],
                let cep = payload["commentEntityPayload"] as? [String: Any]
            else { return nil }
            let properties = cep["properties"] as? [String: Any]
            let author = cep["author"] as? [String: Any]
            // The counts are in `toolbar`; older responses had them in `toolbarState`.
            let toolbar = (cep["toolbar"] ?? properties?["toolbarState"]) as? [String: Any]
            return Comment(
                id: properties?["commentId"] as? String ?? UUID().uuidString,
                author: author?["displayName"] as? String ?? "",
                authorAvatarURL: (author?["avatarThumbnailUrl"] as? String).flatMap { URL(string: $0) },
                text: (properties?["content"] as? [String: Any])?["content"] as? String ?? "",
                likeCount: commentCount(toolbar?["likeCountNotliked"] as? String),
                publishedTime: properties?["publishedTime"] as? String ?? "",
                isLiked: (toolbar?["likeState"] as? String) == "LIKE_STATE_LIKED",
                replyCount: commentCount(toolbar?["replyCount"] as? String)
            )
        }
    }

    // MARK: - Private social parsers

    /// Parses the user's current like/dislike state from a `/next` response.
    ///
    /// Handles two layouts:
    /// - WEB client: `videoPrimaryInfoRenderer.likeStatus` → string "LIKE" / "DISLIKE" / "INDIFFERENT"
    /// - TV/WEB client: `segmentedLikeDislikeButtonRenderer.{like,dislike}Button.toggleButtonRenderer.isToggled`
    nonisolated func parseLikeStatus(from json: [String: Any]) -> LikeStatus {
        let found: LikeStatus? = JSONSearch.first(in: json, maxDepth: 50) { dict -> LikeStatus? in
            // Strategy 1: direct likeStatus string (videoPrimaryInfoRenderer on WEB)
            if let statusStr = dict["likeStatus"] as? String {
                switch statusStr {
                case "LIKE": return LikeStatus.like
                case "DISLIKE": return LikeStatus.dislike
                default: return LikeStatus.none
                }
            }
            // Strategy 2: segmentedLikeDislikeButtonRenderer (WEB + TV clients)
            if let seg = dict["segmentedLikeDislikeButtonRenderer"] as? [String: Any] {
                let liked =
                    (seg["likeButton"] as? [String: Any])
                    .flatMap { $0["toggleButtonRenderer"] as? [String: Any] }
                    .flatMap { $0["isToggled"] as? Bool } ?? false
                let disliked =
                    (seg["dislikeButton"] as? [String: Any])
                    .flatMap { $0["toggleButtonRenderer"] as? [String: Any] }
                    .flatMap { $0["isToggled"] as? Bool } ?? false
                return liked ? LikeStatus.like : disliked ? LikeStatus.dislike : LikeStatus.none
            }
            return nil
        }
        tubeLog.notice("parseLikeStatus → \(String(describing: found ?? .none), privacy: .public)")
        return found ?? .none
    }

    /// Parses related / suggested videos from a `/next` response.
    /// Related videos appear in `secondaryResults`, as `lockupViewModel` (current WEB
    /// responses) or `compactVideoRenderer` (older ones); any item renderer of
    /// `videoItemRenderers` is read. Shorts shelves are not related videos.
    nonisolated func parseRelatedVideos(from json: [String: Any]) -> [Video] {
        var videos: [Video] = []
        var seenIDs = Set<String>()
        var rendererKeysFound: Set<String> = []
        JSONSearch.walk(json, maxDepth: 50) { dict in
            // Collect any *Renderer keys for diagnostics
            for k in dict.keys where k.hasSuffix("Renderer") { rendererKeysFound.insert(k) }
            if dict["reelShelfRenderer"] != nil { return .skipChildren }
            guard let (_, video) = videoItem(in: dict), let video else { return .descend }
            if seenIDs.insert(video.id).inserted { videos.append(video) }
            return .skipChildren
        }
        tubeLog.notice(
            "[parseRelatedVideos] found=\(videos.count, privacy: .public) rendererKeys=\(rendererKeysFound.sorted().joined(separator: ","), privacy: .public)"
        )
        return Array(videos.prefix(25))
    }

    /// Parses video chapters from a `/next` response.
    /// Chapters live in `engagementPanels[].engagementPanelSectionListRenderer
    ///   .content.macroMarkersListRenderer.contents[].macroMarkersListItemRenderer`.
    /// Each item carries a `title` text object and either
    ///   - `onTap.watchEndpoint.startTimeSeconds` (Int) — preferred, or
    ///   - `timeDescription` text object — fallback (parsed via `parseDuration`).
    /// The same chapters can come in two panels (the description's and the chapters'): each
    /// is kept once.
    nonisolated func parseChapters(from json: [String: Any]) -> [Chapter] {
        let renderers = JSONSearch.allDictionaries(forKey: "macroMarkersListItemRenderer", in: json, maxDepth: 50)
        let chapters = renderers.compactMap { renderer -> Chapter? in
            let title = (renderer["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            // startTimeSeconds arrives as Int, Double, or NSNumber depending on
            // how JSONSerialization bridges the JSON number — handle all three.
            let startTime: TimeInterval? = {
                if let watchEndpoint = (renderer["onTap"] as? [String: Any])
                    .flatMap({ $0["watchEndpoint"] as? [String: Any] })
                {
                    let raw = watchEndpoint["startTimeSeconds"]
                    if let n = raw as? Int { return TimeInterval(n) }
                    if let n = raw as? Double { return n }
                    if let n = raw as? NSNumber { return n.doubleValue }
                    if let s = raw as? String { return TimeInterval(s) }
                }
                // Fallback: parse the visible time description (e.g. "1:23")
                return (renderer["timeDescription"] as? [String: Any])
                    .flatMap { extractText($0) }
                    .flatMap { parseDuration($0) }
            }()
            return startTime.map { Chapter(title: title, startTime: $0) }
        }
        var seen = Set<String>()
        let unique = chapters.filter { seen.insert("\($0.startTime)|\($0.title)").inserted }
        return unique.sorted { $0.startTime < $1.startTime }
    }

    /// Finds the comments continuation token inside the `engagementPanels` of a
    /// `/next` response — looks for the panel whose `panelIdentifier` or header title
    /// contains "comment".
    nonisolated func parseCommentsContinuationToken(from json: [String: Any]) -> String? {
        guard let panels = json["engagementPanels"] as? [[String: Any]] else {
            tubeLog.notice("parseCommentsContinuationToken: no engagementPanels in response")
            return nil
        }
        for panel in panels {
            guard let pslr = panel["engagementPanelSectionListRenderer"] as? [String: Any] else { continue }
            let panelId = pslr["panelIdentifier"] as? String ?? ""
            let headerTitle: String = {
                let header = pslr["header"] as? [String: Any]
                let thr = header?["engagementPanelTitleHeaderRenderer"] as? [String: Any]
                return (thr?["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            }()
            guard panelId.lowercased().contains("comment") || headerTitle.lowercased().contains("comment") else {
                continue
            }
            if let t = JSONSearch.first(in: pslr["content"] as Any, maxDepth: 50, where: Self.continuationItemToken) {
                return t
            }
        }
        tubeLog.notice("parseCommentsContinuationToken: no comments panel with a continuationItemRenderer token")
        return nil
    }

    /// The comments of a comments (or replies) continuation `/next` response, each with its
    /// replies token when it has replies.
    nonisolated private func parseComments(from json: [String: Any]) -> [Comment] {
        let replyTokens = Self.parseReplyTokens(from: json)
        return parseCommentList(from: json).map { comment in
            var comment = comment
            comment.repliesContinuation = replyTokens[comment.id]
            return comment
        }
    }

    /// Parses `commentRenderer` objects from a comments continuation `/next` response.
    nonisolated private func parseCommentList(from json: [String: Any]) -> [Comment] {
        var comments: [Comment] = []

        // New entity-based format (YouTube InnerTube v2):
        // frameworkUpdates.entityBatchUpdate.mutations[].payload.commentEntityPayload
        // The comment list in onResponseReceivedEndpoints now holds only `commentViewModel`
        // key-references; the actual data is in entity mutations.
        comments = Self.parseCommentEntities(from: json)
        if !comments.isEmpty {
            tubeLog.notice("parseComments: entity format → \(comments.count, privacy: .public) comments")
            return comments
        }

        // Legacy format: commentRenderer nested in the response tree.
        for cr in JSONSearch.allDictionaries(forKey: "commentRenderer", in: json, maxDepth: 50) {
            let id = cr["commentId"] as? String ?? UUID().uuidString
            let author = (cr["authorText"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            let avatarURL = ((cr["authorThumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]])?
                .last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }
            let text = (cr["contentText"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            let likeCount = Self.commentCount((cr["voteCount"] as? [String: Any]).flatMap { extractText($0) })
            let publishedTime = (cr["publishedTimeText"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            let isLiked = cr["isLiked"] as? Bool ?? false
            comments.append(
                Comment(
                    id: id,
                    author: author,
                    authorAvatarURL: avatarURL,
                    text: text,
                    likeCount: likeCount,
                    publishedTime: publishedTime,
                    isLiked: isLiked
                ))
        }
        if !comments.isEmpty {
            tubeLog.notice(
                "parseComments: legacy commentRenderer format → \(comments.count, privacy: .public) comments")
        } else {
            let topKeys = Array(json.keys.prefix(6))
            tubeLog.notice(
                "parseComments: 0 comments (no commentEntityPayload or commentRenderer) — top-level keys: \(topKeys, privacy: .public)"
            )
        }
        return comments
    }
}
