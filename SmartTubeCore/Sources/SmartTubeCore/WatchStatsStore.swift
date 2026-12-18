import Foundation
import Observation
import os

private let statsLog = Logger(subsystem: appSubsystem, category: "WatchStats")

// MARK: - WatchStatsStore
//
// Recap's month aggregates: the seconds the recorder measured, added into one `RecapMonth` per
// calendar month ("yyyy-MM"), on this device only. Shorts count in their own totals and stay out
// of the channel and video tallies. A month keeps its biggest channels and videos up to
// `RecapLimits`; an evicted channel's seconds move to `otherChannelSeconds`, so totals stay exact.
// Months older than `limits.months` are dropped when a slice is recorded. Writes are throttled to
// one a minute (a slice comes every 30 s of playback); `persistNow()` writes at once.

@Observable
@MainActor
public final class WatchStatsStore: WatchSliceSink {
    public static let shared = WatchStatsStore()

    static let monthsKey = "st_recap_months"
    static let sinceKey = "st_recap_since"
    /// The shortest time between two throttled writes.
    static let persistInterval: TimeInterval = 60
    /// Longer titles are cut when stored, to keep months small.
    static let maxChannelTitleLength = 40
    static let maxVideoTitleLength = 80

    /// Key: "yyyy-MM".
    public private(set) var months: [String: RecapMonth] = [:]
    /// When the first second was recorded: Recap shows "Counting since".
    public private(set) var countingSince: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let limits: RecapLimits
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var lastPersist: Date?
    @ObservationIgnored private var hasUnsavedChanges = false

    public init(
        defaults: UserDefaults = .standard, limits: RecapLimits = .current,
        calendar: Calendar = .autoupdatingCurrent, now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.limits = limits
        self.calendar = calendar
        self.now = now
        if let data = defaults.data(forKey: Self.monthsKey) {
            do {
                months = try [String: RecapMonth].decodeSkippingBadEntries(from: data)
            } catch {
                statsLog.error("Couldn't read the Recap months: \(error.localizedDescription, privacy: .public)")
            }
        }
        countingSince = defaults.object(forKey: Self.sinceKey) as? Date
    }

    /// "yyyy-MM" of `date` in `calendar`.
    public static func monthKey(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// Adds `slice` to the month, day and hour it ended in, then writes if a minute has passed
    /// since the last write.
    public func record(_ slice: WatchSlice) {
        let watch = Int(slice.watchSeconds.rounded())
        let listen = Int(slice.listenSeconds.rounded())
        let total = watch + listen
        guard total > 0 || slice.countsAsPlay else { return }

        let key = Self.monthKey(for: slice.endedAt, calendar: calendar)
        var month = months[key] ?? RecapMonth()
        let parts = calendar.dateComponents([.day, .hour], from: slice.endedAt)
        if let day = parts.day, month.daySeconds.indices.contains(day - 1) { month.daySeconds[day - 1] += total }
        if let hour = parts.hour, month.hourSeconds.indices.contains(hour) { month.hourSeconds[hour] += total }

        let context = slice.context
        let plays = slice.countsAsPlay ? 1 : 0
        if context.isShort {
            month.shortsSeconds += total
            month.shortsPlays += plays
        } else {
            month.watchSeconds += watch
            month.listenSeconds += listen
            month.plays += plays
            addChannel(context, seconds: total, listenSeconds: listen, plays: plays, to: &month)
            addVideo(context, seconds: total, to: &month)
        }
        months[key] = month
        if countingSince == nil {
            countingSince = slice.endedAt.addingTimeInterval(-(slice.watchSeconds + slice.listenSeconds))
        }
        pruneOldMonths()
        hasUnsavedChanges = true
        persistIfDue()
    }

    /// Writes unsaved changes, at most once per `persistInterval`.
    public func persistIfDue() {
        guard hasUnsavedChanges else { return }
        if let lastPersist, now().timeIntervalSince(lastPersist) < Self.persistInterval { return }
        persistNow()
    }

    /// Writes unsaved changes now (the player stops, the app goes to the background).
    public func persistNow() {
        guard hasUnsavedChanges else { return }
        do {
            defaults.set(try JSONEncoder().encode(months), forKey: Self.monthsKey)
        } catch {
            statsLog.error("Couldn't save the Recap months: \(error.localizedDescription, privacy: .public)")
        }
        defaults.set(countingSince, forKey: Self.sinceKey)
        lastPersist = now()
        hasUnsavedChanges = false
    }

    /// Forgets every month and the counting start, in memory and on disk.
    public func clear() {
        months = [:]
        countingSince = nil
        hasUnsavedChanges = false
        defaults.removeObject(forKey: Self.monthsKey)
        defaults.removeObject(forKey: Self.sinceKey)
    }

    // MARK: - Private

    private func addChannel(
        _ context: WatchContext, seconds: Int, listenSeconds: Int, plays: Int, to month: inout RecapMonth
    ) {
        let key = context.channelKey
        var tally = month.channels[key] ?? ChannelTally(title: "")
        let title = String(context.channelTitle.prefix(Self.maxChannelTitleLength))
        if !title.isEmpty { tally.title = title }
        tally.seconds += seconds
        tally.listenSeconds += listenSeconds
        tally.plays += plays
        if tally.sampleVideoId == nil { tally.sampleVideoId = context.videoId }
        month.channels[key] = tally

        while month.channels.count > limits.channelsPerMonth,
            let smallest = Self.smallest(in: month.channels, sparing: key, seconds: \.seconds)
        {
            month.otherChannelSeconds += month.channels.removeValue(forKey: smallest)?.seconds ?? 0
            month.otherChannelCount += 1
        }
    }

    private func addVideo(_ context: WatchContext, seconds: Int, to month: inout RecapMonth) {
        let key = context.videoId
        var tally = month.videos[key] ?? VideoTally(title: "", channelTitle: "")
        let title = String(context.title.prefix(Self.maxVideoTitleLength))
        if !title.isEmpty { tally.title = title }
        let channelTitle = String(context.channelTitle.prefix(Self.maxChannelTitleLength))
        if !channelTitle.isEmpty { tally.channelTitle = channelTitle }
        tally.seconds += seconds
        month.videos[key] = tally

        while month.videos.count > limits.videosPerMonth,
            let smallest = Self.smallest(in: month.videos, sparing: key, seconds: \.seconds)
        {
            month.videos.removeValue(forKey: smallest)
        }
    }

    /// The key with the fewest seconds (ties: the greatest key, so eviction is deterministic),
    /// other than `spared`: the entry just added must get a chance to grow.
    private static func smallest<Tally>(
        in tallies: [String: Tally], sparing spared: String, seconds: KeyPath<Tally, Int>
    ) -> String? {
        tallies.filter { $0.key != spared }
            .min { lhs, rhs in
                let left = lhs.value[keyPath: seconds]
                let right = rhs.value[keyPath: seconds]
                return left != right ? left < right : lhs.key > rhs.key
            }?
            .key
    }

    /// Drops months before the oldest one `limits.months` keeps (counting this month), and any
    /// beyond that count by key order.
    private func pruneOldMonths() {
        let keep = max(limits.months, 1)
        if let oldest = calendar.date(byAdding: .month, value: -(keep - 1), to: now()) {
            let oldestKey = Self.monthKey(for: oldest, calendar: calendar)
            for key in months.keys where key < oldestKey { months.removeValue(forKey: key) }
        }
        for key in months.keys.sorted().dropLast(keep) { months.removeValue(forKey: key) }
    }
}
