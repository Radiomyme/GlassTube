import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Flat video group parser & renderer registry

extension InnerTubeAPI {

    // MARK: - Testing hooks

    /// Internal accessor so unit tests can exercise the JSON parser without a live network.
    nonisolated func parseVideoGroupForTesting(_ json: [String: Any], title: String?) throws -> VideoGroup {
        try parseVideoGroup(from: json, title: title)
    }

    /// Internal accessor so unit tests can exercise the multi-shelf home row parser without a live network.
    nonisolated func parseVideoGroupRowsForTesting(_ json: [String: Any]) -> [VideoGroup] {
        parseVideoGroupRows(from: json)
    }

    // MARK: - Flat video group parser

    /// Every video of a feed response, in order, with the token of its next page. Handles WEB
    /// (videoRenderer, richItemRenderer, compactVideoRenderer, gridVideoRenderer) and TVHTML5
    /// (tileRenderer: subscriptions, history, home) responses.
    nonisolated func parseVideoGroup(from json: [String: Any], title: String?) throws -> VideoGroup {
        var walker = FlatGroupWalker(api: self)
        walker.walk(json, depth: 0)
        let videos = walker.videos
        let shortsCount = videos.filter(\.isShort).count
        func describe(_ counts: [String: Int]) -> String {
            counts.isEmpty
                ? "none" : counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        }
        tubeLog.notice(
            "parseVideoGroup '\(title ?? "nil", privacy: .public)' → \(videos.count, privacy: .public) videos (\(videos.count - shortsCount, privacy: .public) regular, \(shortsCount, privacy: .public) shorts), nextPage=\(walker.nextPageToken != nil ? "yes" : "no", privacy: .public) | hits: \(describe(walker.rendererHits), privacy: .public) | misses: \(describe(walker.rendererMisses), privacy: .public)"
        )
        return VideoGroup(title: title, videos: videos, nextPageToken: walker.nextPageToken)
    }

    /// Walks a feed response for `parseVideoGroup`, collecting its videos and page tokens.
    private struct FlatGroupWalker {
        let api: InnerTubeAPI
        private(set) var videos: [Video] = []
        /// The feed's token, and a shelf's own one, which only pages that shelf sideways: the
        /// feed's wins.
        private var feedPageToken: String?
        private var shelfPageToken: String?
        private var shelfNesting = 0
        /// The date of the section being walked: History (and similar) group tiles under an
        /// itemSectionRenderer headed "Today", "Yesterday", "This week"…, the closest date there
        /// is for tiles whose lines have none.
        private var sectionDate: Date?
        /// Renderers found and skipped, logged at the end.
        private(set) var rendererHits: [String: Int] = [:]
        private(set) var rendererMisses: [String: Int] = [:]

        var nextPageToken: String? { feedPageToken ?? shelfPageToken }

        /// TVHTML5 structural wrappers and the key of their content, passed through without
        /// spending depth on them. tvBrowseRenderer wraps everything in a deep stack
        /// (tvSecondaryNavRenderer → tvSecondaryNavSectionRenderer → tabRenderer →
        /// tvSurfaceContentRenderer → sectionListRenderer) of ~15 levels before the first tile.
        private static let passThroughWrappers = [
            ("tvBrowseRenderer", "content"), ("tvSecondaryNavRenderer", "sections"),
            ("tvSecondaryNavSectionRenderer", "tabs"), ("tabRenderer", "content"),
            ("tvSurfaceContentRenderer", "content"),
        ]

        /// The recursion stops at depth 16, against unbounded or cyclic structures. WEB responses
        /// reach depth ~6, TVHTML5 home and history ~8, and FEsubscriptions 13: it wraps every
        /// tile in an extra tvSecondaryNavRenderer/tvSecondaryNavSectionRenderer "tabs" layer,
        /// one tab per subscribed channel.
        mutating func walk(_ object: Any, depth: Int) {
            guard depth < 16 else {
                tubeLog.warning("parseVideoGroup: walk depth limit (16) reached — skipping subtree")
                return
            }
            if let dict = object as? [String: Any] {
                walk(dict, depth: depth)
            } else if let array = object as? [Any] {
                for item in array { walk(item, depth: depth + 1) }
            }
        }

        private mutating func walk(_ dict: [String: Any], depth: Int) {
            // gridRenderer keeps its continuation here; its items are still walked below.
            if let token = InnerTubeAPI.nextContinuationToken(in: dict) { notePageToken(token) }
            if walkContainer(dict, depth: depth) { return }
            if let item = api.videoItem(in: dict) {
                record(item.video, key: item.key)
            } else if let content = (dict["richItemRenderer"] as? [String: Any])?["content"] as? [String: Any] {
                walkRichItem(content, depth: depth)
            } else if let token = InnerTubeAPI.continuationItemToken(in: dict) {
                notePageToken(token)
            } else {
                for value in dict.values { walk(value, depth: depth + 1) }
            }
        }

