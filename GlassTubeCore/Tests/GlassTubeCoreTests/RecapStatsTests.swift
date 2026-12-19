import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - RecapStatsTests

@Suite("RecapPeriod")
struct RecapPeriodTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        if let paris = TimeZone(identifier: "Europe/Paris") { calendar.timeZone = paris }
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    @Test("keys, month keys and the previous month")
    func keysAndPrevious() {
        let december = RecapPeriod.month(year: 2026, month: 12)
        #expect(december.key == "m-2026-12")
        #expect(december.monthKeys() == ["2026-12"])
        #expect(december.previous() == .month(year: 2026, month: 11))
        #expect(RecapPeriod.month(year: 2026, month: 1).previous() == .month(year: 2025, month: 12))

        let year = RecapPeriod.year(2026)
        #expect(year.key == "y-2026")
        #expect(year.monthKeys().count == 12)
        #expect(year.monthKeys().first == "2026-01")
        #expect(year.monthKeys().last == "2026-12")
        #expect(year.previous() == nil)
    }

    @Test("the current month and year follow the calendar's time zone")
    func currentPeriods() throws {
        // 00:30 on 1 January in Paris is still 31 December in UTC.
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 0, minute: 30)))
        #expect(RecapPeriod.currentMonth(now: now, calendar: calendar) == .month(year: 2026, month: 1))
        #expect(RecapPeriod.currentYear(now: now, calendar: calendar) == .year(2026))
    }

    @MainActor
    @Test("periods read the month keys WatchStatsStore writes, whatever the user's calendar")
    func monthKeysMatchTheStore() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 23)))
        let storeKey = WatchStatsStore.monthKey(for: now, calendar: buddhist)
        #expect(RecapPeriod.currentMonth(now: now, calendar: buddhist).monthKeys() == [storeKey])
        #expect(RecapPeriod.currentYear(now: now, calendar: buddhist).monthKeys().contains(storeKey))
        #expect(
            RecapPeriod.gregorianCalendar(matching: buddhist)
                == WatchStatsStore.recapCalendar(matching: buddhist))
    }

    @Test("titles are formatted in the calendar's locale, capitalized as headings")
    func titles() {
        #expect(RecapPeriod.month(year: 2026, month: 12).title(calendar: calendar) == "December 2026")
        #expect(RecapPeriod.year(2026).title(calendar: calendar) == "2026")
        var french = calendar
        french.locale = Locale(identifier: "fr_FR")
        #expect(RecapPeriod.month(year: 2026, month: 3).title(calendar: french) == "Mars 2026")
    }
}

