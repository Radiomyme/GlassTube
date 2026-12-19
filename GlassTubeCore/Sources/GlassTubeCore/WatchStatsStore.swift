import Foundation
import Observation
import os

private let statsLog = Logger(subsystem: appSubsystem, category: "WatchStats")

// MARK: - WatchStatsStore
//
// Recap's month aggregates: the seconds the recorder measured, added into one `RecapMonth` per
// Gregorian month ("yyyy-MM", whatever the user's calendar setting), on this device only. Shorts
// count in their own totals and stay out of the channel and video tallies. A month keeps its
// biggest channels and videos up to `RecapLimits`. Once a list is full, a newcomer waits outside
// it (in memory) and takes the smallest entry's place only when it has more seconds; a channel
// outside the list counts in `otherChannelSeconds`, so totals stay exact. Months older than
// `limits.months` are dropped when a slice is recorded. Writes are throttled to one a minute (a
// slice comes every 30 s of playback); `persistNow()` writes at once.

@Observable
@MainActor
public final class WatchStatsStore: WatchSliceSink {
    public static let shared = WatchStatsStore()

    static let monthsKey = "st_recap_months"
    static let sinceKey = "st_recap_since"
    /// The shortest time between two throttled writes.
    static let persistInterval: TimeInterval = 60
    /// Longer titles are cut (in UTF-8 bytes, at a character) when stored, to keep months small.
    static let maxChannelTitleBytes = 30
    static let maxVideoTitleBytes = 60
    /// How many channels and videos left out of a full month are remembered, per list.
    static let pendingCapacity = 100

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
    /// Channels and videos outside the current month's full lists, and that month's key.
    @ObservationIgnored private var pendingMonthKey = ""
    @ObservationIgnored private var pendingChannels = PendingTallies<ChannelTally>(capacity: pendingCapacity)
    @ObservationIgnored private var pendingVideos = PendingTallies<VideoTally>(capacity: pendingCapacity)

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

    /// The calendar Recap buckets with: Gregorian, in `calendar`'s time zone. Month keys must not
    /// follow the user's calendar setting (Buddhist, Japanese, Islamic or Hebrew years and months
    /// would make other keys, and switching would prune the wrong months). `RecapStats` must read
    /// the months with this calendar too.
    public static func recapCalendar(matching calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }

    /// "yyyy-MM" of `date`: its Gregorian month in `calendar`'s time zone.
    public static func monthKey(for date: Date, calendar: Calendar) -> String {
        let parts = recapCalendar(matching: calendar).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// Adds `slice` to the month, day and hour it ended in, then writes if a minute has passed
    /// since the last write.
    public func record(_ slice: WatchSlice) {
        let watch = Int(slice.watchSeconds.rounded())
        let listen = Int(slice.listenSeconds.rounded())
        let total = watch + listen
        guard total > 0 || slice.countsAsPlay else { return }

        // Read each time: the user can move to another time zone.
        let calendar = Self.recapCalendar(matching: self.calendar)
        let key = Self.monthKey(for: slice.endedAt, calendar: calendar)
        if key != pendingMonthKey { forgetPending(monthKey: key) }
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
            // A video with neither a channel ID nor a channel title (opened before its details
            // came) counts in the totals only, not as a channel or a video without a name.
            if context.channelKey.isEmpty {
                month.otherChannelSeconds += total
            } else {
                addChannel(context, seconds: total, listenSeconds: listen, plays: plays, to: &month)
            }
            if !context.title.isEmpty { addVideo(context, seconds: total, to: &month) }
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
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes  // "AC/DC", not "AC\/DC"
            defaults.set(try encoder.encode(months), forKey: Self.monthsKey)
        } catch {
            statsLog.error("Couldn't save the Recap months: \(error.localizedDescription, privacy: .public)")
        }
        defaults.set(countingSince, forKey: Self.sinceKey)
        lastPersist = now()
        hasUnsavedChanges = false
    }

    /// Forgets one video's tally in every month (Remove from History), so its title leaves the
    /// Most-Watched Videos. The months' totals, channels and rhythm keep its seconds.
    public func forgetVideo(_ videoId: String) {
        _ = pendingVideos.take(videoId)
        let keys = months.filter { $0.value.videos[videoId] != nil }.map(\.key)
        guard !keys.isEmpty else { return }
        for key in keys { months[key]?.videos[videoId] = nil }
        hasUnsavedChanges = true
        persistNow()
    }

    /// Forgets every month and the counting start, in memory and on disk.
    public func clear() {
        months = [:]
        countingSince = nil
        hasUnsavedChanges = false
        forgetPending(monthKey: "")
        defaults.removeObject(forKey: Self.monthsKey)
        defaults.removeObject(forKey: Self.sinceKey)
    }

    // MARK: - Private

    private func addChannel(
        _ context: WatchContext, seconds: Int, listenSeconds: Int, plays: Int, to month: inout RecapMonth
    ) {
        let key = context.channelKey
        let listed = month.channels[key]
        let waiting = listed == nil ? pendingChannels.take(key) : nil
        var tally = listed ?? waiting ?? ChannelTally(title: "")
        let title = context.channelTitle.prefix(utf8Bytes: Self.maxChannelTitleBytes)
        if !title.isEmpty { tally.title = title }
        tally.seconds += seconds
        tally.listenSeconds += listenSeconds
        tally.plays += plays
        if tally.sampleVideoId == nil { tally.sampleVideoId = context.videoId }
        if listed != nil {
            month.channels[key] = tally
            return
        }
        // Outside the list, the channel's seconds count as other channels' until it gets in.
        month.otherChannelSeconds += seconds
        if waiting == nil { month.otherChannelCount += 1 }
        let admission = Self.admit(
            tally, key: key, into: &month.channels, cap: limits.channelsPerMonth, pending: &pendingChannels)
        guard case .admitted(let evicted) = admission else { return }
        month.otherChannelSeconds = max(month.otherChannelSeconds - tally.seconds, 0)
        month.otherChannelCount = max(month.otherChannelCount - 1, 0)
        if let evicted {
            month.otherChannelSeconds += evicted.seconds
            month.otherChannelCount += 1
        }
    }

