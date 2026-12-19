import Foundation

// MARK: - LocalFeedback
//
// A vote (like, dislike) or a "Not Interested" kept on this device, for one video. Signed out,
// it is the only record of the vote: YouTube never sees it. Signed in, it is kept beside the
// account's vote, so the device's taste learns from it too.

/// One video's feedback, as `LocalFeedbackStore` keeps it (keyed by the video ID).
public struct LocalFeedback: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case like, dislike, notInterested
    }

    public var kind: Kind
    /// The video's channel (`Video.channelKey`).
    public var channelKey: String
    public var channelTitle: String
    /// When the user gave it.
    public var at: Date

    public init(kind: Kind, channelKey: String, channelTitle: String, at: Date) {
        self.kind = kind
        self.channelKey = channelKey
        self.channelTitle = channelTitle
        self.at = at
    }

    /// Short keys: the store holds hundreds of entries in UserDefaults.
    private enum CodingKeys: String, CodingKey {
        case kind = "k"
        case channelKey = "c"
        case channelTitle = "n"
        case at = "t"
    }

    /// Only the kind is required: a key another release doesn't write gets its default.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        channelKey = try c.decodeIfPresent(String.self, forKey: .channelKey) ?? ""
        channelTitle = try c.decodeIfPresent(String.self, forKey: .channelTitle) ?? ""
        at = try c.decodeIfPresent(Date.self, forKey: .at) ?? .distantPast
    }
}

extension Video {
    /// The channel's stable key in the local stores: its ID, else "t:" + title (some feeds lack IDs).
    public var channelKey: String {
        if let channelId, !channelId.isEmpty { return channelId }
        return "t:\(channelTitle)"
    }
}
