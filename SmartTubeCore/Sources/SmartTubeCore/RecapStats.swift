import Foundation

// MARK: - RecapPersona

/// A one-line portrait of how the user watched in a period.
public enum RecapPersona: Sendable, Equatable {
    case nightOwl
    case listener
    case genreFan(Genre)
    case loyal(channel: String)
    case explorer
    case shortsSurfer
    case balanced

    /// The localized name, e.g. "Night Owl" or "Music Fan".
    public var displayName: String {
        switch self {
        case .nightOwl: String(localized: "Night Owl")
        case .listener: String(localized: "Background Listener")
        case .genreFan(let genre): String(localized: "\(genre.displayName) Fan")
        case .loyal(let channel): String(localized: "Loyal to \(channel)")
        case .explorer: String(localized: "Explorer")
        case .shortsSurfer: String(localized: "Shorts Surfer")
        case .balanced: String(localized: "Balanced Viewer")
        }
    }
}

// MARK: - Recap rows

/// One bar of the Recap chart: a day of a month, or a month of a year.
public struct RecapBar: Sendable, Equatable {
    /// The day of the month (1…31) or the month of the year (1…12).
    public var index: Int
    /// Everything but listening (videos and Shorts). A day bar holds its whole total here: the
    /// store keeps one total per day, not the listening part.
    public var watchSeconds: Int
    public var listenSeconds: Int

    public var totalSeconds: Int { watchSeconds + listenSeconds }
}

public struct RecapChannel: Sendable, Equatable {
    public var key: String
    public var title: String
    /// Watch + listen (Shorts are not tallied per channel).
    public var seconds: Int
    public var plays: Int
    /// `seconds` over the period's watch + listen seconds.
    public var share: Double
    public var sampleVideoId: String?
}

public struct RecapGenre: Sendable, Equatable {
    public var genre: Genre
    public var seconds: Int
    /// `seconds` over the period's watch + listen seconds.
    public var share: Double
}

public struct RecapVideo: Sendable, Equatable {
    public var id: String
    public var title: String
    public var channelTitle: String
    public var seconds: Int
}

// MARK: - RecapStats
//
// What a Recap shows, computed from `WatchStatsStore`'s month aggregates and the channel genres.
// Pure: the same months, genres and `now` always give the same stats. A year merges its months:
// totals are exact; top channels and videos can be slightly low when a month evicted one of them.

public struct RecapStats: Sendable, Equatable {
    /// Below this total a Recap shows "come back later" instead of its cards (10 min).
    public static let minimumSeconds = 600
    /// A day counts as active (and in a streak) from 5 min.
    public static let activeDaySeconds = 300
    /// The previous month (its same days, for the current month) needs 10 min for a "vs last
    /// month" figure.
    public static let changeBaseSeconds = 600
    /// How many channels, genres and videos the top lists hold.
    public static let topCount = 5
    /// How many personas besides the main one are kept as traits.
    public static let traitCount = 2
    /// The night owl's hours, 22:00 to 03:59.
    public static let nightHours: Set<Int> = [22, 23, 0, 1, 2, 3]

    public let period: RecapPeriod
    public let countingSince: Date?
    /// Video mode, regular and live videos.
    public let watchSeconds: Int
    /// Listening mode, regular and live videos.
    public let listenSeconds: Int
    public let shortsSeconds: Int
    public let plays: Int
    public let shortsPlays: Int
    public var totalSeconds: Int { watchSeconds + listenSeconds + shortsSeconds }
    /// A month: days 1 to today (every day for a past month). A year: months 1 to the current one.
    public let series: [RecapBar]
    /// The hour of the day with the most seconds; nil when nothing was counted.
    public let peakHour: Int?
    /// Days (up to today) with at least `activeDaySeconds`.
    public let activeDays: Int
    /// The longest run of active days, across month boundaries within the period.
    public let longestStreak: Int
    /// Tallied channels plus the ones counted outside the tallies (approximate for a year).
    public let channelCount: Int
    public let topChannels: [RecapChannel]
    /// From channel seconds × each channel's genre; channels without a genre count as `.other`.
    public let topGenres: [RecapGenre]
    public let topVideos: [RecapVideo]
    /// A month only: the total's change versus the previous month (0.25 = +25 %), when the
    /// compared part of that month has at least `changeBaseSeconds`. The current month is compared
    /// with the same days of the previous month (1–18 December against 1–18 November); a past
    /// month with the whole previous month.
    public let change: Double?
    public let persona: RecapPersona
    /// Other personas that match, in rule order, at most `traitCount`.
    public let traits: [RecapPersona]
    public var hasEnoughData: Bool { totalSeconds >= Self.minimumSeconds }

