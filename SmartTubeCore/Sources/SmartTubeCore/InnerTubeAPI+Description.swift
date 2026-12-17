import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Title and description from a `/next` response
//
// The player clients' `/player` requests carry no language, so YouTube answers with the title
// and description in the language it picks (the uploader's translation into the viewer's, where
// there is one). The WEB `/next` is asked for English, like the feeds whose titles the cards show.

extension InnerTubeAPI {

    /// The WEB response's `videoSecondaryInfoRenderer` description, or `nil` when it has none.
    nonisolated func parseDescription(from json: [String: Any]) -> String? {
        guard let info = JSONSearch.firstDictionary(forKey: "videoSecondaryInfoRenderer", in: json, maxDepth: 30)
        else {
            tubeLog.notice("parseDescription: no videoSecondaryInfoRenderer in /next response")
            return nil
        }
        let text =
            (info["attributedDescription"] as? [String: Any])?["content"] as? String
            ?? (info["description"] as? [String: Any]).flatMap { extractText($0) }
        return text?.isEmpty == false ? text : nil
    }

    /// The WEB response's `videoPrimaryInfoRenderer` title, or `nil` when it has none.
    nonisolated func parseTitle(from json: [String: Any]) -> String? {
        guard let info = JSONSearch.firstDictionary(forKey: "videoPrimaryInfoRenderer", in: json, maxDepth: 30) else {
            tubeLog.notice("parseTitle: no videoPrimaryInfoRenderer in /next response")
            return nil
        }
        guard let title = (info["title"] as? [String: Any]).flatMap({ extractText($0) }), !title.isEmpty
        else { return nil }
        return title
    }
}
