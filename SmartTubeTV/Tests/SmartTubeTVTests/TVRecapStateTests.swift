import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// The Recap screen's and Personalization's state on Apple TV: which Recap the capsule offers,
// the period chips, which cards show, and the "Your Taste" summary.

private let paris: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
    paris.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? Date()
}

/// A month with `seconds` of watching, all on its first day and at 20:00.
private func month(seconds: Int, shortsPlays: Int = 0, channels: [String: ChannelTally] = [:]) -> RecapMonth {
    var month = RecapMonth()
    month.watchSeconds = seconds
    month.plays = seconds > 0 ? 1 : 0
    month.shortsPlays = shortsPlays
    month.daySeconds[0] = seconds
    month.hourSeconds[20] = seconds
    month.channels = channels
    return month
}

private func stats(
    _ period: RecapPeriod, months: [String: RecapMonth], now: Date, genres: [String: Genre] = [:]
) -> RecapStats {
    RecapStats.make(
        period: period, months: months, channelGenres: genres, countingSince: nil, now: now, calendar: paris)
}

@Suite("Recap entry (Home capsule, Library row)")
struct TVRecapEntryTests {
    private func entry(months: [String: RecapMonth], now: Date) -> TVRecapEntry? {
        TVRecapEntry.make(now: now, calendar: paris) { stats($0, months: months, now: now) }
    }

    @Test("this month with enough data is offered, with its total")
    func currentMonth() {
        let now = date(2026, 12, 18)
        let found = entry(months: ["2026-12": month(seconds: 4_000)], now: now)
        #expect(found == TVRecapEntry(period: .month(year: 2026, month: 12), totalSeconds: 4_000, isCurrentMonth: true))
    }

    @Test("too little this month and past the first week: nothing, even with a full previous month")
    func nothingAfterFirstWeek() {
        let months = ["2026-12": month(seconds: 300), "2026-11": month(seconds: 9_000)]
        #expect(entry(months: months, now: date(2026, 12, 8)) == nil)
    }

    @Test("in the first week, the previous month is offered while this one fills in")
    func previousMonthEarly() {
        let months = ["2026-12": month(seconds: 300), "2026-11": month(seconds: 9_000)]
        let found = entry(months: months, now: date(2026, 12, 7))
        #expect(found?.period == .month(year: 2026, month: 11))
        #expect(found?.isCurrentMonth == false)
        #expect(found?.totalSeconds == 9_000)
    }

    @Test("in January, the previous month is December of the year before")
    func previousMonthAcrossYears() {
        let months = ["2025-12": month(seconds: 9_000)]
        #expect(entry(months: months, now: date(2026, 1, 2))?.period == .month(year: 2025, month: 12))
    }

    @Test("no data at all: nothing")
    func empty() {
        #expect(entry(months: [:], now: date(2026, 12, 3)) == nil)
    }

    @Test("the titles name the month so far, or the previous month")
    func titles() {
        let locale = Locale(identifier: "en_US")
        let current = TVRecapEntry(period: .month(year: 2026, month: 12), totalSeconds: 3_600, isCurrentMonth: true)
        #expect(current.title(locale: locale, calendar: paris).hasPrefix("Your month so far · "))
        let previous = TVRecapEntry(period: .month(year: 2026, month: 11), totalSeconds: 3_600, isCurrentMonth: false)
        #expect(previous.title(locale: locale, calendar: paris) == "Your November Recap")
    }
}

@Suite("Recap period chips")
struct TVRecapPeriodsTests {
    private let now = date(2026, 12, 18)

    @Test("opened on this month: This Month and This Year")
    func currentMonth() {
        let periods = TVRecapPeriods.make(opened: .month(year: 2026, month: 12), now: now, calendar: paris)
        #expect(periods.chips.map(\.id) == ["month", "year"])
        #expect(periods.chips.map(\.period) == [.month(year: 2026, month: 12), .year(2026)])
        #expect(periods.chips.map(\.title) == ["This Month", "This Year"])
    }

    @Test("opened on the previous month: its chip is named after it")
    func previousMonth() {
        let periods = TVRecapPeriods.make(opened: .month(year: 2026, month: 11), now: now, calendar: paris)
        #expect(periods.chips[0].period == .month(year: 2026, month: 11))
        #expect(periods.chips[0].title == "November 2026")
        #expect(periods.chips[1].period == .year(2026))
    }