@Suite("RecapStats")
struct RecapStatsTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        if let paris = TimeZone(identifier: "Europe/Paris") { calendar.timeZone = paris }
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    private func month(
        watch: Int = 0, listen: Int = 0, shorts: Int = 0, plays: Int = 0, days: [Int: Int] = [:],
        hours: [Int: Int] = [:], channels: [String: ChannelTally] = [:], otherSeconds: Int = 0,
        otherCount: Int = 0, videos: [String: VideoTally] = [:]
    ) -> RecapMonth {
        var month = RecapMonth()
        month.watchSeconds = watch
        month.listenSeconds = listen
        month.shortsSeconds = shorts
        month.plays = plays
        for (day, seconds) in days { month.daySeconds[day - 1] = seconds }
        for (hour, seconds) in hours { month.hourSeconds[hour] = seconds }
        month.channels = channels
        month.otherChannelSeconds = otherSeconds
        month.otherChannelCount = otherCount
        month.videos = videos
        return month
    }

    private func stats(
        _ period: RecapPeriod, _ months: [String: RecapMonth], genres: [String: Genre] = [:],
        now: Date? = nil
    ) -> RecapStats {
        RecapStats.make(
            period: period, months: months, channelGenres: genres, countingSince: nil,
            now: now ?? date(2026, 12, 18), calendar: calendar)
    }

    // MARK: Merge

    @Test("a month reads its own tallies; the year merges channels and videos")
    func monthVersusYearMerge() throws {
        let november = month(
            watch: 1000, listen: 200, shorts: 100, plays: 4, hours: [8: 1300],
            channels: [
                "UCa": ChannelTally(title: "Old A", seconds: 900, listenSeconds: 200, plays: 3, sampleVideoId: "a1"),
                "UCb": ChannelTally(title: "B", seconds: 200, plays: 1),
            ],
            otherSeconds: 100, otherCount: 1,
            videos: ["a1": VideoTally(title: "Video A1", channelTitle: "Old A", seconds: 500)])
        let december = month(
            watch: 600, shorts: 50, plays: 2, hours: [21: 650],
            channels: [
                "UCa": ChannelTally(title: "A", seconds: 400, plays: 1, sampleVideoId: "a2"),
                "UCc": ChannelTally(title: "C", seconds: 200, plays: 1),
            ],
            videos: [
                "a1": VideoTally(title: "Video A1", channelTitle: "A", seconds: 300),
                "c1": VideoTally(title: "Video C1", channelTitle: "C", seconds: 200),
            ])
        let months = ["2026-11": november, "2026-12": december, "2025-12": month(watch: 5000)]

        let decemberStats = stats(.month(year: 2026, month: 12), months)
        #expect(decemberStats.watchSeconds == 600)
        #expect(decemberStats.totalSeconds == 650)
        #expect(decemberStats.plays == 2)
        #expect(decemberStats.channelCount == 2)
        #expect(decemberStats.topChannels.map(\.key) == ["UCa", "UCc"])
        #expect(decemberStats.series.count == 18)  // days 1 to today

        let year = stats(.year(2026), months)
        #expect(year.watchSeconds == 1600)
        #expect(year.listenSeconds == 200)
        #expect(year.shortsSeconds == 150)
        #expect(year.plays == 6)
        #expect(year.channelCount == 4)  // A, B, C + one outside the tallies
        let top = try #require(year.topChannels.first)
        #expect(top.key == "UCa")
        #expect(top.title == "A")  // the latest title
        #expect(top.seconds == 1300)
        #expect(top.plays == 4)
        #expect(top.sampleVideoId == "a2")
        #expect(abs(top.share - 1300.0 / 1800.0) < 1e-9)
        #expect(year.topVideos.map(\.id) == ["a1", "c1"])
        #expect(year.topVideos.first?.seconds == 800)
        #expect(year.topVideos.first?.channelTitle == "A")
        #expect(year.series.map(\.index) == Array(1...12))
        #expect(year.series[10] == RecapBar(index: 11, watchSeconds: 1100, listenSeconds: 200))
        #expect(year.change == nil)
    }

    @Test("top lists keep five, biggest first")
    func topListsCapped() {
        var channels: [String: ChannelTally] = [:]
        var videos: [String: VideoTally] = [:]
        for index in 1...7 {
            channels["UC\(index)"] = ChannelTally(title: "C\(index)", seconds: index * 100)
            videos["v\(index)"] = VideoTally(title: "V\(index)", channelTitle: "C\(index)", seconds: index * 10)
        }
        let result = stats(
            .month(year: 2026, month: 12), ["2026-12": month(watch: 2800, channels: channels, videos: videos)])
        #expect(result.topChannels.map(\.key) == ["UC7", "UC6", "UC5", "UC4", "UC3"])
        #expect(result.topVideos.map(\.id) == ["v7", "v6", "v5", "v4", "v3"])
        #expect(result.channelCount == 7)
    }

    // MARK: Days

    @Test("a streak runs across a month boundary, each month cut to its real length")
    func streakAcrossMonths() {
        let months = [
            "2026-01": month(days: [30: 300, 31: 300]),
            "2026-02": month(days: [1: 299, 27: 300, 28: 500]),
            "2026-03": month(days: [1: 600, 2: 600, 3: 600, 20: 900]),
        ]
        let now = date(2026, 3, 10)
        let year = stats(.year(2026), months, now: now)
        #expect(year.longestStreak == 5)  // 27 Feb to 3 Mar; 1 Feb (4 min 59 s) breaks the January run
        #expect(year.activeDays == 7)  // 20 March hasn't come yet
        #expect(year.series.map(\.index) == [1, 2, 3])

        let march = stats(.month(year: 2026, month: 3), months, now: now)
        #expect(march.longestStreak == 3)
        #expect(march.activeDays == 3)
        #expect(march.series.count == 10)
        #expect(march.series.first == RecapBar(index: 1, watchSeconds: 600, listenSeconds: 0))

        let february = stats(.month(year: 2026, month: 2), months, now: now)
        #expect(february.series.count == 28)
        #expect(february.longestStreak == 2)
    }

    @Test("the peak hour is the busiest one, summed over the period")
    func peakHour() {
        let months = [
            "2026-11": month(hours: [8: 400]),
            "2026-12": month(hours: [8: 0, 21: 300, 22: 300]),
        ]
        #expect(stats(.year(2026), months).peakHour == 8)
        #expect(stats(.month(year: 2026, month: 12), months).peakHour == 21)  // the earliest on a tie
        #expect(stats(.month(year: 2026, month: 10), months).peakHour == nil)
    }

    // MARK: Genres

    @Test("genres come from channel seconds × each channel's genre")
    func genresFromChannels() {
        let november = month(
            watch: 300, channels: ["UCm": ChannelTally(title: "M", seconds: 300)])
        let december = month(
            watch: 900,
            channels: [
                "UCm": ChannelTally(title: "M", seconds: 300),
                "UCg": ChannelTally(title: "G", seconds: 300),
                "UCx": ChannelTally(title: "X", seconds: 100),
            ],
            otherSeconds: 200)
        let genres: [String: Genre] = ["UCm": .music, "UCg": .gaming]
        let result = stats(.year(2026), ["2026-11": november, "2026-12": december], genres: genres)
        #expect(result.topGenres.map(\.genre) == [.music, .gaming, .other])
        #expect(result.topGenres.map(\.seconds) == [600, 300, 300])
        #expect(result.topGenres.map(\.share) == [0.5, 0.25, 0.25])
    }

    @Test("top genres keep five")
    func topGenresCapped() {
        let list: [Genre] = [.music, .gaming, .news, .sports, .comedy, .film, .food]
        var channels: [String: ChannelTally] = [:]
        var genres: [String: Genre] = [:]
        for (index, genre) in list.enumerated() {
            channels["UC\(index)"] = ChannelTally(title: "C\(index)", seconds: (index + 1) * 100)
            genres["UC\(index)"] = genre
        }
        let result = stats(
            .month(year: 2026, month: 12), ["2026-12": month(watch: 2800, channels: channels)], genres: genres)
        #expect(result.topGenres.map(\.genre) == [.food, .film, .comedy, .sports, .news])
    }

    // MARK: Change and threshold

    @Test("a past month's change needs a previous month with at least 10 minutes")
    func changeNeedsBase() {
        let current = month(watch: 900)
        let later = date(2027, 1, 5)  // December 2026 is over
        let december = RecapPeriod.month(year: 2026, month: 12)
        #expect(stats(december, ["2026-12": current, "2026-11": month(watch: 599)], now: later).change == nil)
        #expect(stats(december, ["2026-12": current], now: later).change == nil)
        let up = stats(december, ["2026-12": current, "2026-11": month(watch: 500, shorts: 100)], now: later)
        #expect(up.change == 0.5)
        let january = stats(
            .month(year: 2026, month: 1), ["2026-01": month(watch: 300), "2025-12": month(listen: 600)],
            now: date(2026, 2, 1))
        #expect(january.change == -0.5)
        #expect(stats(.year(2026), ["2026-12": current, "2026-11": month(watch: 600)], now: later).change == nil)
    }

    @Test("the current month is compared with the same days of the previous month")
    func changeLikeForLike() {
        let december = RecapPeriod.month(year: 2026, month: 12)
        let current = month(watch: 1800, days: [1: 900, 2: 900])
        // 2 December: a heavy November counts only its 1st and 2nd.
        let november = month(watch: 31200, days: [1: 600, 2: 600, 20: 30000])
        let early = stats(december, ["2026-12": current, "2026-11": november], now: date(2026, 12, 2))
        #expect(early.change == 0.5)
        // The 10 min rule applies to those same days, however big the whole month was.
        let thin = month(watch: 30599, days: [1: 300, 2: 299, 20: 30000])
        #expect(stats(december, ["2026-12": current, "2026-11": thin], now: date(2026, 12, 2)).change == nil)
        // 31 March against a 28-day February: all of February.
        let march = stats(
            .month(year: 2026, month: 3),
            ["2026-03": month(watch: 900), "2026-02": month(watch: 600, days: [28: 600])],
            now: date(2026, 3, 31))
        #expect(march.change == 0.5)
    }

    @Test("hasEnoughData starts at 10 minutes, Shorts included")
    func enoughDataThreshold() {
        #expect(!stats(.month(year: 2026, month: 12), ["2026-12": month(watch: 300, shorts: 299)]).hasEnoughData)
        #expect(stats(.month(year: 2026, month: 12), ["2026-12": month(watch: 300, shorts: 300)]).hasEnoughData)
        #expect(!stats(.month(year: 2026, month: 12), [:]).hasEnoughData)
    }

    // MARK: Personas

    /// A month where each persona rule can be switched on or off independently. Regular seconds:
    /// 600; Shorts 400 when on.
    private func personaMonth(
        night: Bool, listen: Bool, loyal: Bool, explorer: Bool, shorts: Bool
    ) -> RecapMonth {
        let shortsSeconds = shorts ? 400 : 0
        let total = 600 + shortsSeconds
        let channels: [String: ChannelTally] =
            loyal
            ? ["UCa": ChannelTally(title: "A", seconds: 600)]
            : [
                "UCa": ChannelTally(title: "A", seconds: 200),
                "UCb": ChannelTally(title: "B", seconds: 200),
                "UCc": ChannelTally(title: "C", seconds: 200),
            ]
        return month(
            watch: listen ? 300 : 600, listen: listen ? 300 : 0, shorts: shortsSeconds,
            hours: [night ? 23 : 12: total], channels: channels, otherCount: explorer ? 25 : 0)
    }

    private func personas(
        night: Bool = true, listen: Bool = true, genre: Genre? = .music, loyal: Bool = true,
        explorer: Bool = true, shorts: Bool = true
    ) -> (RecapPersona, [RecapPersona]) {
        let month = personaMonth(night: night, listen: listen, loyal: loyal, explorer: explorer, shorts: shorts)
        let genres = genre.map { genre in ["UCa": genre, "UCb": genre, "UCc": genre] } ?? [:]
        let result = stats(.month(year: 2026, month: 12), ["2026-12": month], genres: genres)
        return (result.persona, result.traits)
    }

    @Test("the first matching persona wins and the next two become traits")
    func personaRuleOrder() {
        var result = personas()
        #expect(result.0 == .nightOwl)
        #expect(result.1 == [.listener, .genreFan(.music)])
        result = personas(night: false)
        #expect(result.0 == .listener)
        #expect(result.1 == [.genreFan(.music), .loyal(channel: "A")])
        result = personas(night: false, listen: false)
        #expect(result.0 == .genreFan(.music))
        #expect(result.1 == [.loyal(channel: "A"), .explorer])
        result = personas(night: false, listen: false, genre: nil)
        #expect(result.0 == .loyal(channel: "A"))
        #expect(result.1 == [.explorer, .shortsSurfer])
        result = personas(night: false, listen: false, genre: nil, loyal: false)
        #expect(result.0 == .explorer)
        #expect(result.1 == [.shortsSurfer])
        result = personas(night: false, listen: false, genre: nil, loyal: false, explorer: false)
        #expect(result.0 == .shortsSurfer)
        #expect(result.1.isEmpty)
        result = personas(night: false, listen: false, genre: nil, loyal: false, explorer: false, shorts: false)
        #expect(result.0 == .balanced)
        #expect(result.1.isEmpty)
    }

    @Test("night hours run from 22:00 to 03:59, from 40 % of the total")
    func nightOwlHours() {
        let owl = month(watch: 1000, hours: [3: 400, 12: 600])
        #expect(stats(.month(year: 2026, month: 12), ["2026-12": owl]).persona == .nightOwl)
        let early = month(watch: 1000, hours: [4: 400, 12: 600])
        #expect(stats(.month(year: 2026, month: 12), ["2026-12": early]).persona == .balanced)
        let short = month(watch: 1000, hours: [22: 399, 12: 601])
        #expect(stats(.month(year: 2026, month: 12), ["2026-12": short]).persona == .balanced)
        #expect(stats(.month(year: 2026, month: 12), [:]).persona == .balanced)
    }

    @Test("persona names are localized, with the genre or channel in them")
    func personaNames() {
        #expect(RecapPersona.nightOwl.displayName == "Night Owl")
        #expect(RecapPersona.genreFan(.music).displayName == "Music Fan")
        #expect(RecapPersona.loyal(channel: "A").displayName == "Loyal to A")
        #expect(RecapPersona.balanced.displayName == "Balanced Viewer")
    }
}