    // swiftlint:disable function_parameter_count - every input is a separate, injected fact
    /// The stats of `period` from `months` (keyed "yyyy-MM", as `WatchStatsStore` keeps them) and
    /// `channelGenres` (keyed by channel key). `now` limits the chart, active days and streak to
    /// the days that have begun. Months and days are Gregorian in `calendar`'s time zone.
    public static func make(
        period: RecapPeriod, months: [String: RecapMonth], channelGenres: [String: Genre],
        countingSince: Date?, now: Date, calendar: Calendar
    ) -> RecapStats {
        // swiftlint:enable function_parameter_count
        let calendar = RecapPeriod.gregorianCalendar(matching: calendar)
        let periodMonths = period.monthKeys().compactMap { months[$0] }
        let watch = periodMonths.reduce(0) { $0 + $1.watchSeconds }
        let listen = periodMonths.reduce(0) { $0 + $1.listenSeconds }
        let shorts = periodMonths.reduce(0) { $0 + $1.shortsSeconds }
        let total = watch + listen + shorts
        let days = elapsedDays(of: period, months: months, now: now, calendar: calendar)
        let hours = periodMonths.reduce(into: [Int](repeating: 0, count: RecapMonth.hourCount)) { sums, month in
            for (hour, seconds) in month.hourSeconds.enumerated() where sums.indices.contains(hour) {
                sums[hour] += seconds
            }
        }
        let channels = mergedChannels(periodMonths)
        let regularSeconds = watch + listen
        let topChannels = rankedChannels(channels, regularSeconds: regularSeconds)
        let genres = rankedGenres(
            channels, otherSeconds: periodMonths.reduce(0) { $0 + $1.otherChannelSeconds },
            channelGenres: channelGenres, regularSeconds: regularSeconds)
        let channelCount = channels.count + periodMonths.reduce(0) { $0 + $1.otherChannelCount }
        let personas = matchingPersonas(
            PersonaInputs(
                total: total, watch: watch, listen: listen, shorts: shorts, hours: hours,
                genres: genres, topChannel: topChannels.first, channelCount: channelCount))
        return RecapStats(
            period: period, countingSince: countingSince,
            watchSeconds: watch, listenSeconds: listen, shortsSeconds: shorts,
            plays: periodMonths.reduce(0) { $0 + $1.plays },
            shortsPlays: periodMonths.reduce(0) { $0 + $1.shortsPlays },
            series: series(of: period, months: months, days: days),
            peakHour: peakHour(hours),
            activeDays: days.reduce(0) { $0 + ($1.seconds >= activeDaySeconds ? 1 : 0) },
            longestStreak: longestStreak(days.map(\.seconds)),
            channelCount: channelCount, topChannels: topChannels,
            topGenres: Array(genres.prefix(topCount)),
            topVideos: rankedVideos(periodMonths),
            change: change(of: period, total: total, months: months, now: now, calendar: calendar),
            persona: personas.first ?? .balanced,
            traits: Array(personas.dropFirst().prefix(traitCount)))
    }

    // MARK: - Days and chart

    /// One day of the period that has begun.
    private struct Day {
        var month: Int
        var day: Int
        var seconds: Int
    }