        /// Walks `dict`'s content when it is a wrapper, list, shelf or section. Returns false
        /// for anything else.
        private mutating func walkContainer(_ dict: [String: Any], depth: Int) -> Bool {
            for (wrapper, contentKey) in Self.passThroughWrappers {
                if let renderer = dict[wrapper] as? [String: Any] {
                    walk(renderer[contentKey] as Any, depth: depth + 1)
                    return true
                }
            }
            if let renderer = dict["sectionListRenderer"] as? [String: Any] {
                if let token = InnerTubeAPI.nextContinuationToken(in: renderer) { notePageToken(token) }
                walk(renderer["contents"] as Any, depth: depth + 1)
                return true
            }
            // A TV shelf's own continuation pages the shelf, so it is used only without a feed token.
            for (shelf, contentKey) in [("shelfRenderer", "content"), ("horizontalListRenderer", "items")] {
                if let renderer = dict[shelf] as? [String: Any] {
                    if let token = InnerTubeAPI.nextContinuationToken(in: renderer) { shelfPageToken = token }
                    walkShelf(renderer[contentKey] as Any, depth: depth + 1)
                    return true
                }
            }
            // WEB shelves: a continuation inside one pages the shelf, not the feed.
            if let renderer = (dict["richShelfRenderer"] ?? dict["reelShelfRenderer"]) as? [String: Any] {
                walkShelf(renderer, depth: depth + 1)
                return true
            }
            if let section = dict["itemSectionRenderer"] as? [String: Any] {
                walkSection(section, depth: depth)
                return true
            }
            return false
        }

        /// Walks a History section with its header's date as the fallback published date.
        private mutating func walkSection(_ section: [String: Any], depth: Int) {
            let outerDate = sectionDate
            if let header = section["header"] as? [String: Any] {
                let headerTitle = api.extractSectionTitle(from: header)
                let date = headerTitle.flatMap { api.parseSectionDate($0) }
                sectionDate = date
                tubeLog.debug(
                    "parseVideoGroup: section '\(headerTitle ?? "nil", privacy: .public)' → date=\(date != nil ? "yes" : "nil", privacy: .public)"
                )
            }
            walk(section["contents"] as Any, depth: depth + 1)
            sectionDate = outerDate
        }

        private mutating func walkShelf(_ content: Any, depth: Int) {
            shelfNesting += 1
            walk(content, depth: depth)
            shelfNesting -= 1
        }

        /// A richItemRenderer's content: a video, a continuation, or an unknown type, which is
        /// logged and walked into.
        private mutating func walkRichItem(_ content: [String: Any], depth: Int) {
            if let item = api.videoItem(in: content) {
                record(item.video, key: "richItem/\(item.key)")
            } else if let token = InnerTubeAPI.continuationItemToken(in: content) {
                notePageToken(token)
            } else {
                let unknownKeys = content.keys.sorted().joined(separator: ",")
                tubeLog.notice("parseVideoGroup: unknown richItem content keys: [\(unknownKeys, privacy: .public)]")
                rendererMisses["richItem/unknown", default: 0] += 1
                for value in content.values { walk(value, depth: depth + 1) }
            }
        }

        private mutating func record(_ video: Video?, key: String) {
            guard var video else {
                rendererMisses[key, default: 0] += 1
                return
            }
            if video.publishedAt == nil { video.publishedAt = sectionDate }
            videos.append(video)
            rendererHits[key, default: 0] += 1
        }

        private mutating func notePageToken(_ token: String) {
            if shelfNesting == 0 { feedPageToken = token } else { shelfPageToken = token }
        }
    }

    /// `continuations[0].nextContinuationData.continuation` of a TVHTML5 renderer (grid, section
    /// list, shelf, horizontal list).
    nonisolated static func nextContinuationToken(in renderer: [String: Any]) -> String? {
        let first = (renderer["continuations"] as? [[String: Any]])?.first
        return (first?["nextContinuationData"] as? [String: Any])?["continuation"] as? String
    }

    // MARK: - Item renderers

    /// A feed item renderer that parses into a `Video`.
    struct VideoItemRenderer: Sendable {
        let key: String
        let parse: @Sendable (InnerTubeAPI, [String: Any]) -> Video?
    }

    /// Every item renderer that parses into a `Video`, in lookup order. `parseVideoGroup`, the
    /// Home shelf walker (`parseVideoGroupRows`) and `parseRelatedVideos` all find items here,
    /// so a new renderer type is added in this one place.
    static let videoItemRenderers: [VideoItemRenderer] = [
        // TVHTML5 (subs, history, home) — Android ItemWrapper.tileRenderer
        VideoItemRenderer(key: "tileRenderer") { $0.parseTileRenderer($1) },
        VideoItemRenderer(key: "videoRenderer") { $0.parseVideoRenderer($1) },
        VideoItemRenderer(key: "gridVideoRenderer") { $0.parseVideoRenderer($1) },
        VideoItemRenderer(key: "reelItemRenderer") { $0.parseReelItemRenderer($1) },
        VideoItemRenderer(key: "compactVideoRenderer") { $0.parseVideoRenderer($1) },
        // WEB VL<playlistId> browse (BUG-012: its own parser for shortBylineText/shortViewCountText)
        VideoItemRenderer(key: "playlistVideoRenderer") { $0.parsePlaylistVideoRenderer($1) },
        // WEB home v2, related videos (LockupItem in Android)
        VideoItemRenderer(key: "lockupViewModel") { $0.parseLockupViewModel($1) },
        // WEB search results: Shorts inside reelShelfRenderer items (2026-05-28)
        VideoItemRenderer(key: "shortsLockupViewModel") { $0.parseShortsLockupViewModel($1) },
    ]

    /// The item renderer in `dict` from `videoItemRenderers`: its key and its video (nil when it
    /// doesn't parse). nil when `dict` holds none of them.
    nonisolated func videoItem(in dict: [String: Any]) -> (key: String, video: Video?)? {
        for renderer in Self.videoItemRenderers {
            if let value = dict[renderer.key] as? [String: Any] {
                return (renderer.key, renderer.parse(self, value))
            }
        }
        return nil
    }
}
