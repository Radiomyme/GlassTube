import Foundation
import Observation

// MARK: - LocalWatchHistoryStore
//
// GlassTube's sign-in (Google device-code flow) yields no YouTube *web* session cookies, so
// YouTube doesn't reliably credit playback to the account's real history even with the
// account-bound tracking added in PR #152. So the app also
// keeps its own on-device history: every video that starts playing (outside Incognito, with
// Watch History enabled) is recorded here and shown at the top of the History tab.
// Nothing here talks to YouTube.

public struct LocalWatchHistoryEntry: Codable, Equatable, Sendable {
    public let video: Video
    public let watchedAt: Date
    /// Seconds really watched or listened to, measured on this device; nil for an entry saved
    /// before the app measured them, or a video opened but not played yet.
    public var watchedSeconds: Double?

    public init(video: Video, watchedAt: Date, watchedSeconds: Double? = nil) {
        self.video = video
        self.watchedAt = watchedAt
        self.watchedSeconds = watchedSeconds
    }
}

@Observable
@MainActor
public final class LocalWatchHistoryStore {
    public static let shared = LocalWatchHistoryStore()

    public static let maxEntries = 300
    // The pre-GlassTube name, kept: it's saved on the device, and a new one would lose what's there.
    private static let defaultsKey = "com.smarttube.localWatchHistory"
    /// `localWatchHistoryDidClear`'s `userInfo` key for the one video `remove(videoId:)` removed.
    nonisolated public static let removedVideoIdKey = "videoId"
    /// The shortest time between two writes caused by `addWatchTime` (a slice comes every 30 s
    /// of playback, and each write re-encodes the whole history).
    static let watchTimePersistInterval: TimeInterval = 60

    /// Most recent first, unique by video id.
    public private(set) var entries: [LocalWatchHistoryEntry] = []

    /// Told the video's ID after `remove(videoId:)`: `LocalProfile` takes the video out of
    /// Recap's Most-Watched Videos too.
    @ObservationIgnored public var didRemoveVideo: (@MainActor (String) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var lastPersist: Date?
    @ObservationIgnored private var hasUnsavedChanges = false

    public init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        if let data = defaults.data(forKey: Self.defaultsKey),
            let decoded = try? [LocalWatchHistoryEntry].decodeSkippingBadEntries(from: data)
        {
            entries = decoded
        }
    }

    /// Records `video` as watched now, moving it to the front if already present and
    /// evicting the oldest entries beyond `maxEntries`. Only identity/display fields are
    /// kept — per-fetch state like tracking tokens is dropped so stale tokens are never
    /// replayed from disk.
    /// A re-watched video keeps the seconds measured so far.
    public func record(_ video: Video, at date: Date = Date()) {
        let watchedSeconds = entries.first { $0.video.id == video.id }?.watchedSeconds
        entries.removeAll { $0.video.id == video.id }
        entries.insert(
            LocalWatchHistoryEntry(video: video.slimmedForStorage, watchedAt: date, watchedSeconds: watchedSeconds),
            at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
        persist()
    }

    /// Completes an entry recorded with only the video's ID (a video opened from the Top Shelf
    /// before Home had loaded) once the player has its title, channel, thumbnail and length.
    /// An entry that has its title gets only a missing channel ID or length (feeds don't always
    /// give them). The entry keeps its place, time and seconds.
    public func fillIn(_ video: Video) {
        guard let index = entries.firstIndex(where: { $0.video.id == video.id }) else { return }
        let entry = entries[index]
        var stored = entry.video
        if stored.title.isEmpty {
            guard !video.title.isEmpty else { return }
            stored = video.slimmedForStorage
        } else {
            var changed = false
            if stored.channelId?.isEmpty ?? true, let channelId = video.channelId, !channelId.isEmpty {
                stored.channelId = channelId
                changed = true
            }
            if (stored.duration ?? 0) <= 0, let duration = video.duration, duration > 0 {
                stored.duration = duration
                changed = true
            }
            guard changed else { return }
        }
        entries[index] = LocalWatchHistoryEntry(
            video: stored, watchedAt: entry.watchedAt, watchedSeconds: entry.watchedSeconds)
        persist()
    }

    /// Adds measured seconds to the video's entry, which keeps its place and time. A video
    /// that isn't in the history is ignored. Writes at most once per `watchTimePersistInterval`;
    /// `persistNow()` writes the rest.
    public func addWatchTime(videoId: String, seconds: Double) {
        guard seconds > 0, let index = entries.firstIndex(where: { $0.video.id == videoId }) else { return }
        entries[index].watchedSeconds = (entries[index].watchedSeconds ?? 0) + seconds
        hasUnsavedChanges = true
        if let lastPersist, now().timeIntervalSince(lastPersist) < Self.watchTimePersistInterval { return }
        persist()
    }

    /// Writes seconds `addWatchTime` hasn't written yet (the player stops, the app goes to the
    /// background).
    public func persistNow() {
        guard hasUnsavedChanges else { return }
        persist()
    }

    /// Forgets one video and posts `localWatchHistoryDidClear` with its ID in `userInfo`, so the
    /// screens that copied the history drop it. `didRemoveVideo` hears of it first.
    public func remove(videoId: String) {
        guard entries.contains(where: { $0.video.id == videoId }) else { return }
        entries.removeAll { $0.video.id == videoId }
        persist()
        didRemoveVideo?(videoId)
        NotificationCenter.default.post(
            name: .localWatchHistoryDidClear, object: self, userInfo: [Self.removedVideoIdKey: videoId])
    }

    /// Forgets every entry and posts `localWatchHistoryDidClear`, so the screens that copied
    /// them (Home's Continue Watching, Library's History) drop them at once.
    public func clear() {
        entries = []
        persist()
        NotificationCenter.default.post(name: .localWatchHistoryDidClear, object: self)
    }

    /// Videos in the History tab's shape: local entries first (newest first).
    public var videos: [Video] { entries.map(\.video) }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
        lastPersist = now()
        hasUnsavedChanges = false
    }
}

public extension Notification.Name {
    /// The local history was cleared, or one entry was removed; the object is the store.
    /// `LocalWatchHistoryStore.clear()` posts no `userInfo`; `remove(videoId:)` puts the video's
    /// ID under `LocalWatchHistoryStore.removedVideoIdKey`. Screens reload either way.
    static let localWatchHistoryDidClear = Notification.Name("com.radiomyme.glasstube.localWatchHistoryDidClear")
}

extension Video {
    /// What a stored list (history, the queue) needs to show and play the video. Stores in
    /// UserDefaults keep this, not the full value: tvOS ends an app whose defaults pass 1 MB.
    var slimmedForStorage: Video {
        Video(
            id: id, title: title, channelTitle: channelTitle,
            channelId: channelId, thumbnailURL: thumbnailURL,
            duration: duration, isLive: isLive, isShort: isShort)
    }
}