    private func addVideo(_ context: WatchContext, seconds: Int, to month: inout RecapMonth) {
        let key = context.videoId
        let listed = month.videos[key]
        var tally = listed ?? pendingVideos.take(key) ?? VideoTally(title: "", channelTitle: "")
        let title = context.title.prefix(utf8Bytes: Self.maxVideoTitleBytes)
        if !title.isEmpty { tally.title = title }
        let channelTitle = context.channelTitle.prefix(utf8Bytes: Self.maxChannelTitleBytes)
        if !channelTitle.isEmpty { tally.channelTitle = channelTitle }
        tally.seconds += seconds
        if listed != nil {
            month.videos[key] = tally
        } else {
            _ = Self.admit(tally, key: key, into: &month.videos, cap: limits.videosPerMonth, pending: &pendingVideos)
        }
    }

    private enum Admission<Tally> {
        /// Left out: the tally waits in `pending`.
        case waiting
        /// In the list; `evicted` (now in `pending`) left it to make room.
        case admitted(evicted: Tally?)
    }

    /// Puts `tally`, for a key not in `tallies`, in `tallies` if there is room, or if it has more
    /// seconds than the smallest entry, which then leaves for `pending`. Otherwise `tally` waits in
    /// `pending`. So a newcomer can't push out a bigger entry, but gets in once it outgrows one.
    private static func admit<Tally: SecondsTally>(
        _ tally: Tally, key: String, into tallies: inout [String: Tally], cap: Int,
        pending: inout PendingTallies<Tally>
    ) -> Admission<Tally> {
        if tallies.count < cap {
            tallies[key] = tally
            return .admitted(evicted: nil)
        }
        guard let smallest = smallest(in: tallies), let smallestTally = tallies[smallest],
            tally.seconds > smallestTally.seconds
        else {
            pending.keep(tally, for: key)
            return .waiting
        }
        tallies.removeValue(forKey: smallest)
        tallies[key] = tally
        pending.keep(smallestTally, for: smallest)
        return .admitted(evicted: smallestTally)
    }

    /// The key with the fewest seconds (ties: the greatest key, so eviction is deterministic).
    private static func smallest<Tally: SecondsTally>(in tallies: [String: Tally]) -> String? {
        tallies.min { lhs, rhs in
            lhs.value.seconds != rhs.value.seconds ? lhs.value.seconds < rhs.value.seconds : lhs.key > rhs.key
        }?
        .key
    }

    /// Pending tallies belong to one month: a slice of another month starts afresh.
    private func forgetPending(monthKey: String) {
        pendingMonthKey = monthKey
        pendingChannels.removeAll()
        pendingVideos.removeAll()
    }

    /// Drops months before the oldest one `limits.months` keeps (counting this month), and any
    /// beyond that count by key order.
    private func pruneOldMonths() {
        let keep = max(limits.months, 1)
        let calendar = Self.recapCalendar(matching: self.calendar)
        if let oldest = calendar.date(byAdding: .month, value: -(keep - 1), to: now()) {
            let oldestKey = Self.monthKey(for: oldest, calendar: calendar)
            for key in months.keys where key < oldestKey { months.removeValue(forKey: key) }
        }
        for key in months.keys.sorted().dropLast(keep) { months.removeValue(forKey: key) }
    }
}

/// A channel or video tally, ranked by its seconds.
protocol SecondsTally {
    var seconds: Int { get }
}

extension ChannelTally: SecondsTally {}
extension VideoTally: SecondsTally {}

/// Tallies left out of a full month's list, in memory only: one watched again takes back a place
/// with all its seconds, and a channel isn't counted twice in `otherChannelCount`. The least
/// recently touched are forgotten first (their seconds stay in the month's totals).
struct PendingTallies<Tally> {
    let capacity: Int
    private var tallies: [String: Tally] = [:]
    /// Least recently touched first.
    private var order: [String] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    /// Removes and returns `key`'s tally.
    mutating func take(_ key: String) -> Tally? {
        guard let tally = tallies.removeValue(forKey: key) else { return nil }
        order.removeAll { $0 == key }
        return tally
    }

    mutating func keep(_ tally: Tally, for key: String) {
        if tallies.updateValue(tally, forKey: key) != nil { order.removeAll { $0 == key } }
        order.append(key)
        while order.count > capacity { tallies.removeValue(forKey: order.removeFirst()) }
    }

    mutating func removeAll() {
        tallies = [:]
        order = []
    }
}

extension String {
    /// The longest run of whole characters from the start that fits in `maxBytes` UTF-8 bytes.
    fileprivate func prefix(utf8Bytes maxBytes: Int) -> String {
        guard utf8.count > maxBytes else { return self }
        var used = 0
        var end = startIndex
        for character in self {
            used += character.utf8.count
            if used > maxBytes { break }
            end = index(after: end)
        }
        return String(self[..<end])
    }
}
