import Foundation

// MARK: - YouTubeRSS
//
// Public Atom feeds, no authentication. The uploads playlist ID is the channel ID with "UC" replaced by "UU";
// a channel_id= URL covers channels that don't follow that mapping.

public enum YouTubeRSS {

    // MARK: - Playlist ID derivation

    /// Converts a YouTube channel ID ("UCxxxx") to its uploads playlist ID ("UUxxxx").
    /// YouTube's RSS playlist feed uses this ID, not the channel ID directly.
    public static func uploadsPlaylistId(from channelId: String) -> String {
        guard channelId.hasPrefix("UC") else { return channelId }
        return "UU" + channelId.dropFirst(2)
    }

    // MARK: - Feed URLs

    /// Primary feed URL: uses the uploads playlist ID.
    /// Returns the last ~15 videos from the channel.
    public static func feedURL(for channelId: String) -> URL {
        videosFeedURL(queryName: "playlist_id", value: uploadsPlaylistId(from: channelId))
    }

    /// Fallback feed URL: uses the channel ID directly.
    /// Used when the playlist variant returns 404 (e.g. handle-based or legacy channels).
    public static func fallbackFeedURL(for channelId: String) -> URL {
        videosFeedURL(queryName: "channel_id", value: channelId)
    }

    // MARK: - Shorts feed URLs

    /// Converts a YouTube channel ID ("UCxxxx") to its Shorts playlist ID ("UUSHxxxx").
    /// NOTE: This is undocumented YouTube behaviour — treat as best-effort. If YouTube
    /// changes the prefix, the Shorts feed returns empty/nil and enrichment is skipped.
    public static func shortsPlaylistId(from channelId: String) -> String {
        guard channelId.hasPrefix("UC") else { return channelId }
        return "UUSH" + channelId.dropFirst(2)
    }

    public static func shortsFeedURL(for channelId: String) -> URL {
        videosFeedURL(queryName: "playlist_id", value: shortsPlaylistId(from: channelId))
    }

    private static func videosFeedURL(queryName: String, value: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/feeds/videos.xml"
        components.queryItems = [URLQueryItem(name: queryName, value: value)]
        guard let url = components.url else {
            preconditionFailure("Invalid YouTube RSS feed components for \(queryName)=\(value)")
        }
        return url
    }
}