    /// The period's days up to today, oldest first, each month cut to its real length (so a
    /// streak runs from the 28th of February to the 1st of March).
    private static func elapsedDays(
        of period: RecapPeriod, months: [String: RecapMonth], now: Date, calendar: Calendar
    ) -> [Day] {
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        let todayMonth = (today.year ?? 0, today.month ?? 0)
        var days: [Day] = []
        for (year, month) in period.months {
            if (year, month) > todayMonth { break }
            let first = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12))
            let length = first.flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? RecapMonth.dayCount
            let last = (year, month) == todayMonth ? min(today.day ?? length, length) : length
            let seconds = months[RecapPeriod.monthKey(year: year, month: month)]?.daySeconds ?? []
            guard last >= 1 else { continue }
            for day in 1...last {
                let value = seconds.indices.contains(day - 1) ? seconds[day - 1] : 0
                days.append(Day(month: month, day: day, seconds: value))
            }
        }
        return days
    }

    private static func series(of period: RecapPeriod, months: [String: RecapMonth], days: [Day]) -> [RecapBar] {
        switch period {
        case .month:
            return days.map { RecapBar(index: $0.day, watchSeconds: $0.seconds, listenSeconds: 0) }
        case .year(let year):
            let elapsed = Set(days.map(\.month))
            return (1...12).filter { elapsed.contains($0) }.map { month in
                let tally = months[RecapPeriod.monthKey(year: year, month: month)] ?? RecapMonth()
                return RecapBar(
                    index: month, watchSeconds: tally.watchSeconds + tally.shortsSeconds,
                    listenSeconds: tally.listenSeconds)
            }
        }
    }

    private static func longestStreak(_ seconds: [Int]) -> Int {
        var longest = 0
        var current = 0
        for value in seconds {
            current = value >= activeDaySeconds ? current + 1 : 0
            longest = max(longest, current)
        }
        return longest
    }

    /// The busiest hour; the earliest one on a tie.
    private static func peakHour(_ hours: [Int]) -> Int? {
        guard let best = hours.max(), best > 0 else { return nil }
        return hours.firstIndex(of: best)
    }

    /// The total versus the previous month. For the current month it is like for like: the month
    /// so far against the previous month's same first days (to the 2nd against 1–2 November, not
    /// all of November), so early in a month it doesn't always show a drop. A past month is
    /// compared whole with the whole previous month.
    private static func change(
        of period: RecapPeriod, total: Int, months: [String: RecapMonth], now: Date, calendar: Calendar
    ) -> Double? {
        guard case .month(let year, let monthNumber) = period, let previous = period.previous(),
            let key = previous.monthKeys().first, let month = months[key]
        else { return nil }
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        let base: Int
        if today.year == year, today.month == monthNumber, let day = today.day {
            // Days past the previous month's length are 0 in its padded `daySeconds`.
            base = month.daySeconds.prefix(max(day, 0)).reduce(0, +)
        } else {
            base = month.watchSeconds + month.listenSeconds + month.shortsSeconds
        }
        guard base >= changeBaseSeconds else { return nil }
        return Double(total - base) / Double(base)
    }

    // MARK: - Top lists

    /// The period's channel tallies merged by key, oldest month first: seconds and plays add up,
    /// the latest title and sample video win.
    private static func mergedChannels(_ months: [RecapMonth]) -> [String: ChannelTally] {
        var merged: [String: ChannelTally] = [:]
        for month in months {
            for (key, tally) in month.channels {
                var sum = merged[key] ?? ChannelTally(title: "")
                if !tally.title.isEmpty { sum.title = tally.title }
                sum.seconds += tally.seconds
                sum.listenSeconds += tally.listenSeconds
                sum.plays += tally.plays
                if let sample = tally.sampleVideoId { sum.sampleVideoId = sample }
                merged[key] = sum
            }
        }
        return merged
    }

    private static func rankedChannels(_ channels: [String: ChannelTally], regularSeconds: Int) -> [RecapChannel] {
        let ranked = channels.sorted { lhs, rhs in
            if lhs.value.seconds != rhs.value.seconds { return lhs.value.seconds > rhs.value.seconds }
            if lhs.value.title != rhs.value.title { return lhs.value.title < rhs.value.title }
            return lhs.key < rhs.key
        }
        return ranked.prefix(topCount).map { key, tally in
            RecapChannel(
                key: key, title: tally.title, seconds: tally.seconds, plays: tally.plays,
                share: share(tally.seconds, of: regularSeconds), sampleVideoId: tally.sampleVideoId)
        }
    }

    /// Every genre with seconds, biggest first (ties in `Genre.allCases` order). Seconds outside
    /// the channel tallies have no known channel, so they count as `.other`.
    private static func rankedGenres(
        _ channels: [String: ChannelTally], otherSeconds: Int, channelGenres: [String: Genre], regularSeconds: Int
    ) -> [RecapGenre] {
        var seconds: [Genre: Int] = [:]
        for (key, tally) in channels {
            seconds[channelGenres[key] ?? .other, default: 0] += tally.seconds
        }
        seconds[.other, default: 0] += otherSeconds
        let order = Dictionary(uniqueKeysWithValues: Genre.allCases.enumerated().map { ($1, $0) })
        return seconds.filter { $0.value > 0 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return (order[lhs.key] ?? 0) < (order[rhs.key] ?? 0)
            }
            .map { RecapGenre(genre: $0.key, seconds: $0.value, share: share($0.value, of: regularSeconds)) }
    }

    /// The period's video tallies merged by id, biggest first.
    private static func rankedVideos(_ months: [RecapMonth]) -> [RecapVideo] {
        var merged: [String: VideoTally] = [:]
        for month in months {
            for (id, tally) in month.videos {
                var sum = merged[id] ?? VideoTally(title: "", channelTitle: "")
                if !tally.title.isEmpty { sum.title = tally.title }
                if !tally.channelTitle.isEmpty { sum.channelTitle = tally.channelTitle }
                sum.seconds += tally.seconds
                merged[id] = sum
            }
        }
        let ranked = merged.sorted { lhs, rhs in
            if lhs.value.seconds != rhs.value.seconds { return lhs.value.seconds > rhs.value.seconds }
            if lhs.value.title != rhs.value.title { return lhs.value.title < rhs.value.title }
            return lhs.key < rhs.key
        }
        return ranked.prefix(topCount).map { id, tally in
            RecapVideo(id: id, title: tally.title, channelTitle: tally.channelTitle, seconds: tally.seconds)
        }
    }

    private static func share(_ part: Int, of whole: Int) -> Double {
        whole > 0 ? Double(part) / Double(whole) : 0
    }

    // MARK: - Personas

    private struct PersonaInputs {
        var total: Int
        var watch: Int
        var listen: Int
        var shorts: Int
        var hours: [Int]
        /// Every genre, biggest first.
        var genres: [RecapGenre]
        var topChannel: RecapChannel?
        var channelCount: Int
    }

    /// Every persona that matches, in rule order (the first is the period's persona).
    private static func matchingPersonas(_ inputs: PersonaInputs) -> [RecapPersona] {
        guard inputs.total > 0 else { return [] }
        let total = Double(inputs.total)
        var matches: [RecapPersona] = []
        let night = inputs.hours.enumerated().reduce(0) { $0 + (nightHours.contains($1.offset) ? $1.element : 0) }
        if Double(night) >= 0.4 * total { matches.append(.nightOwl) }
        let regular = inputs.watch + inputs.listen
        if regular > 0, Double(inputs.listen) >= 0.5 * Double(regular) { matches.append(.listener) }
        if let top = inputs.genres.first(where: { $0.genre != .other }), top.share >= 0.45 {
            matches.append(.genreFan(top.genre))
        }
        if let top = inputs.topChannel, !top.title.isEmpty, top.share >= 0.35 {
            matches.append(.loyal(channel: top.title))
        }
        if inputs.channelCount >= 25 { matches.append(.explorer) }
        if Double(inputs.shorts) >= 0.4 * total { matches.append(.shortsSurfer) }
        return matches
    }
}
