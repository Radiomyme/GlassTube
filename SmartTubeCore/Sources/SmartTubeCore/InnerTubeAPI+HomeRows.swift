import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Multi-shelf home row parser

extension InnerTubeAPI {

    /// Title of the Home feed's grid row and of its flat fallback.
    static let homeFeedTitle = "Home"

    /// The Home feed as rows: each `richShelfRenderer` or `reelShelfRenderer` becomes a row,
    /// and the feed's own grid items (signed-out Home lists them between the shelves) the first
    /// one, which carries the feed's next page. Without shelves, the flat parser's one group.
    nonisolated func parseVideoGroupRows(from json: [String: Any]) -> [VideoGroup] {
        var walker = HomeRowsWalker(api: self)
        walker.walk(json, depth: 0)
        var rows = walker.rows
        if rows.isEmpty {
            tubeLog.notice("parseVideoGroupRows: no richShelfRenderer/reelShelfRenderer rows — using the flat parser")
            return (try? parseVideoGroup(from: json, title: Self.homeFeedTitle)).map { [$0] } ?? []
        }
        if !walker.gridVideos.isEmpty {
            rows.insert(VideoGroup(title: Self.homeFeedTitle, videos: walker.gridVideos, layout: .row), at: 0)
        }
        // On the last row, so the Home feed pages on.
        if let token = walker.nextPageToken { rows[rows.count - 1].nextPageToken = token }
        return rows
    }

    /// Renderer keys of ad and promoted slots: skipped, logged only at debug level.
    private static let adRendererKeys: Set<String> = [
        "adSlotRenderer", "adRenderer", "promotedSparklesVideoRenderer", "promotedVideoRenderer",
        "adBreakServiceRenderer", "movingThumbnailRenderer",
    ]

    private nonisolated static func isAd(_ keys: [String]) -> Bool {
        keys.contains { adRendererKeys.contains($0) }
    }

    /// `object` as JSON for the log, cut at 2000 characters.
    private nonisolated static func logDump(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
            let json = String(data: data, encoding: .utf8)
        else { return "<unserializable>" }
        return json.count > 2000 ? String(json.prefix(2000)) + "\n...(truncated)" : json
    }

    /// Walks the Home feed for `parseVideoGroupRows`, collecting its shelves, its own grid
    /// items and page tokens.
    private struct HomeRowsWalker {
        let api: InnerTubeAPI
        private(set) var rows: [VideoGroup] = []
        private(set) var gridVideos: [Video] = []
        /// The feed's continuation wins over one found inside a section, which pages the section.
        private var feedToken: String?
        private var sectionToken: String?
        private var sectionNesting = 0

        var nextPageToken: String? { feedToken ?? sectionToken }

        mutating func walk(_ object: Any, depth: Int) {
            guard depth < 50 else {
                tubeLog.warning("parseHomeSections: walk depth limit (50) reached — skipping subtree")
                return
            }
            if let array = object as? [Any] {
                for item in array { walk(item, depth: depth + 1) }
                return
            }
            guard let dict = object as? [String: Any] else { return }
            for (shelfKey, itemsKey) in [("richShelfRenderer", "contents"), ("reelShelfRenderer", "items")] {
                if let shelf = dict[shelfKey] as? [String: Any] {
                    addRow(shelf, items: shelf[itemsKey] as Any)
                    return
                }
            }
            if let token = InnerTubeAPI.continuationItemToken(in: dict) {
                notePageToken(token)
                return
            }
            // The feed's own grid items, outside any shelf.
            if let item = dict["richItemRenderer"] as? [String: Any] {
                if let content = item["content"] as? [String: Any],
                    let token = InnerTubeAPI.continuationItemToken(in: content)
                {
                    notePageToken(token)
                } else if sectionNesting == 0 {
                    gridVideos += api.shelfVideos(in: dict, depth: 0)
                }
                return
            }
            if let section = dict["richSectionRenderer"] as? [String: Any],
                let content = section["content"] as? [String: Any]
            {
                walkSection(dict, content: content, depth: depth)
                return
            }
            for value in dict.values { walk(value, depth: depth + 1) }
        }

