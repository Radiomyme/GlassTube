import Foundation
import Observation
import os

private let feedbackLog = Logger(subsystem: appSubsystem, category: "LocalFeedbackStore")

// MARK: - LocalFeedbackStore
//
// Likes, dislikes and "Not Interested" kept on this device, by video ID. Signed out, the
// player's Like and Dislike live only here (they used to flip back after one round trip). These
// are explicit user actions, so they are kept whatever the Watch History setting; signing in
// or out never erases them. Nothing here talks to YouTube.

@Observable
@MainActor
public final class LocalFeedbackStore {
    public static let shared = LocalFeedbackStore()

    /// How many videos the store remembers: UserDefaults is small on Apple TV (tvOS warns at
    /// 512 KB and ends the app at 1 MB; the whole local profile must fit in 100 KB there).
    #if os(tvOS)
    public static let defaultCapacity = 150
    #else
    public static let defaultCapacity = 400
    #endif

    static let defaultsKey = "st_local_feedback"
    /// A longer channel name is cut to this many UTF-8 bytes (the stored JSON writes non-ASCII
    /// as raw UTF-8), so an entry's size has a bound whatever the script.
    static let maxChannelTitleBytes = 60

    /// By video ID.
    public private(set) var entries: [String: LocalFeedback] = [:]

    private let defaults: UserDefaults
    private let capacity: Int
    private let now: () -> Date

    public init(
        defaults: UserDefaults = .standard, capacity: Int = defaultCapacity, now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.capacity = max(1, capacity)
        self.now = now
        if let data = defaults.data(forKey: Self.defaultsKey) {
            do {
                entries = try [String: LocalFeedback].decodeSkippingBadEntries(from: data)
            } catch {
                feedbackLog.error("load failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The vote kept for `videoId`: `.like` or `.dislike`; nil when there is none (or only a
    /// Not Interested).
    public func vote(for videoId: String) -> LikeStatus? {
        switch entries[videoId]?.kind {
        case .like: .like
        case .dislike: .dislike
        case .notInterested, nil: nil
        }
    }

    /// `.like` and `.dislike` store or replace the video's entry; `.none` removes a like or
    /// dislike (a Not Interested stays).
    public func setVote(_ status: LikeStatus, for video: Video) {
        switch status {
        case .like: store(.like, for: video)
        case .dislike: store(.dislike, for: video)
        case .none:
            guard let kind = entries[video.id]?.kind, kind != .notInterested else { return }
            entries[video.id] = nil
            changed(videoId: video.id)
        }
    }

    /// Keeps `video` out of the device's suggestions.
    public func markNotInterested(_ video: Video) {
        store(.notInterested, for: video)
    }

    /// Videos kept out of the device's suggestions: the Not Interested and the disliked ones.
    public var hiddenVideoIDs: Set<String> {
        Set(entries.lazy.filter { $0.value.kind != .like }.map(\.key))
    }

    /// Videos marked Not Interested: Home leaves them out of every row but Continue Watching.
    public var notInterestedVideoIDs: Set<String> { videoIDs(of: .notInterested) }

    /// Disliked videos: Home leaves them out of its suggestions only.
    public var dislikedVideoIDs: Set<String> { videoIDs(of: .dislike) }

    private func videoIDs(of kind: LocalFeedback.Kind) -> Set<String> {
        Set(entries.lazy.filter { $0.value.kind == kind }.map(\.key))
    }

    /// Forgets every entry.
    public func clear() {
        entries = [:]
        persist()
        NotificationCenter.default.post(name: .localFeedbackDidChange, object: self)
    }

    private func store(_ kind: LocalFeedback.Kind, for video: Video) {
        // Whole seconds: a shorter number in the stored JSON, and precise enough to order entries.
        let at = Date(timeIntervalSinceReferenceDate: now().timeIntervalSinceReferenceDate.rounded())
        entries[video.id] = LocalFeedback(
            kind: kind, channelKey: video.channelKey,
            channelTitle: Self.cut(video.channelTitle), at: at)
        if entries.count > capacity {
            // The oldest first; never the entry just stored, whatever the clock says.
            let oldest = entries.filter { $0.key != video.id }.sorted { $0.value.at < $1.value.at }
                .prefix(entries.count - capacity)
            for (videoId, _) in oldest { entries[videoId] = nil }
        }
        changed(videoId: video.id)
    }

    /// `title`'s longest prefix of whole characters within `maxChannelTitleBytes` UTF-8 bytes.
    static func cut(_ title: String) -> String {
        guard title.utf8.count > maxChannelTitleBytes else { return title }
        var bytes = 0
        var end = title.startIndex
        for character in title {
            bytes += character.utf8.count
            if bytes > maxChannelTitleBytes { break }
            end = title.index(after: end)
        }
        return String(title[..<end])
    }

    private func changed(videoId: String) {
        persist()
        NotificationCenter.default.post(name: .localFeedbackDidChange, object: self, userInfo: ["videoId": videoId])
    }

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(entries), forKey: Self.defaultsKey)
        } catch {
            feedbackLog.error("persist failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension Notification.Name {
    /// Posted by `LocalFeedbackStore` when an entry changes (`userInfo["videoId"]`: the video's
    /// ID) or when it is cleared (no `userInfo`). The object is the store.
    public static let localFeedbackDidChange = Notification.Name("com.radiomyme.glasstube.localFeedbackDidChange")
}