    @Test("opened on December in early January: the year chip is the year that just ended")
    func decemberInJanuary() {
        let periods = TVRecapPeriods.make(
            opened: .month(year: 2025, month: 12), now: date(2026, 1, 3), calendar: paris)
        #expect(periods.chips.map(\.period) == [.month(year: 2025, month: 12), .year(2025)])
        #expect(periods.chips[1].title == "2025")
    }

    @Test("opened on the year: the month chip is this month")
    func year() {
        let periods = TVRecapPeriods.make(opened: .year(2026), now: now, calendar: paris)
        #expect(periods.chips.map(\.period) == [.month(year: 2026, month: 12), .year(2026)])
    }
}

@Suite("Recap cards")
struct TVRecapCardKindTests {
    private let now = date(2026, 12, 18)
    private let period = RecapPeriod.month(year: 2026, month: 12)

    @Test("a month with channels, videos and genres shows every card but Shorts")
    func fullMonth() {
        var tallied = month(
            seconds: 4_000,
            channels: ["UC1": ChannelTally(title: "One", seconds: 4_000, plays: 2, sampleVideoId: "v1")])
        tallied.videos = ["v1": VideoTally(title: "First", channelTitle: "One", seconds: 4_000)]
        let cards = TVRecapCardKind.cards(for: stats(period, months: ["2026-12": tallied], now: now))
        #expect(cards == [.hero, .modes, .rhythm, .channels, .genres, .videos])
    }

    @Test("without tallies, only the totals' cards; Shorts from 10 plays")
    func totalsOnly() {
        var shorts = month(seconds: 0, shortsPlays: 10)
        shorts.shortsSeconds = 900
        shorts.daySeconds[0] = 900
        let cards = TVRecapCardKind.cards(for: stats(period, months: ["2026-12": shorts], now: now))
        #expect(cards == [.hero, .modes, .rhythm, .shorts])
    }

    @Test("Shorts below 10 plays get no card")
    func fewShorts() {
        var shorts = month(seconds: 700, shortsPlays: 9)
        shorts.shortsSeconds = 100
        let cards = TVRecapCardKind.cards(for: stats(period, months: ["2026-12": shorts], now: now))
        #expect(!cards.contains(.shorts))
    }

    @Test("only the videos card isn't focusable itself")
    func focusable() {
        #expect(TVRecapCardKind.allCases.filter { !$0.isFocusable } == [.videos])
    }
}

@Suite("Your Taste summary")
struct TVTasteSummaryTests {
    @Test("genres by share and channels by positive affinity, named from the latest month")
    func summary() {
        let taste = TasteProfile(
            channelAffinity: ["UC1": 0.9, "UC2": 0.4, "UC3": -0.5, "UC4": 0.7],
            genreShare: [.music: 0.5, .gaming: 0.3, .news: 0.2])
        let months = [
            "2026-11": month(
                seconds: 1, channels: ["UC1": ChannelTally(title: "Old Name"), "UC2": .init(title: "Two")]),
            "2026-12": month(seconds: 1, channels: ["UC1": ChannelTally(title: "One"), "UC3": .init(title: "Three")]),
        ]
        let summary = TVTasteSummary.make(taste, months: months)
        #expect(summary.genres == [.music, .gaming, .news])
        // UC4 has no name in the months; UC3 was pushed away.
        #expect(summary.channels == ["One", "Two"])
    }

    @Test("at most five of each, ties in a stable order")
    func limits() {
        let affinity = Dictionary(uniqueKeysWithValues: (1...7).map { ("UC\($0)", 0.5) })
        let tallies = Dictionary(uniqueKeysWithValues: (1...7).map { ("UC\($0)", ChannelTally(title: "C\($0)")) })
        let shares = Dictionary(uniqueKeysWithValues: Genre.allCases.filter { $0 != .other }.map { ($0, 0.1) })
        let summary = TVTasteSummary.make(
            TasteProfile(channelAffinity: affinity, genreShare: shares),
            months: ["2026-12": month(seconds: 1, channels: tallies)])
        #expect(summary.channels == ["C1", "C2", "C3", "C4", "C5"])
        #expect(summary.genres.count == TVTasteSummary.limit)
        #expect(summary.genres == Array(shares.keys.sorted { $0.rawValue < $1.rawValue }.prefix(5)))
    }

    @Test("an empty taste is empty")
    func empty() {
        #expect(TVTasteSummary.make(.empty, months: [:]).isEmpty)
    }
}