        private mutating func addRow(_ shelf: [String: Any], items: Any) {
            let videos = api.shelfVideos(in: items, depth: 0)
            guard !videos.isEmpty else { return }
            let title = (shelf["title"] as? [String: Any]).flatMap { api.extractText($0) }
            rows.append(VideoGroup(title: title, videos: videos, layout: .row))
        }

        /// A richSectionRenderer: walked into unless it wraps an ad. Ads and promos often come
        /// as a richSectionRenderer around a non-shelf renderer, so one whose content isn't a
        /// shelf is logged, to add its key to the ad list if it is one.
        private mutating func walkSection(_ dict: [String: Any], content: [String: Any], depth: Int) {
            let contentKeys = content.keys.sorted()
            if InnerTubeAPI.isAd(contentKeys) {
                tubeLog.debug("walk: skipping ad richSectionRenderer content keys=\(contentKeys, privacy: .public)")
                return
            }
            if !contentKeys.contains("richShelfRenderer") {
                tubeLog.notice(
                    "walk: unrecognised richSectionRenderer — add key to adRendererKeys if it is an ad\nkeys=\(contentKeys, privacy: .public)\nJSON=\(InnerTubeAPI.logDump(content), privacy: .public)"
                )
            }
            sectionNesting += 1
            for value in dict.values { walk(value, depth: depth + 1) }
            sectionNesting -= 1
        }

        private mutating func notePageToken(_ token: String) {
            if sectionNesting == 0 { feedToken = token } else { sectionToken = token }
        }
    }

    /// The videos of a shelf's items, in order, skipping ads. An unknown richItemRenderer is
    /// logged, to add its key to the ad list if it is one, and walked into.
    private nonisolated func shelfVideos(in object: Any, depth: Int) -> [Video] {
        guard depth < 50 else {
            tubeLog.warning("walkShelfContents: depth limit (50) reached — skipping subtree")
            return []
        }
        if let array = object as? [Any] {
            return array.flatMap { shelfVideos(in: $0, depth: depth + 1) }
        }
        guard let dict = object as? [String: Any] else { return [] }
        if let item = videoItem(in: dict) { return item.video.map { [$0] } ?? [] }
        guard let content = (dict["richItemRenderer"] as? [String: Any])?["content"] as? [String: Any] else {
            let keys = dict.keys.sorted()
            if Self.isAd(keys) {
                tubeLog.debug("walkShelfContents: skipping ad renderer keys=\(keys, privacy: .public)")
                return []
            }
            return dict.values.flatMap { shelfVideos(in: $0, depth: depth + 1) }
        }
        if let item = videoItem(in: content) { return item.video.map { [$0] } ?? [] }
        // A shelf's own "more" entry; the feed's token is read by the walker.
        if content["continuationItemRenderer"] != nil { return [] }
        let keys = content.keys.sorted()
        if Self.isAd(keys) {
            tubeLog.debug("walkShelfContents: skipping ad richItemRenderer keys=\(keys, privacy: .public)")
            return []
        }
        tubeLog.notice(
            "walkShelfContents: unrecognised richItemRenderer — add key to adRendererKeys if it is an ad\nkeys=\(keys, privacy: .public)\nJSON=\(Self.logDump(content), privacy: .public)"
        )
        return content.values.flatMap { shelfVideos(in: $0, depth: depth + 1) }
    }

    /// The token of `dict["continuationItemRenderer"]`'s continuation command, if any.
    static func continuationItemToken(in dict: [String: Any]) -> String? {
        let item = dict["continuationItemRenderer"] as? [String: Any]
        let endpoint = item?["continuationEndpoint"] as? [String: Any]
        return (endpoint?["continuationCommand"] as? [String: Any])?["token"] as? String
    }
}
